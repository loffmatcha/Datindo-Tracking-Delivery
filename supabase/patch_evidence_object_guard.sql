-- ============================================================================
-- Phase 4 — Evidence object-existence guard
-- ============================================================================
-- STATUS: NOT APPLIED to any remote Supabase project.
--
-- Purpose
--   The previous `update_task_status_atomic` accepted any non-null
--   `p_file_path`, so a driver could advance ON_THE_WAY -> PICKED_UP (or
--   PICKED_UP -> COMPLETED) with a path that pointed at no Storage object.
--   This patch makes the server authoritatively verify the object before the
--   task, evidence row, and history row are committed.
--
-- What is verified for every evidence-bearing transition:
--   1. Caller is authenticated and is the assigned driver (or admin).
--   2. The evidence type matches the requested transition.
--   3. The path is exactly `{task_id}/{pickup|delivery}.(jpg|jpeg|png|webp)`.
--   4. The object exists in bucket `task_evidence` at that exact path.
--   5. The object owner is the authenticated actor.
--   6. The object MIME type is image/jpeg, image/png, or image/webp.
--   7. The object size is > 0 and <= 5 MB (5242880).
--   8. The existing atomic semantics (one transaction: UPDATE tasks +
--      task_evidence + task_history) are preserved.
--
-- Idempotent replay
--   If the task is already at the requested evidence status and the evidence
--   row carries the same verified path, the function returns the row instead
--   of raising. This lets a queued client retry after a lost response without
--   duplicating history or failing permanently.
--
-- Ownership column
--   Supabase documents `storage.objects.owner` as deprecated in favour of
--   `owner_id`. The check below prefers `owner_id` and falls back to `owner`
--   only when `owner_id` is absent, without a compile-time column assumption
--   (it reads the row through `to_jsonb`). Run the preflight at the bottom
--   first and adjust if your project lacks `owner_id`.
--
-- Deployment order
--   1. Apply supabase/schema.sql, supabase/patch_final.sql,
--      supabase/patch_p1_security.sql, and supabase/patch_task_vehicle_info.sql.
--   2. Run the STEP 0 preflight query below in the SQL editor.
--   3. Apply this file in the SQL editor (or `supabase db push`).
--   4. Verify with the STEP 4 queries.
--
-- Rollback
--   Re-run the `CREATE OR REPLACE FUNCTION public.update_task_status_atomic`
--   block from `supabase/patch_final.sql` section 4a. That restores the
--   previous behaviour (which does NOT verify Storage objects). The function
--   signature is unchanged, so grants, callers, and RLS are unaffected.
--
-- Privileges
--   SECURITY DEFINER is required to read storage.objects and to write
--   task_evidence/task_history, which have no client write policies. The
--   function sets `search_path = public, pg_temp` and fully qualifies
--   `storage.objects`. It derives the actor from `auth.uid()`; the client
--   cannot supply a driver id.
-- ============================================================================

-- STEP 0 — preflight (run separately, read-only)
-- SELECT column_name, data_type
-- FROM information_schema.columns
-- WHERE table_schema = 'storage' AND table_name = 'objects'
--   AND column_name IN ('bucket_id','name','owner','owner_id','metadata')
-- ORDER BY column_name;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'storage'
      AND table_name = 'objects'
      AND column_name = 'metadata'
  ) THEN
    RAISE EXCEPTION
      'EVIDENCE GUARD PRECHECK FAILED: storage.objects.metadata is missing';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'storage'
      AND table_name = 'objects'
      AND column_name = 'owner_id'
  ) AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'storage'
      AND table_name = 'objects'
      AND column_name = 'owner'
  ) THEN
    RAISE EXCEPTION
      'EVIDENCE GUARD PRECHECK FAILED: neither owner_id nor owner exists on storage.objects';
  END IF;
END $$;

-- ----------------------------------------------------------------------------
-- Guarded status transition
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_task_status_atomic(
  p_task_id       UUID,
  p_new_status    public.task_status,
  p_evidence_type TEXT DEFAULT NULL,   -- 'PICKUP' | 'DELIVERY' | NULL
  p_file_path     TEXT DEFAULT NULL,   -- storage path, not a URL
  p_reason        TEXT DEFAULT NULL
)
RETURNS public.tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor            UUID := auth.uid();
  v_old_status       public.task_status;
  v_assigned_driver  UUID;
  v_action           public.task_action;
  v_row              public.tasks;

  v_required_type    TEXT;
  v_evidence_path    TEXT;
  v_existing_path    TEXT;
  v_object_meta      JSONB;
  v_object_owner     TEXT;
  v_object_size      BIGINT;
  v_object_mime      TEXT;
