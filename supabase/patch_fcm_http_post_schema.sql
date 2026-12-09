-- PHASE 4 fix (live): correct the pg_net function schema in notify_fcm_webhook.
-- Only the one line changes; every other behaviour is preserved verbatim.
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
    -- Schema is net, NOT the pg_net extension namespace: pg_net registers the
    -- extension in `extensions` but keeps its functions in schema `net`.
    -- Prefixing the call with the extension namespace makes Postgres read it
    -- as a cross-database reference (0A000), which the handler below swallowed
    -- — so no webhook ever fired. Verified live 2026-10-07.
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

-- Post-condition: the body must reference net.http_post and NOT extensions.net.
DO $$
DECLARE v_src TEXT;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO v_src
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'notify_fcm_webhook';

  IF v_src LIKE '%extensions.net.http_post%' THEN
    RAISE EXCEPTION 'FAILED: body still uses extensions.net.http_post';
  END IF;
  IF v_src NOT LIKE '%net.http_post%' THEN
    RAISE EXCEPTION 'FAILED: body does not call net.http_post';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                 WHERE tgrelid='public.tasks'::regclass AND NOT tgisinternal
                   AND tgname IN ('on_task_created_notify','on_task_changed_notify')) THEN
    RAISE EXCEPTION 'FAILED: pg_net triggers missing';
  END IF;
  RAISE NOTICE 'OK: notify_fcm_webhook now calls net.http_post; both triggers present.';
END $$;
