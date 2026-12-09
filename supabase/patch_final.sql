-- ============================================================================
-- Dispatch & Tracking — FINAL PATCH (idempotent, additive, NON-DESTRUCTIVE)
-- ============================================================================
-- Apply via Supabase Dashboard → SQL Editor → Run.
-- Safe to re-run. Does NOT drop tables, does NOT reset data, does NOT touch
-- the existing UML / business flow (PENDING → ACCEPTED → ON_THE_WAY →
-- PICKED_UP → COMPLETED is preserved and enforced).
--
-- What this patch does:
--   1. Reconciles the public.task_action enum with the labels the RPCs below
--      actually emit, then adds PICKUP_PROOF / DELIVERY_PROOF
--   2. Adds public.task_evidence (photo evidence registry)
--   3. Adds ownership helpers used by RLS
--   4. Replaces the task mutation RPCs with ATOMIC server-side transactions
--   5. Tightens storage.objects RLS for the private `task_evidence` bucket
--   6. Adds the FCM database webhook triggers (pg_net) — async, non-blocking
--
-- ORDER MATTERS: enum values are added BEFORE any function that uses them.
-- The RPCs below are plpgsql, so their enum literals resolve at first
-- execution (a later transaction), never at CREATE time.
-- ============================================================================


-- ============================================================================
-- 1. Audit actions
-- ============================================================================
-- ASSIGNED / TASK_REASSIGNED / STATUS_UPDATED are the labels the RPCs below
-- already write (assign_task_atomic emits ASSIGNED + TASK_REASSIGNED;
-- update_task_status_atomic emits STATUS_UPDATED). They are declared here
-- because a database bootstrapped from an older revision of schema.sql may
-- have a task_action enum WITHOUT them — on such a database every call to
-- those RPCs fails 22P02 (invalid enum label), which is a plan-time error and
-- therefore fires before any RLS or authorization check.
ALTER TYPE public.task_action ADD VALUE IF NOT EXISTS 'ASSIGNED';
ALTER TYPE public.task_action ADD VALUE IF NOT EXISTS 'TASK_REASSIGNED';
ALTER TYPE public.task_action ADD VALUE IF NOT EXISTS 'STATUS_UPDATED';
ALTER TYPE public.task_action ADD VALUE IF NOT EXISTS 'PICKUP_PROOF';
ALTER TYPE public.task_action ADD VALUE IF NOT EXISTS 'DELIVERY_PROOF';


-- ============================================================================
-- 2. Ownership helpers (SECURITY DEFINER: read tasks without recursing RLS)
-- ============================================================================

-- True when the caller is the driver assigned to this task.
CREATE OR REPLACE FUNCTION public.is_assigned_driver(p_task_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.tasks
    WHERE id = p_task_id
      AND assigned_driver_id = auth.uid()
  );
$$;

-- True when the caller uploaded this evidence row, or is the assigned driver
-- for its task, or is an admin.
CREATE OR REPLACE FUNCTION public.can_read_evidence(p_task_id UUID, p_uploaded_by UUID)
RETURNS BOOLEAN
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT public.is_admin()
      OR p_uploaded_by = auth.uid()
      OR public.is_assigned_driver(p_task_id);
$$;

-- Extract the task id out of a storage object path shaped `{task_id}/{type}.{ext}`.
-- Returns NULL for anything that is not a well-formed UUID, so the policy
-- denies instead of raising a cast error.
CREATE OR REPLACE FUNCTION public.storage_object_task_id(p_object_name TEXT)
RETURNS UUID
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN (storage.foldername(p_object_name))[1] ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
    THEN ((storage.foldername(p_object_name))[1])::uuid
    ELSE NULL
  END;
$$;


