-- ===========================================================================
-- Fix: auth.users -> public.users trigger failed with:
--   ERROR: type "user_role" does not exist (SQLSTATE 42704)
-- ===========================================================================
-- Root cause:
--   The trigger function referenced the unqualified enum type `user_role`.
--   GoTrue opens its Auth transaction with a search_path that does not always
--   include `public`, so the cast failed and every Auth user creation returned:
--   "Database error creating new user".
--
-- This patch:
--   1. Sets an explicit safe search_path on the trigger function.
--   2. Qualifies the enum type as `public.user_role`.
--   3. Defaults new users to DRIVER.
--   4. Only honors ADMIN from app_metadata, which public clients cannot set.
--
-- Apply this AFTER schema.sql -> patch_final.sql -> patch_p1_security.sql ->
-- patch_task_vehicle_info.sql.
-- Canonical apply order and final state: `supabase/README.md`.
-- Safe to re-run.
-- ===========================================================================

BEGIN;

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

NOTIFY pgrst, 'reload schema';

COMMIT;
