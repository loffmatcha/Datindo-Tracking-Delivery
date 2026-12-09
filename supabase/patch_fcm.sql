-- ============================================================================
-- Dispatch & Tracking — FCM (P1-3 / P1-4) database-side patch
-- ============================================================================
-- Apply via Supabase Dashboard → SQL Editor → Run. Safe to re-run.
--
-- Scope: the notification path ONLY. This file does NOT redefine the P0 RPCs,
-- the task_history RLS, the tasks RLS, task_evidence, or the state machine.
--
-- Chosen architecture (one path, no duplicates):
--   tasks AFTER INSERT/UPDATE
--     → public.notify_fcm_webhook()
--     → net.http_post (pg_net, async)
--     → Edge Function send-fcm-notification
--     → Firebase HTTP v1 (OAuth2 JWT-bearer, RS256)
--     → device token in public.users.fcm_token
--
-- The function body and the two triggers already exist in
-- supabase/patch_final.sql §6. They are NOT duplicated here; part 3 only
-- re-creates the triggers if they are missing, and tells you where to look if
-- the function itself is missing.
-- ============================================================================


-- ============================================================================
-- 1. Vault secret shared with the Edge Function
--    The value is GENERATED here, never hardcoded, and never committed.
--    Copy the value part 1b prints into:  supabase secrets set WEBHOOK_SECRET=…
-- ============================================================================
DO $$
DECLARE
  v_new TEXT;
BEGIN
  IF EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'fcm_webhook_secret') THEN
    RAISE NOTICE '1. vault fcm_webhook_secret sudah ada — tidak diubah.';
  ELSE
    -- 32 random bytes, hex-encoded: 64 chars, no quoting hazards.
    v_new := encode(extensions.gen_random_bytes(32), 'hex');
    PERFORM vault.create_secret(
      v_new,
      'fcm_webhook_secret',
      'Bearer secret the tasks webhook presents to send-fcm-notification'
    );
    RAISE NOTICE '1. vault fcm_webhook_secret DIBUAT. Jalankan bagian 1b untuk membaca nilainya.';
  END IF;
END $$;

-- 1b. READ THE SECRET — copy the output, do not paste it into any file.
SELECT decrypted_secret AS webhook_secret_copy_this
FROM vault.decrypted_secrets
WHERE name = 'fcm_webhook_secret';


-- ============================================================================
-- 2. Is the pg_net path actually wired in this database?
--    (Phase 1 asked whether the repo matches live. This answers it.)
-- ============================================================================
-- 2a. Every trigger on public.tasks. Expected EXACTLY two rows:
--       on_task_created_notify, on_task_changed_notify
--     Any third row whose function is supabase_functions.http_request or
--     supabase_functions.hook_* is a Dashboard-created Database Webhook — a
--     DUPLICATE notification path. Drop it (see part 4).
SELECT t.tgname,
       pg_get_triggerdef(t.oid) AS definition
FROM pg_trigger t
WHERE t.tgrelid = 'public.tasks'::regclass
  AND NOT t.tgisinternal
ORDER BY t.tgname;

-- 2b. Does the dispatcher function exist, and is pg_net installed?
SELECT p.proname,
       p.prosecdef AS security_definer,
       pg_get_function_identity_arguments(p.oid) AS args
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.proname = 'notify_fcm_webhook';

SELECT extname, extnamespace::regnamespace AS installed_in
FROM pg_extension
WHERE extname = 'pg_net';

-- 2c. The URL the function will call. Must be this project's ref.
SELECT 'https://sqfzcotvgcuyfohfepjx.supabase.co/functions/v1/send-fcm-notification'
       AS expected_url;


-- ============================================================================
-- 3. Re-create the two triggers if part 2a returned fewer than two rows.
--    (The function body is NOT redefined here — if part 2b returned zero rows,
--     run §6 of supabase/patch_final.sql instead; do not hand-edit this file.)
-- ============================================================================
DO $$
DECLARE
  v_fn   INT;
  v_made TEXT[] := '{}';
BEGIN
  SELECT count(*) INTO v_fn
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'notify_fcm_webhook';

  IF v_fn = 0 THEN
    RAISE EXCEPTION
      '3. public.notify_fcm_webhook() tidak ada. Jalankan §6 supabase/patch_final.sql dulu, lalu ulangi file ini.';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                 WHERE tgrelid='public.tasks'::regclass
                   AND tgname='on_task_created_notify' AND NOT tgisinternal) THEN
    CREATE TRIGGER on_task_created_notify
      AFTER INSERT ON public.tasks
      FOR EACH ROW EXECUTE FUNCTION public.notify_fcm_webhook();
    v_made := v_made || 'on_task_created_notify';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                 WHERE tgrelid='public.tasks'::regclass
                   AND tgname='on_task_changed_notify' AND NOT tgisinternal) THEN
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
    v_made := v_made || 'on_task_changed_notify';
  END IF;

  IF array_length(v_made, 1) IS NULL THEN
    RAISE NOTICE '3. kedua trigger sudah ada — tidak ada yang dibuat.';
  ELSE
    RAISE NOTICE '3. trigger dibuat: %', array_to_string(v_made, ', ');
  END IF;
END $$;


-- ============================================================================
-- 4. Evidence AFTER a mutation — run this after exercising one task event.
--    This is the ground truth for "did the webhook actually fire and what did
--    the Edge Function answer?". net is the pg_net schema.
-- ============================================================================
SELECT id,
       status_code,
       left(content, 400)  AS response_body,
       left(error_msg, 200) AS pg_net_error,
       created
FROM net._http_response
ORDER BY created DESC
LIMIT 10;