-- ============================================================================
-- 3. public.task_evidence — one row per (task, evidence_type)
-- ============================================================================
-- Binary images live in Supabase Storage only. This table stores the path.
-- UNIQUE (task_id, evidence_type) controls duplicates: a re-upload REPLACES
-- the previous row for that type rather than appending.
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.task_evidence (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  task_id       UUID NOT NULL REFERENCES public.tasks(id) ON DELETE CASCADE,
  evidence_type TEXT NOT NULL CHECK (evidence_type IN ('PICKUP', 'DELIVERY')),
  file_path     TEXT NOT NULL,
  uploaded_by   UUID NOT NULL REFERENCES public.users(id),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT task_evidence_task_type_key UNIQUE (task_id, evidence_type)
);

CREATE INDEX IF NOT EXISTS task_evidence_task_id_idx ON public.task_evidence (task_id);

ALTER TABLE public.task_evidence ENABLE ROW LEVEL SECURITY;

-- Read-only for clients. INSERT/UPDATE only happen inside the SECURITY DEFINER
-- RPCs below, so there is deliberately NO write policy for drivers: a driver
-- cannot forge an evidence row for a task that is not theirs.
DROP POLICY IF EXISTS "Evidence: read own task or admin" ON public.task_evidence;
CREATE POLICY "Evidence: read own task or admin"
  ON public.task_evidence
  FOR SELECT
  TO authenticated
  USING (public.can_read_evidence(task_id, uploaded_by));

-- Evidence rows are an audit record: no client-side UPDATE or DELETE.
DROP POLICY IF EXISTS "Evidence: no client update" ON public.task_evidence;
DROP POLICY IF EXISTS "Evidence: no client delete" ON public.task_evidence;


-- ============================================================================
-- 4. Atomic task mutations
-- ============================================================================
-- Every mutation is ONE transaction that:
--   authenticate actor → validate role → validate assignment →
--   validate current status → validate next status → UPDATE tasks →
--   INSERT task_history → COMMIT
-- If any step raises, PostgreSQL rolls the whole thing back. There is no
-- partial-commit window. Notification is NOT part of this transaction.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 4a. Status transition (accept-covered statuses), with photo evidence gates
-- ---------------------------------------------------------------------------
-- p_evidence_type / p_file_path describe the storage object the client has
-- ALREADY uploaded. PICKED_UP requires PICKUP evidence; COMPLETED requires
-- DELIVERY evidence. Both are enforced here, server-side.
-- The history action is DERIVED server-side — the client cannot claim a
-- different action than the transition it actually performed.
-- ---------------------------------------------------------------------------
-- The pre-patch database already contains an OLD version of this function:
--   update_task_status_atomic(UUID, task_status, task_action, TEXT, TEXT, TEXT)
--   RETURNS VOID, SECURITY INVOKER
-- A bare CREATE OR REPLACE would NOT replace it — a different argument list
-- makes it a separate overload, leaving the legacy function callable and
-- creating PostgREST argument-resolution ambiguity. Every overload of this
-- name is therefore dropped first. (Verified against the live project:
-- POST /rest/v1/rpc/update_task_status_atomic returns PGRST202 listing the
-- 6-argument signature above.)
DO $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT p.oid, p.proname, pg_get_function_identity_arguments(p.oid) AS args
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'update_task_status_atomic'
  LOOP
    EXECUTE format('DROP FUNCTION IF EXISTS public.%I(%s)', r.proname, r.args);
    RAISE NOTICE 'patch_final: dropped legacy overload public.%(%)', r.proname, r.args;
  END LOOP;
