-- ============================================================================
-- Dispatch & Tracking — FCM single-path enforcement (P1-3 / P1-4, PHASE 3)
-- ============================================================================
-- Live audit 2026-10-07 found THREE notification paths on the same Edge
-- Function, where the mandated one was dead and the two Dashboard-created
-- Database Webhooks were the only active ones:
--
--   path 1 (mandated, DEAD)   tasks.on_task_created_notify / on_task_changed_notify
--                             -> public.notify_fcm_webhook() -> pg_net
--     Dead because vault secret `fcm_webhook_secret` did not exist, and the
--     function returns early when it is NULL:
--       RAISE WARNING 'fcm_webhook_secret not configured; skipping FCM webhook'
--     Proof: it produced ZERO rows in net._http_response.
--
--   path 2 (ACTIVE, duplicate) tasks."send-fcm-notification"
--                              -> supabase_functions.http_request(...)
--   path 3 (ACTIVE, duplicate) task_history."send-fcm-notification2"
--                              -> supabase_functions.http_request(...)
--     Proof: supabase_functions.hooks held 152 invocations (81 + 71); every
--     row in net._http_response traced back to these two (87x HTTP 400 with
--     the OLD function's "Missing required fields", then 7x HTTP 500 with the
--     NEW function's "Server not configured" after the 2026-10-07 deploy).
--     Both also embed the project's service_role JWT in plaintext inside
--     pg_trigger.tgargs.
--
-- This patch keeps path 1 (the mandated architecture) and retires paths 2/3.
-- It does NOT touch the P0 RPCs, task_history RLS, tasks RLS, task_evidence,
-- the state machine, Flutter, tracking, or Maps. The only trigger it removes
-- is the duplicate notification transport.
--
-- ROLLBACK: the exact recreating DDL for both triggers is kept outside the
-- repository (it contains a live service_role JWT). Re-create them only if the
-- pg_net path has to be abandoned.
--
-- Safe to re-run.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Give the pg_net path the secret it needs. The value is GENERATED here and
--    never hardcoded. Read it back with part 1b and copy it into the Edge
--    Function as WEBHOOK_SECRET — the two must match exactly.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'fcm_webhook_secret') THEN
    RAISE NOTICE '1. vault fcm_webhook_secret sudah ada — tidak diubah.';
  ELSE
    PERFORM vault.create_secret(
      encode(extensions.gen_random_bytes(32), 'hex'),
      'fcm_webhook_secret',
      'Bearer secret the tasks pg_net trigger presents to send-fcm-notification');
    RAISE NOTICE '1. vault fcm_webhook_secret DIBUAT.';
  END IF;
END $$;

-- 1b. Read the value (length only is ever shown in reports).
SELECT name,
       length(decrypted_secret) AS value_len,
       updated_at
FROM vault.decrypted_secrets
WHERE name = 'fcm_webhook_secret';

-- ---------------------------------------------------------------------------
-- 2. Retire the two duplicate Dashboard Database Webhooks.
-- ---------------------------------------------------------------------------
DROP TRIGGER IF EXISTS "send-fcm-notification"  ON public.tasks;
DROP TRIGGER IF EXISTS "send-fcm-notification2" ON public.task_history;

-- Same names have been seen on other tables in this project; drop those too so
-- no sibling of the duplicate path survives.
DO $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT c.relname, t.tgname
    FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_proc  p ON p.oid = t.tgfoid
    WHERE NOT t.tgisinternal
      AND p.proname = 'http_request'
      AND c.relnamespace = 'public'::regnamespace
  LOOP
    EXECUTE format('DROP TRIGGER %I ON public.%I', r.tgname, r.relname);
    RAISE NOTICE '2. dropped duplicate webhook trigger %.%', r.relname, r.tgname;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------------
-- 3. Post-condition. Fails loudly rather than leaving the DB half-changed.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_pgnet INT;
  v_hook  INT;
BEGIN
  SELECT count(*) INTO v_pgnet
  FROM pg_trigger t JOIN pg_proc p ON p.oid = t.tgfoid
  WHERE NOT t.tgisinternal AND p.proname = 'notify_fcm_webhook'
    AND t.tgrelid = 'public.tasks'::regclass;

  SELECT count(*) INTO v_hook
  FROM pg_trigger t JOIN pg_proc p ON p.oid = t.tgfoid
  WHERE NOT t.tgisinternal AND p.proname = 'http_request'
    AND t.tgrelid::regclass::text LIKE 'public.%';

  IF v_pgnet <> 2 THEN
    RAISE EXCEPTION '3. FAILED: expected 2 pg_net triggers on tasks, found %', v_pgnet;
  END IF;
  IF v_hook <> 0 THEN
    RAISE EXCEPTION '3. FAILED: % duplicate Database Webhook trigger(s) remain', v_hook;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'fcm_webhook_secret') THEN
    RAISE EXCEPTION '3. FAILED: vault fcm_webhook_secret missing';
  END IF;

  RAISE NOTICE '3. OK: exactly one notification path (pg_net -> send-fcm-notification).';
END $$;

-- ---------------------------------------------------------------------------
-- 4. Verify.
-- ---------------------------------------------------------------------------
SELECT c.relname AS table_name, t.tgname AS trigger_name, p.proname AS function_name
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_proc  p ON p.oid = t.tgfoid
WHERE NOT t.tgisinternal AND c.relname IN ('tasks', 'task_history')
ORDER BY c.relname, t.tgname;
