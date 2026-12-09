-- ============================================================
-- Dispatch & Tracking — Supabase Schema (BASE / RESET ONLY)
-- ============================================================
-- RESET SCRIPT: Run this only on a fresh Supabase project or after
-- dropping all existing tables/types. Never reset a live project.
--
-- ⚠️  THIS FILE ALONE IS NOT SUFFICIENT. The canonical apply order and
--     final-state reference live in `supabase/README.md`.
--
--     Apply order:
--       1. schema.sql                     (this file — base only)
--       2. patch_final.sql                (task_evidence, atomic RPCs,
--                                          storage policies, FCM triggers)
--       3. patch_p1_security.sql          (history/evidence server-only,
--                                          tasks UPDATE admin-only)
--       4. patch_task_vehicle_info.sql    (item_name, dimensions,
--                                          task-level license_plate,
--                                          create_task_atomic_v2)
--       5. patch_fix_handle_new_user.sql  (Auth trigger search_path/role)
--
--     FCM remediation files (`patch_fcm_single_path.sql`,
--     `patch_fcm.sql`, `patch_fcm_http_post_schema.sql`) are optional
--     repair patches. Apply them only when a live audit requires it.
--
--     Final state highlights:
--       * `create_task_atomic` is legacy and intentionally unchanged.
--       * `create_task_atomic_v2` is the current new-task RPC.
--       * `drivers.license_plate` is nullable/deprecated; task plates are
--         stored on `tasks.license_plate`.
--       * `item_name` and the dimension columns already exist on `tasks`.
--       * `patch_final.sql` supersedes the legacy status RPC below and
--         installs `task_evidence`, scoped storage policies and the two
--         pg_net FCM triggers.
--     The Dart enum `TaskAction` also gained PICKUP_PROOF and
--     DELIVERY_PROOF; the ALTER TYPE in patch_final adds them here.
-- ============================================================

-- Create custom enums
CREATE TYPE user_role AS ENUM ('ADMIN', 'DRIVER');
CREATE TYPE task_status AS ENUM ('PENDING', 'ACCEPTED', 'ON_THE_WAY', 'PICKED_UP', 'COMPLETED');
-- Enum values MUST match Dart TaskAction.name exactly
CREATE TYPE task_action AS ENUM (
  'TASK_CREATED',
  'ASSIGNED',
  'TASK_REJECTED',
  'REPLACEMENT_SUGGESTED',
  'TASK_REASSIGNED',
  'TASK_ACCEPTED',
  'STATUS_UPDATED',
  'TASK_COMPLETED'
);

