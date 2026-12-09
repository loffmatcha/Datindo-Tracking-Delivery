-- ===========================================================================
-- Task item details + task-level vehicle plate + Admin driver creation support
-- ===========================================================================
-- STATUS: APPLIED to the linked remote project `sqfzcotvgcuyfohfepjx`
-- (confirmed by the Phase 0/1 baseline and read-only PostgREST checks).
-- This file remains additive and idempotent. It does not drop/rewrite data.
--
-- Apply AFTER supabase/schema.sql -> supabase/patch_final.sql ->
-- supabase/patch_p1_security.sql.
-- Canonical apply order and final state: `supabase/README.md`.
--
-- Remote application:
--   Verify the linked project is sqfzcotvgcuyfohfepjx, take/confirm a safe
--   backup, review this file, then apply it through the Supabase SQL editor or
--   CLI. Do NOT reset the remote database.
--
-- RPC strategy:
--   create_task_atomic_v2 is a NEW versioned function. The legacy
--   create_task_atomic is intentionally left unchanged for older clients.
--   Do not recreate the columns or the RPC; they already exist.
-- ===========================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Schema additions
-- ---------------------------------------------------------------------------
ALTER TABLE public.drivers
  ALTER COLUMN license_plate DROP NOT NULL;

COMMENT ON COLUMN public.drivers.license_plate IS
  'DEPRECATED: legacy driver plate. Task plates are stored on tasks.license_plate.';

ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS item_name TEXT;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS item_length_cm NUMERIC;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS item_width_cm NUMERIC;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS item_height_cm NUMERIC;
ALTER TABLE public.tasks ADD COLUMN IF NOT EXISTS license_plate TEXT;

COMMENT ON COLUMN public.tasks.item_name IS
  'Free-text item name for new tasks. NULL is allowed only for legacy rows.';
COMMENT ON COLUMN public.tasks.license_plate IS
  'Task-level plate, required for new tasks by create_task_atomic_v2().';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'tasks_item_dimensions_all_or_none'
      AND conrelid = 'public.tasks'::regclass
  ) THEN
    ALTER TABLE public.tasks
      ADD CONSTRAINT tasks_item_dimensions_all_or_none CHECK (
        (item_length_cm IS NULL AND item_width_cm IS NULL AND item_height_cm IS NULL)
        OR (
          item_length_cm IS NOT NULL
          AND item_width_cm IS NOT NULL
          AND item_height_cm IS NOT NULL
          AND item_length_cm > 0
          AND item_width_cm > 0
          AND item_height_cm > 0
        )
      );
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Versioned atomic task creation
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_task_atomic_v2(
  p_task_type            TEXT,
  p_item_name            TEXT,
  p_vehicle_required     TEXT,
  p_item_size            TEXT,
  p_pickup_location      TEXT,
  p_destination_location TEXT,
  p_license_plate        TEXT,
  p_assigned_driver_id   UUID DEFAULT NULL,
  p_item_length_cm       NUMERIC DEFAULT NULL,
  p_item_width_cm        NUMERIC DEFAULT NULL,
  p_item_height_cm       NUMERIC DEFAULT NULL
)
RETURNS public.tasks
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_row public.tasks;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'AUTH_REQUIRED' USING ERRCODE = 'P0001';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'ADMIN_ONLY' USING ERRCODE = 'P0001';
  END IF;

  IF p_item_name IS NULL OR btrim(p_item_name) = '' THEN
    RAISE EXCEPTION 'ITEM_NAME_REQUIRED' USING ERRCODE = 'P0001';
  END IF;

  IF p_license_plate IS NULL OR btrim(p_license_plate) = '' THEN
    RAISE EXCEPTION 'LICENSE_PLATE_REQUIRED' USING ERRCODE = 'P0001';
  END IF;

  IF p_item_length_cm IS NULL OR p_item_width_cm IS NULL OR p_item_height_cm IS NULL THEN
    IF NOT (p_item_length_cm IS NULL AND p_item_width_cm IS NULL AND p_item_height_cm IS NULL) THEN
      RAISE EXCEPTION 'DIMENSIONS_INCOMPLETE' USING ERRCODE = 'P0001';
    END IF;
  ELSIF p_item_length_cm <= 0 OR p_item_width_cm <= 0 OR p_item_height_cm <= 0 THEN
    RAISE EXCEPTION 'DIMENSIONS_INVALID' USING ERRCODE = 'P0001';
  END IF;

  INSERT INTO public.tasks (
    admin_id,
    assigned_driver_id,
    task_type,
    item_name,
    vehicle_required,
    item_size,
    item_length_cm,
    item_width_cm,
    item_height_cm,
    license_plate,
    pickup_location,
    destination_location,
    status
  ) VALUES (
    v_actor,
    p_assigned_driver_id,
    btrim(p_task_type),
    btrim(p_item_name),
    btrim(p_vehicle_required),
    btrim(p_item_size),
    p_item_length_cm,
    p_item_width_cm,
    p_item_height_cm,
    upper(btrim(p_license_plate)),
    btrim(p_pickup_location),
    btrim(p_destination_location),
    'PENDING'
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
-- 3. Exact grants - authenticated only; anon must never reach this RPC
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.create_task_atomic_v2(
  TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, UUID, NUMERIC, NUMERIC, NUMERIC
) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.create_task_atomic_v2(
  TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, UUID, NUMERIC, NUMERIC, NUMERIC
) TO authenticated;

-- Refresh PostgREST so the new columns and function signature are discoverable.
NOTIFY pgrst, 'reload schema';

COMMIT;