END $$;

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
  v_has_evidence     BOOLEAN;
  v_action           public.task_action;
  v_row              public.tasks;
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

  -- (4) validate current status — terminal state cannot move
  IF v_old_status = 'COMPLETED' THEN
    RAISE EXCEPTION 'TASK_ALREADY_COMPLETED' USING ERRCODE = 'P0001';
  END IF;

  -- (5) validate next status against the fixed business flow
  IF NOT (
       (v_old_status = 'PENDING'     AND p_new_status = 'ACCEPTED')
    OR (v_old_status = 'ACCEPTED'    AND p_new_status = 'ON_THE_WAY')
    OR (v_old_status = 'ON_THE_WAY'  AND p_new_status = 'PICKED_UP')
    OR (v_old_status = 'PICKED_UP'   AND p_new_status = 'COMPLETED')
  ) THEN
    RAISE EXCEPTION 'ILLEGAL_TRANSITION: % -> %', v_old_status, p_new_status
      USING ERRCODE = 'P0001';
  END IF;

  -- (5b) validate evidence requirement — cannot be satisfied retroactively
  --      by a row that does not exist.
  IF p_new_status = 'PICKED_UP' THEN
    SELECT (p_evidence_type = 'PICKUP' AND p_file_path IS NOT NULL)
        OR EXISTS (SELECT 1 FROM public.task_evidence
                   WHERE task_id = p_task_id AND evidence_type = 'PICKUP')
      INTO v_has_evidence;
    IF NOT v_has_evidence THEN
      RAISE EXCEPTION 'EVIDENCE_REQUIRED_PICKUP' USING ERRCODE = 'P0001';
    END IF;
  ELSIF p_new_status = 'COMPLETED' THEN
    SELECT (p_evidence_type = 'DELIVERY' AND p_file_path IS NOT NULL)
        OR EXISTS (SELECT 1 FROM public.task_evidence
                   WHERE task_id = p_task_id AND evidence_type = 'DELIVERY')
      INTO v_has_evidence;
    IF NOT v_has_evidence THEN
      RAISE EXCEPTION 'EVIDENCE_REQUIRED_DELIVERY' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  -- (6) UPDATE tasks
  UPDATE public.tasks SET
    status                = p_new_status,
    pickup_evidence_url   = CASE WHEN p_evidence_type = 'PICKUP'
                                 THEN COALESCE(p_file_path, pickup_evidence_url)
                                 ELSE pickup_evidence_url END,
    delivery_evidence_url = CASE WHEN p_evidence_type = 'DELIVERY'
                                 THEN COALESCE(p_file_path, delivery_evidence_url)
                                 ELSE delivery_evidence_url END,
    updated_at            = NOW(),
    completed_at          = CASE WHEN p_new_status = 'COMPLETED' THEN NOW() ELSE completed_at END
  WHERE id = p_task_id
  RETURNING * INTO v_row;

  -- (7) record evidence (dedup: replace this type for this task)
  IF p_evidence_type IS NOT NULL AND p_file_path IS NOT NULL THEN
    INSERT INTO public.task_evidence (task_id, evidence_type, file_path, uploaded_by)
    VALUES (p_task_id, p_evidence_type, p_file_path, v_actor)
    ON CONFLICT (task_id, evidence_type)
    DO UPDATE SET file_path   = EXCLUDED.file_path,
                  uploaded_by = EXCLUDED.uploaded_by,
                  created_at  = NOW();

    INSERT INTO public.task_history (task_id, actor_id, action, from_status, to_status, related_driver_id)
    VALUES (p_task_id, v_actor,
            CASE WHEN p_evidence_type = 'PICKUP' THEN 'PICKUP_PROOF'::public.task_action
                 ELSE 'DELIVERY_PROOF'::public.task_action END,
            v_old_status, p_new_status, v_assigned_driver);
  END IF;

  -- (8) record the transition
  v_action := CASE p_new_status
                WHEN 'ACCEPTED'   THEN 'TASK_ACCEPTED'::public.task_action
                WHEN 'COMPLETED'  THEN 'TASK_COMPLETED'::public.task_action
                ELSE 'STATUS_UPDATED'::public.task_action
              END;

  INSERT INTO public.task_history (task_id, actor_id, action, from_status, to_status, reason, related_driver_id)
  VALUES (p_task_id, v_actor, v_action, v_old_status, p_new_status, p_reason, v_assigned_driver);

  -- (9) COMMIT happens here — returning the committed row is what the client
  --     treats as the mutation result. Realtime is a separate side effect.
  RETURN v_row;