-- Users Table
CREATE TABLE users (
  id UUID REFERENCES auth.users(id) ON DELETE CASCADE PRIMARY KEY,
  name TEXT NOT NULL,
  email TEXT UNIQUE NOT NULL,
  phone TEXT NOT NULL DEFAULT '-',
  role user_role NOT NULL DEFAULT 'DRIVER',
  fcm_token TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Drivers Table (profile extension — name/email/phone live in users)
-- license_plate is legacy/deprecated: task plates are now stored on tasks.
-- It remains nullable so older driver rows keep loading unchanged.
CREATE TABLE drivers (
  id UUID REFERENCES users(id) ON DELETE CASCADE PRIMARY KEY,
  vehicle_type TEXT NOT NULL,
  license_plate TEXT,
  is_online BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Locations Table (realtime driver GPS)
CREATE TABLE locations (
  driver_id UUID REFERENCES drivers(id) ON DELETE CASCADE PRIMARY KEY,
  latitude DOUBLE PRECISION NOT NULL,
  longitude DOUBLE PRECISION NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Tasks Table
-- item_name / license_plate are required for NEW tasks by
-- create_task_atomic_v2 (see supabase/patch_task_vehicle_info.sql), but stay
-- nullable here so existing task rows remain valid. Dimensions are optional
-- and must be supplied all-or-none when present.
CREATE TABLE tasks (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  admin_id UUID REFERENCES users(id) NOT NULL,
  assigned_driver_id UUID REFERENCES drivers(id),
  suggested_driver_id UUID REFERENCES drivers(id),
  task_type TEXT NOT NULL,
  item_name TEXT,
  vehicle_required TEXT NOT NULL,
  item_size TEXT NOT NULL,
  item_length_cm NUMERIC,
  item_width_cm NUMERIC,
  item_height_cm NUMERIC,
  license_plate TEXT,
  pickup_location TEXT NOT NULL,
  destination_location TEXT NOT NULL,
  status task_status NOT NULL DEFAULT 'PENDING',
  rejection_reason TEXT,
  pickup_evidence_url TEXT,
  delivery_evidence_url TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  completed_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT tasks_item_dimensions_all_or_none CHECK (
    (item_length_cm IS NULL AND item_width_cm IS NULL AND item_height_cm IS NULL)
    OR (
      item_length_cm IS NOT NULL
      AND item_width_cm IS NOT NULL
      AND item_height_cm IS NOT NULL
      AND item_length_cm > 0
      AND item_width_cm > 0
      AND item_height_cm > 0
    )
  )
);

-- Task History Table (audit trail)
CREATE TABLE task_history (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  task_id UUID REFERENCES tasks(id) ON DELETE CASCADE NOT NULL,
  actor_id UUID REFERENCES users(id) NOT NULL,
  action task_action NOT NULL,
  from_status task_status,
  to_status task_status,
  reason TEXT,
  related_driver_id UUID REFERENCES drivers(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================
-- Database View: driver_profiles (drivers + users joined)
-- Used by DriverRepository.getDriversStream() for realtime
-- ============================================================
CREATE OR REPLACE VIEW driver_profiles AS
SELECT
  d.id,
  d.vehicle_type,
  d.license_plate,
  d.is_online,
  d.created_at,
  d.updated_at,
  u.name,
  u.phone,
  u.email
FROM drivers d
JOIN users u ON d.id = u.id;

-- ============================================================
-- RLS
-- ============================================================
ALTER TABLE users ENABLE ROW LEVEL SECURITY;
ALTER TABLE drivers ENABLE ROW LEVEL SECURITY;
ALTER TABLE locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE task_history ENABLE ROW LEVEL SECURITY;

-- Helper to check if current user is admin
CREATE OR REPLACE FUNCTION is_admin() RETURNS BOOLEAN AS $$
  SELECT EXISTS (SELECT 1 FROM users WHERE id = auth.uid() AND role = 'ADMIN');
$$ LANGUAGE sql SECURITY DEFINER;

-- Users policies
CREATE POLICY "Users: select own or admin" ON users FOR SELECT USING (auth.uid() = id OR is_admin());
CREATE POLICY "Users: admin manage" ON users FOR ALL USING (is_admin());
CREATE POLICY "Users: update own" ON users FOR UPDATE USING (auth.uid() = id);

-- Drivers policies
CREATE POLICY "Drivers: select own or admin" ON drivers FOR SELECT USING (auth.uid() = id OR is_admin());
CREATE POLICY "Drivers: admin manage" ON drivers FOR ALL USING (is_admin());
CREATE POLICY "Drivers: update own" ON drivers FOR UPDATE USING (auth.uid() = id);

-- Locations policies
CREATE POLICY "Locations: select own or admin" ON locations FOR SELECT USING (auth.uid() = driver_id OR is_admin());
CREATE POLICY "Locations: driver manage own" ON locations FOR ALL USING (auth.uid() = driver_id);

-- Tasks policies
CREATE POLICY "Tasks: select" ON tasks FOR SELECT USING (is_admin() OR assigned_driver_id = auth.uid());
CREATE POLICY "Tasks: admin insert" ON tasks FOR INSERT WITH CHECK (is_admin());
-- UPDATE is admin-only. A driver must never write this row directly: the
-- evidence columns (pickup_evidence_url / delivery_evidence_url) and `status`
-- are server-owned. Drivers transition through update_task_status_atomic,
-- which is SECURITY DEFINER and enforces the transition whitelist plus the
-- mandatory-photo gates. Letting the assigned driver UPDATE here let them
-- forge both evidence URLs and skip those gates entirely (the BEFORE UPDATE
-- trigger below only checks step legality, never evidence).
CREATE POLICY "Tasks: update admin only" ON tasks FOR UPDATE USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY "Tasks: admin delete" ON tasks FOR DELETE USING (is_admin());

-- Task history policies
-- READ-ONLY for every client. task_history is an audit trail: all writes are
-- made by SECURITY DEFINER RPCs (create_task_atomic, assign_task_atomic,
-- reject_task_atomic, update_task_status_atomic), which run as the table owner
-- and bypass RLS. There is deliberately NO insert/update/delete policy — an
-- INSERT policy here is what allowed a driver to fabricate a TASK_COMPLETED
-- event for themselves.
CREATE POLICY "History: select" ON task_history FOR SELECT USING (is_admin() OR actor_id = auth.uid());

-- ============================================================
-- Security: Prevent Role Escalation (Drivers cannot update restricted fields)
-- ============================================================
CREATE OR REPLACE FUNCTION check_user_update() RETURNS TRIGGER AS $$
BEGIN
  IF NOT is_admin() THEN
    -- Driver is trying to update their own row (or somehow bypassing RLS)
    IF NEW.role != OLD.role OR NEW.email != OLD.email OR NEW.id != OLD.id OR NEW.name != OLD.name OR NEW.phone != OLD.phone THEN
      RAISE EXCEPTION 'Role escalation denied: Drivers can only update fcm_token and updated_at';
    END IF;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS prevent_role_escalation ON users;
CREATE TRIGGER prevent_role_escalation
  BEFORE UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION check_user_update();

-- ============================================================
-- State Machine: Enforce Task Transitions
-- ============================================================
CREATE OR REPLACE FUNCTION check_task_state_machine() RETURNS TRIGGER AS $$
BEGIN
  -- If status changed
  IF NEW.status != OLD.status THEN
    IF OLD.status = 'PENDING' AND NEW.status != 'ACCEPTED' THEN
      RAISE EXCEPTION 'Illegal transition: PENDING can only transition to ACCEPTED';
    ELSIF OLD.status = 'ACCEPTED' AND NEW.status != 'ON_THE_WAY' THEN
      RAISE EXCEPTION 'Illegal transition: ACCEPTED can only transition to ON_THE_WAY';
    ELSIF OLD.status = 'ON_THE_WAY' AND NEW.status != 'PICKED_UP' THEN
      RAISE EXCEPTION 'Illegal transition: ON_THE_WAY can only transition to PICKED_UP';
    ELSIF OLD.status = 'PICKED_UP' AND NEW.status != 'COMPLETED' THEN
      RAISE EXCEPTION 'Illegal transition: PICKED_UP can only transition to COMPLETED';
    ELSIF OLD.status = 'COMPLETED' THEN
      RAISE EXCEPTION 'Illegal transition: COMPLETED tasks cannot change status';
    END IF;
  END IF;
  
  -- Enforce reassignment/rejection rules
  IF NEW.assigned_driver_id IS NULL AND OLD.assigned_driver_id IS NOT NULL THEN
    IF NEW.status != 'PENDING' THEN
      RAISE EXCEPTION 'Task without assigned driver must be in PENDING status';
    END IF;
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS enforce_task_state_machine ON tasks;
CREATE TRIGGER enforce_task_state_machine
  BEFORE UPDATE ON tasks
  FOR EACH ROW EXECUTE FUNCTION check_task_state_machine();

-- ============================================================
-- FCM Webhooks (pg_net required)
-- In Supabase, this is usually mapped in Dashboard (Database Webhooks)
-- Here we define the abstract SQL trigger for documentation.
-- ============================================================
-- CREATE EXTENSION IF NOT EXISTS pg_net;
-- CREATE OR REPLACE FUNCTION invoke_fcm_webhook() RETURNS trigger AS $$
-- BEGIN
--   PERFORM net.http_post(
--     url := 'https://<PROJECT_REF>.supabase.co/functions/v1/send-fcm-notification',
--     headers := '{"Content-Type": "application/json", "Authorization": "Bearer <SERVICE_ROLE_KEY>"}'::jsonb,
--     body := jsonb_build_object('record', NEW, 'old_record', OLD)
--   );
--   RETURN NEW;
-- END;
-- $$ LANGUAGE plpgsql;
-- DROP TRIGGER IF EXISTS on_task_status_changed ON tasks;
-- CREATE TRIGGER on_task_status_changed AFTER UPDATE ON tasks FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION invoke_fcm_webhook();
-- DROP TRIGGER IF EXISTS on_task_assigned ON tasks;
-- CREATE TRIGGER on_task_assigned AFTER INSERT OR UPDATE ON tasks FOR EACH ROW WHEN (OLD.assigned_driver_id IS DISTINCT FROM NEW.assigned_driver_id AND NEW.assigned_driver_id IS NOT NULL) EXECUTE FUNCTION invoke_fcm_webhook();

-- ============================================================
-- Trigger: auth.users INSERT → public.users INSERT
-- ============================================================
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_role public.user_role := 'DRIVER';
BEGIN
  -- Only trusted service-role callers can set app_metadata. User-editable
  -- metadata must never be able to create an ADMIN account.
  IF COALESCE(new.raw_app_meta_data->>'role', '') = 'ADMIN' THEN
    v_role := 'ADMIN';
  END IF;

  INSERT INTO public.users (id, name, email, phone, role)
  VALUES (
    new.id,
    COALESCE(NULLIF(btrim(new.raw_user_meta_data->>'name'), ''), 'User'),
    COALESCE(new.email, ''),
    COALESCE(NULLIF(btrim(new.raw_user_meta_data->>'phone'), ''), '-'),
    v_role
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN new;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ============================================================
-- Realtime: Enable realtime for tables that need it
-- ============================================================
ALTER PUBLICATION supabase_realtime ADD TABLE tasks;
ALTER PUBLICATION supabase_realtime ADD TABLE locations;
ALTER PUBLICATION supabase_realtime ADD TABLE drivers;
ALTER PUBLICATION supabase_realtime ADD TABLE task_history;

-- ============================================================
-- RPC: Atomic Task Status Update
-- ============================================================
CREATE OR REPLACE FUNCTION update_task_status_atomic(
  p_task_id UUID,
  p_new_status task_status,
  p_action task_action,
  p_pickup_evidence TEXT DEFAULT NULL,
  p_delivery_evidence TEXT DEFAULT NULL,
  p_reason TEXT DEFAULT NULL
) RETURNS VOID AS $$
DECLARE
  v_old_status task_status;
  v_assigned_driver_id UUID;
  v_pickup_evidence_url TEXT;
  v_delivery_evidence_url TEXT;
BEGIN
  -- Get current status and driver
  SELECT status, assigned_driver_id, pickup_evidence_url, delivery_evidence_url 
  INTO v_old_status, v_assigned_driver_id, v_pickup_evidence_url, v_delivery_evidence_url
  FROM tasks
  WHERE id = p_task_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Task not found';
  END IF;

  IF v_assigned_driver_id != auth.uid() AND NOT is_admin() THEN
    RAISE EXCEPTION 'Unauthorized to update this task';
  END IF;

  -- Validate evidence requirement
  IF p_new_status = 'PICKED_UP' AND p_pickup_evidence IS NULL AND v_pickup_evidence_url IS NULL THEN
    RAISE EXCEPTION 'Photo evidence is required for PICKED_UP status';
  END IF;

  IF p_new_status = 'COMPLETED' AND p_delivery_evidence IS NULL AND v_delivery_evidence_url IS NULL THEN
    RAISE EXCEPTION 'Photo evidence is required for COMPLETED status';
  END IF;

  -- Update task
  UPDATE tasks
  SET status = p_new_status,
      pickup_evidence_url = COALESCE(p_pickup_evidence, pickup_evidence_url),
      delivery_evidence_url = COALESCE(p_delivery_evidence, delivery_evidence_url),
      updated_at = NOW(),
      completed_at = CASE WHEN p_new_status = 'COMPLETED' THEN NOW() ELSE completed_at END
  WHERE id = p_task_id;

  -- Insert history
  INSERT INTO task_history (task_id, actor_id, action, from_status, to_status, reason, related_driver_id)
  VALUES (p_task_id, auth.uid(), p_action, v_old_status, p_new_status, p_reason, v_assigned_driver_id);
END;
$$ LANGUAGE plpgsql SECURITY INVOKER;

-- ============================================================
-- Storage: Evidence Bucket Configuration
-- ============================================================
INSERT INTO storage.buckets (id, name, public) 
VALUES ('task_evidence', 'task_evidence', false)
ON CONFLICT (id) DO NOTHING;

-- Storage Policies for task_evidence
CREATE POLICY "Drivers can upload evidence for their tasks" 
ON storage.objects FOR INSERT 
WITH CHECK (
  bucket_id = 'task_evidence' 
  AND auth.role() = 'authenticated'
);

CREATE POLICY "Drivers can view their own evidence, Admins can view all" 
ON storage.objects FOR SELECT 
USING (
  bucket_id = 'task_evidence' 
  AND auth.role() = 'authenticated'
);