BEGIN
  -- (1) authenticate actor
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED' USING ERRCODE = '28000';
  END IF;

  -- Lock the row for the duration of the transaction.
  SELECT * INTO v_row FROM public.tasks WHERE id = p_task_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'TASK_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  v_old_status      := v_row.status;
  v_assigned_driver := v_row.assigned_driver_id;

  -- (2)+(3) validate role and assigned driver
  IF NOT public.is_admin() THEN
    IF v_assigned_driver IS NULL OR v_assigned_driver <> v_actor THEN
      RAISE EXCEPTION 'NOT_ASSIGNED_DRIVER' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- (4) resolve and validate evidence for the statuses that require it.
  IF p_new_status IN ('PICKED_UP', 'COMPLETED') THEN
    v_required_type := CASE p_new_status
      WHEN 'PICKED_UP' THEN 'PICKUP'
      ELSE 'DELIVERY'
    END;

    IF p_evidence_type IS NOT NULL AND p_evidence_type <> v_required_type THEN
      RAISE EXCEPTION 'EVIDENCE_TYPE_INVALID' USING ERRCODE = 'P0001';
    END IF;

    SELECT file_path INTO v_existing_path
    FROM public.task_evidence
    WHERE task_id = p_task_id AND evidence_type = v_required_type;

    v_evidence_path := COALESCE(NULLIF(btrim(p_file_path), ''), v_existing_path);

    IF v_evidence_path IS NULL THEN
      IF v_required_type = 'PICKUP' THEN
        RAISE EXCEPTION 'EVIDENCE_REQUIRED_PICKUP' USING ERRCODE = 'P0001';
      ELSE
        RAISE EXCEPTION 'EVIDENCE_REQUIRED_DELIVERY' USING ERRCODE = 'P0001';
      END IF;
    END IF;

    -- Exact path shape: {task_id}/{pickup|delivery}.(jpg|jpeg|png|webp).
    IF v_evidence_path !~
       ('^' || p_task_id::text || '/' || lower(v_required_type) ||
        '\.(jpg|jpeg|png|webp)$') THEN
      RAISE EXCEPTION 'EVIDENCE_PATH_INVALID' USING ERRCODE = 'P0001';
    END IF;

    -- The object must exist in the private bucket at this exact path.
    SELECT o.metadata,
           COALESCE(to_jsonb(o) ->> 'owner_id', to_jsonb(o) ->> 'owner')
      INTO v_object_meta, v_object_owner
    FROM storage.objects o
    WHERE o.bucket_id = 'task_evidence'
      AND o.name = v_evidence_path;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'EVIDENCE_OBJECT_MISSING' USING ERRCODE = 'P0001';
    END IF;

    -- Only the uploader may commit this evidence.
    IF v_object_owner IS DISTINCT FROM v_actor::text THEN
      RAISE EXCEPTION 'EVIDENCE_OWNER_MISMATCH' USING ERRCODE = '42501';
    END IF;

    v_object_mime := v_object_meta ->> 'mimetype';
    IF v_object_mime IS NULL OR v_object_mime NOT IN
       ('image/jpeg', 'image/png', 'image/webp') THEN
      RAISE EXCEPTION 'EVIDENCE_MIME_INVALID' USING ERRCODE = 'P0001';
    END IF;

    v_object_size := NULLIF(v_object_meta ->> 'size', '')::BIGINT;
    IF v_object_size IS NULL OR v_object_size <= 0 OR v_object_size > 5242880 THEN
      RAISE EXCEPTION 'EVIDENCE_SIZE_INVALID' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  -- (5) idempotent replay: the task already reached the target status and the
  --     verified evidence row points at the same object. Returning the row
  --     avoids duplicate history and lets a queued retry finish safely.
  IF v_old_status = p_new_status THEN
    IF p_new_status IN ('PICKED_UP', 'COMPLETED')
       AND v_evidence_path IS NOT NULL
       AND EXISTS (
         SELECT 1 FROM public.task_evidence
         WHERE task_id = p_task_id
           AND evidence_type = v_required_type
           AND file_path = v_evidence_path
       ) THEN
      RETURN v_row;
    END IF;
    RAISE EXCEPTION 'ILLEGAL_TRANSITION: % -> %', v_old_status, p_new_status
      USING ERRCODE = 'P0001';
  END IF;

  -- (6) terminal state cannot move to a different status
  IF v_old_status = 'COMPLETED' THEN
    RAISE EXCEPTION 'TASK_ALREADY_COMPLETED' USING ERRCODE = 'P0001';
  END IF;

  -- (7) validate next status against the fixed business flow
  IF NOT (
       (v_old_status = 'PENDING'     AND p_new_status = 'ACCEPTED')
    OR (v_old_status = 'ACCEPTED'    AND p_new_status = 'ON_THE_WAY')
    OR (v_old_status = 'ON_THE_WAY'  AND p_new_status = 'PICKED_UP')
    OR (v_old_status = 'PICKED_UP'   AND p_new_status = 'COMPLETED')
  ) THEN
    RAISE EXCEPTION 'ILLEGAL_TRANSITION: % -> %', v_old_status, p_new_status
      USING ERRCODE = 'P0001';
  END IF;

  -- (8) UPDATE tasks
  UPDATE public.tasks SET
    status                = p_new_status,
    pickup_evidence_url   = CASE WHEN v_required_type = 'PICKUP'
                                 THEN COALESCE(v_evidence_path, pickup_evidence_url)
                                 ELSE pickup_evidence_url END,
    delivery_evidence_url = CASE WHEN v_required_type = 'DELIVERY'
                                 THEN COALESCE(v_evidence_path, delivery_evidence_url)
                                 ELSE delivery_evidence_url END,
    updated_at            = NOW(),
    completed_at          = CASE WHEN p_new_status = 'COMPLETED' THEN NOW() ELSE completed_at END
  WHERE id = p_task_id
  RETURNING * INTO v_row;

  -- (9) record evidence (dedup: replace this type for this task)
  IF v_required_type IS NOT NULL AND v_evidence_path IS NOT NULL THEN
    INSERT INTO public.task_evidence (task_id, evidence_type, file_path, uploaded_by)
    VALUES (p_task_id, v_required_type, v_evidence_path, v_actor)
    ON CONFLICT (task_id, evidence_type)
    DO UPDATE SET file_path   = EXCLUDED.file_path,
                  uploaded_by = EXCLUDED.uploaded_by,
                  created_at  = NOW();

    INSERT INTO public.task_history (task_id, actor_id, action, from_status, to_status, related_driver_id)
    VALUES (p_task_id, v_actor,
            CASE WHEN v_required_type = 'PICKUP'
                 THEN 'PICKUP_PROOF'::public.task_action
                 ELSE 'DELIVERY_PROOF'::public.task_action END,
            v_old_status, p_new_status, v_assigned_driver);
  END IF;

  -- (10) record the transition
  v_action := CASE p_new_status
    WHEN 'ACCEPTED'   THEN 'TASK_ACCEPTED'::public.task_action
    WHEN 'ON_THE_WAY' THEN 'STATUS_UPDATED'::public.task_action
    WHEN 'PICKED_UP'  THEN 'STATUS_UPDATED'::public.task_action
    WHEN 'COMPLETED'  THEN 'TASK_COMPLETED'::public.task_action
  END;

  INSERT INTO public.task_history
    (task_id, actor_id, action, from_status, to_status, related_driver_id)
  VALUES
    (p_task_id, v_actor, v_action, v_old_status, p_new_status, v_assigned_driver);

  RETURN v_row;
END;
$$;

-- Preserve the existing grant surface (same signature). CREATE OR REPLACE keeps
-- grants, but re-asserting them makes a fresh apply deterministic.
REVOKE ALL ON FUNCTION
  public.update_task_status_atomic(UUID, public.task_status, TEXT, TEXT, TEXT)
  FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION
  public.update_task_status_atomic(UUID, public.task_status, TEXT, TEXT, TEXT)
  TO authenticated;

-- STEP 4 — post-apply verification (run separately)
-- 1) Function body now contains the guard:
-- SELECT prosrc LIKE '%EVIDENCE_OBJECT_MISSING%' AS has_object_guard
-- FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
-- WHERE n.nspname='public' AND p.proname='update_task_status_atomic';
--
-- 2) A forged path must be rejected. With an authenticated driver session,
--    calling the RPC with p_file_path = random UUID path must raise
--    EVIDENCE_OBJECT_MISSING / EVIDENCE_PATH_INVALID and leave the task
--    status unchanged.
--
-- 3) A valid upload must still commit and produce exactly one
--    PICKUP_PROOF / DELIVERY_PROOF history row.