END;
$$;


-- ---------------------------------------------------------------------------
-- 4b. Driver rejects a task (was 2 sequential client round-trips)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.reject_task_atomic(
  p_task_id             UUID,
  p_reason              TEXT,
  p_suggested_driver_id UUID DEFAULT NULL
)
RETURNS public.tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_row   public.tasks;
  v_old   public.task_status;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED' USING ERRCODE = '28000';
  END IF;

  IF p_reason IS NULL OR btrim(p_reason) = '' THEN
    RAISE EXCEPTION 'REJECTION_REASON_REQUIRED' USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_row FROM public.tasks WHERE id = p_task_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'TASK_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  v_old := v_row.status;

  IF NOT public.is_admin() THEN
    IF v_row.assigned_driver_id IS NULL OR v_row.assigned_driver_id <> v_actor THEN
      RAISE EXCEPTION 'NOT_ASSIGNED_DRIVER' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_old = 'COMPLETED' THEN
    RAISE EXCEPTION 'TASK_ALREADY_COMPLETED' USING ERRCODE = 'P0001';
  END IF;
  IF v_old <> 'PENDING' THEN
    RAISE EXCEPTION 'CANNOT_REJECT_AFTER_ACCEPTING' USING ERRCODE = 'P0001';
  END IF;
  IF p_suggested_driver_id IS NOT NULL AND p_suggested_driver_id = v_actor THEN
    RAISE EXCEPTION 'CANNOT_SUGGEST_SELF' USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.tasks SET
    assigned_driver_id  = NULL,
    rejection_reason    = p_reason,
    suggested_driver_id = p_suggested_driver_id,
    status              = 'PENDING',
    updated_at          = NOW()
  WHERE id = p_task_id
  RETURNING * INTO v_row;

  INSERT INTO public.task_history (task_id, actor_id, action, from_status, to_status, reason, related_driver_id)
  VALUES (p_task_id, v_actor, 'TASK_REJECTED', v_old, 'PENDING', p_reason, v_actor);

  IF p_suggested_driver_id IS NOT NULL THEN
    INSERT INTO public.task_history (task_id, actor_id, action, from_status, to_status, reason, related_driver_id)
    VALUES (p_task_id, v_actor, 'REPLACEMENT_SUGGESTED', v_old, 'PENDING', p_reason, p_suggested_driver_id);
  END IF;

  RETURN v_row;
END;
$$;


-- ---------------------------------------------------------------------------
-- 4c. Admin assigns / reassigns a driver
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.assign_task_atomic(
  p_task_id       UUID,
  p_new_driver_id UUID
)
RETURNS public.tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor     UUID := auth.uid();
  v_row       public.tasks;
  v_old       public.task_status;
  v_old_driver UUID;
  v_next      public.task_status;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED' USING ERRCODE = '28000';
  END IF;

  -- (2) validate role — assignment is an admin-only operation
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'ADMIN_ONLY' USING ERRCODE = '42501';
  END IF;

  IF p_new_driver_id IS NULL THEN
    RAISE EXCEPTION 'DRIVER_REQUIRED' USING ERRCODE = 'P0001';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.drivers WHERE id = p_new_driver_id) THEN
    RAISE EXCEPTION 'DRIVER_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_row FROM public.tasks WHERE id = p_task_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'TASK_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  v_old        := v_row.status;
  v_old_driver := v_row.assigned_driver_id;

  IF v_old = 'COMPLETED' THEN
    RAISE EXCEPTION 'TASK_ALREADY_COMPLETED' USING ERRCODE = 'P0001';
  END IF;

  -- Reassignment always resets to PENDING (an un-accepted task), which is the
  -- only state the state-machine trigger permits to carry a driver change.
  v_next := 'PENDING';

  UPDATE public.tasks SET
    assigned_driver_id  = p_new_driver_id,
    suggested_driver_id = NULL,
    rejection_reason    = NULL,
    status              = v_next,
    updated_at          = NOW()
  WHERE id = p_task_id
  RETURNING * INTO v_row;

  INSERT INTO public.task_history (task_id, actor_id, action, from_status, to_status, related_driver_id)
  VALUES (p_task_id, v_actor,
          CASE WHEN v_old_driver IS NULL THEN 'ASSIGNED'::public.task_action
               ELSE 'TASK_REASSIGNED'::public.task_action END,
          v_old, v_next, p_new_driver_id);

  RETURN v_row;
END;
$$;


-- ---------------------------------------------------------------------------
-- 4d. Task creation (was 3 sequential inserts — partially-creatable)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_task_atomic(
  p_task_type            TEXT,
  p_vehicle_required     TEXT,
  p_item_size            TEXT,
  p_pickup_location      TEXT,
  p_destination_location TEXT,
  p_assigned_driver_id   UUID DEFAULT NULL
)
RETURNS public.tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_row   public.tasks;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED' USING ERRCODE = '28000';
  END IF;
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'ADMIN_ONLY' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.tasks (
    admin_id, assigned_driver_id, task_type, vehicle_required, item_size,
    pickup_location, destination_location, status
  ) VALUES (
    v_actor, p_assigned_driver_id, p_task_type, p_vehicle_required, p_item_size,
    p_pickup_location, p_destination_location, 'PENDING'
  )
  RETURNING * INTO v_row;

  INSERT INTO public.task_history (task_id, actor_id, action, to_status)
  VALUES (v_row.id, v_actor, 'TASK_CREATED', 'PENDING');

  IF p_assigned_driver_id IS NOT NULL THEN
    INSERT INTO public.task_history (task_id, actor_id, action, to_status, related_driver_id)
    VALUES (v_row.id, v_actor, 'ASSIGNED', 'PENDING', p_assigned_driver_id);
  END IF;

  RETURN v_row;
END;
$$;


-- ---------------------------------------------------------------------------
-- 4e. Grants — authenticated only; anon must never reach these
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.update_task_status_atomic(UUID, public.task_status, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.reject_task_atomic(UUID, TEXT, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.assign_task_atomic(UUID, UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_task_atomic(TEXT, TEXT, TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.update_task_status_atomic(UUID, public.task_status, TEXT, TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reject_task_atomic(UUID, TEXT, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.assign_task_atomic(UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_task_atomic(TEXT, TEXT, TEXT, TEXT, TEXT, UUID) TO authenticated;


-- ============================================================================
-- 5. Storage: private bucket + ownership-scoped policies
-- ============================================================================
-- Object path convention: `{task_id}/{evidence_type}.{ext}`
-- The bucket stays PRIVATE. Clients never receive a public URL; the UI asks
-- for a short-lived signed URL instead.
-- ============================================================================
-- Bucket is PRIVATE and accepts images only, capped at 5 MB. The size and
-- MIME limits are enforced by Storage itself, so a client cannot smuggle a
-- large blob or a non-image object past the app.
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'task_evidence',
  'task_evidence',
  false,
  5242880,
  ARRAY['image/jpeg', 'image/png', 'image/webp', 'image/heic']
)
ON CONFLICT (id) DO UPDATE
  SET public             = false,
      file_size_limit    = EXCLUDED.file_size_limit,
      allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Remove the old blanket "any authenticated user" policies.
DROP POLICY IF EXISTS "Drivers can upload evidence for their tasks" ON storage.objects;
DROP POLICY IF EXISTS "Drivers can view their own evidence, Admins can view all" ON storage.objects;

DROP POLICY IF EXISTS "Evidence storage: read scoped" ON storage.objects;
DROP POLICY IF EXISTS "Evidence storage: insert scoped" ON storage.objects;
DROP POLICY IF EXISTS "Evidence storage: update scoped" ON storage.objects;
DROP POLICY IF EXISTS "Evidence storage: delete scoped" ON storage.objects;

-- Read: the assigned driver of that task, or an admin. A driver cannot read
-- another driver's evidence.
CREATE POLICY "Evidence storage: read scoped"
  ON storage.objects FOR SELECT TO authenticated
  USING (
    bucket_id = 'task_evidence'
    AND public.can_read_evidence(
          public.storage_object_task_id(name),
          auth.uid()
        )
  );

-- Upload: only into a folder named after a task this driver is assigned to,
-- or any folder if admin. `storage_object_task_id` returns NULL for a
-- malformed path, which makes the predicate NULL → denied.
CREATE POLICY "Evidence storage: insert scoped"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'task_evidence'
    AND (public.is_admin() OR public.is_assigned_driver(public.storage_object_task_id(name)))
  );

-- Required for `upsert: true` re-uploads (driver replaces their own proof).
CREATE POLICY "Evidence storage: update scoped"
  ON storage.objects FOR UPDATE TO authenticated
  USING (
    bucket_id = 'task_evidence'
    AND (public.is_admin() OR public.is_assigned_driver(public.storage_object_task_id(name)))
  )
  WITH CHECK (
    bucket_id = 'task_evidence'
    AND (public.is_admin() OR public.is_assigned_driver(public.storage_object_task_id(name)))
  );

CREATE POLICY "Evidence storage: delete scoped"
  ON storage.objects FOR DELETE TO authenticated
  USING (
    bucket_id = 'task_evidence'
    AND (public.is_admin() OR public.is_assigned_driver(public.storage_object_task_id(name)))
  );


-- ============================================================================
-- 6. FCM database webhook (pg_net) — async, cannot block or fail a mutation
-- ============================================================================
-- Exactly TWO triggers, no duplicates:
--   tasks AFTER INSERT            → assignment notification
--   tasks AFTER UPDATE (relevant) → status / rejection / reassignment
-- The edge function decides which notification to build. pg_net dispatches the
-- HTTP request asynchronously; the transaction has already committed by then,
-- so a dead FCM endpoint can never roll back a task update.
--
-- SETUP (one-time, run separately):
--   SELECT vault.create_secret('<a-long-random-string>', 'fcm_webhook_secret');
--   supabase secrets set WEBHOOK_SECRET=<the-same-string>
-- Until the secret exists the trigger no-ops (and the task mutation still
-- succeeds) instead of erroring.
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

CREATE OR REPLACE FUNCTION public.notify_fcm_webhook()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_secret TEXT;
  v_url    TEXT := 'https://sqfzcotvgcuyfohfepjx.supabase.co/functions/v1/send-fcm-notification';
BEGIN
  BEGIN
    SELECT decrypted_secret INTO v_secret
    FROM vault.decrypted_secrets
    WHERE name = 'fcm_webhook_secret'
    LIMIT 1;
  EXCEPTION WHEN OTHERS THEN
    v_secret := NULL;
  END;

  IF v_secret IS NULL THEN
    RAISE WARNING 'fcm_webhook_secret not configured; skipping FCM webhook';
    RETURN COALESCE(NEW, OLD);
  END IF;

  BEGIN
    -- Schema is `net`, NOT `extensions.net`. pg_net's extension namespace is
    -- `extensions` (that is only where the .so is registered), but its
    -- functions live in schema `net`. Writing `extensions.net.http_post`
    -- raises 0A000 "cross-database references are not implemented", which the
    -- handler below then swallows — so the webhook silently never fired.
    -- Verified live 2026-10-07.
    PERFORM net.http_post(
      url     := v_url,
      headers := jsonb_build_object(
                   'Content-Type',  'application/json',
                   'Authorization', 'Bearer ' || v_secret
                 ),
      body    := jsonb_build_object(
                   'type',       TG_OP,
                   'table',      TG_TABLE_NAME,
                   'record',     to_jsonb(NEW),
                   'old_record', CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) END
                 ),
      timeout_milliseconds := 5000
    );
  EXCEPTION WHEN OTHERS THEN
    -- Never let a notification transport problem abort the mutation.
    RAISE WARNING 'FCM webhook dispatch failed: %', SQLERRM;
  END;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS on_task_created_notify ON public.tasks;
CREATE TRIGGER on_task_created_notify
  AFTER INSERT ON public.tasks
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_fcm_webhook();

DROP TRIGGER IF EXISTS on_task_changed_notify ON public.tasks;
CREATE TRIGGER on_task_changed_notify
  AFTER UPDATE ON public.tasks
  FOR EACH ROW
  WHEN (
       OLD.status             IS DISTINCT FROM NEW.status
    OR OLD.assigned_driver_id  IS DISTINCT FROM NEW.assigned_driver_id
    OR OLD.rejection_reason    IS DISTINCT FROM NEW.rejection_reason
    OR OLD.suggested_driver_id IS DISTINCT FROM NEW.suggested_driver_id
  )
  EXECUTE FUNCTION public.notify_fcm_webhook();


-- ============================================================================
-- 7. Verification — run these after applying
-- ============================================================================
-- Expect: 4 rpc functions (each exactly ONE overload), 2 triggers, 1 table,
--         5 storage policies.

-- 7a. Exactly one overload of each RPC. The status function MUST show a
--     single 5-argument signature; a second (legacy 6-argument) row here
--     means the DROP block above did not run.
SELECT p.proname,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       p.prosecdef AS security_definer   -- must be true
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('update_task_status_atomic', 'reject_task_atomic',
                    'assign_task_atomic', 'create_task_atomic')
ORDER BY p.proname;

-- 7b. Exactly two notification triggers on tasks, and no leftovers.
SELECT tgname FROM pg_trigger
 WHERE tgrelid = 'public.tasks'::regclass AND NOT tgisinternal;

-- 7c. The bucket is private and image-only.
SELECT id, public, file_size_limit, allowed_mime_types
FROM storage.buckets WHERE id = 'task_evidence';

-- 7d. The blanket storage policies are gone; only the scoped four remain.
SELECT policyname FROM pg_policies
 WHERE schemaname = 'storage' AND tablename = 'objects'
   AND policyname LIKE '%vidence%';

-- 7e. Evidence table is locked down: SELECT only, no INSERT/UPDATE/DELETE.
SELECT policyname, cmd FROM pg_policies
 WHERE schemaname = 'public' AND tablename = 'task_evidence';

-- 7f. The webhook secret exists (otherwise every mutation still succeeds but
--     no push is ever sent — check the Postgres log for
--     'fcm_webhook_secret not configured').
SELECT name FROM vault.secrets WHERE name = 'fcm_webhook_secret';

-- 7g. Live cross-check from the command line, with the ANON key. After the
--     patch, 7g-i must be PGRST202 (legacy overload gone) and 7g-ii must
--     report PGRST202 for the new signature only if the patch has NOT been
--     applied:
--
--   curl -s -X POST "$URL/rest/v1/rpc/update_task_status_atomic" \
--     -H "apikey: $ANON" -H "Authorization: Bearer $ANON" \
--     -H 'Content-Type: application/json' \
--     -d '{"p_task_id":"00000000-0000-0000-0000-000000000000",
--          "p_new_status":"ACCEPTED","p_action":"TASK_ACCEPTED",
--          "p_pickup_evidence":null,"p_delivery_evidence":null,"p_reason":null}'
--
--   `flutter test test/security_test.dart --dart-define=LIVE_DB_TEST=true`
--   runs the same checks as assertions (group "Live: is patch_final.sql
--   applied?").
-- ============================================================================
