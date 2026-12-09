-- ============================================================================
-- Dispatch & Tracking — P1 SECURITY HARDENING (idempotent, additive-ish)
-- ============================================================================
-- Apply via Supabase Dashboard → SQL Editor → Run. Safe to re-run.
--
-- Scope: P1 ONLY. This file does NOT touch the P0 RPCs, the enum, FCM, device
-- code, Maps, tracking, or any P3 RLS sprawl.
--
-- Root causes fixed here (both proven live on 2026-10-07):
--
--   P1-1  `task_history` carried an INSERT policy
--         ("History: insert", WITH CHECK auth.uid() = actor_id OR is_admin()).
--         The audit trail is therefore client-writable: a driver could POST
--         /rest/v1/task_history with actor_id = their own uid and inject a
--         fabricated TASK_COMPLETED event (HTTP 201). An admin could do the
--         same for any actor.
--         → History must be written ONLY by the SECURITY DEFINER RPCs.
--
--   P1-2  `tasks` carried a driver-inclusive UPDATE policy
--         ("Tasks: update", USING is_admin() OR assigned_driver_id = auth.uid())
--         with no column restriction. The assigned driver could therefore
--         PATCH pickup_evidence_url / delivery_evidence_url directly
--         (HTTP 200, forged values persisted) and could PATCH status through a
--         legal one-step transition with no evidence at all
--         (ON_THE_WAY → PICKED_UP, HTTP 200, task_evidence stayed EMPTY) —
--         bypassing EVIDENCE_REQUIRED_PICKUP / EVIDENCE_REQUIRED_DELIVERY.
--         The BEFORE UPDATE trigger `enforce_task_state_machine` only checks
--         that a transition is one step; it never validates evidence.
--         → Evidence and status are server-only. Direct UPDATE is admin-only.
--
-- WHY THIS IS SAFE FOR THE APP:
--   Every client-side write in lib/ goes through an RPC. `grep -rn` over lib/
--   finds no `.update(`, `.insert(` or `.delete(` against `tasks` or
--   `task_history` — those tables are read-only for the Flutter client
--   (SELECT + `.stream()` only). All four mutation RPCs
--   (create/assign/reject/update_task_status_atomic) are SECURITY DEFINER, so
--   they run as the table owner and bypass RLS regardless of these policies.
--
-- NOT FIXED HERE (deliberately, out of P1 scope): the duplicate live-only
--   `tasks` policy set (View tasks / Admin insert tasks / Update tasks /
--   Admin delete tasks) is dropped and replaced by the single canonical
--   admin-only UPDATE policy below; the remaining duplicate SELECT/INSERT/
--   DELETE sets have identical expressions and are left for the P3 pass.
-- ============================================================================


-- ============================================================================
-- 0. ROLLBACK ARTIFACT — print every policy we are about to touch.
--    Read the "Notices" pane of the SQL Editor and SAVE THIS OUTPUT before
--    running step 1. It is the only record of the live policy set, because
--    the live database has drifted from supabase/schema.sql.
-- ============================================================================
DO $$
DECLARE
  r RECORD;
BEGIN
  RAISE NOTICE '=== P1 BEFORE: policies on public.tasks / task_history / task_evidence ===';
  FOR r IN
    SELECT c.relname                                        AS tbl,
           p.polname,
           p.polcmd,
           pg_get_expr(p.polqual, p.polrelid)               AS using_expr,
           pg_get_expr(p.polwithcheck, p.polrelid)          AS check_expr
    FROM pg_policy p
    JOIN pg_class     c ON c.oid = p.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname IN ('tasks', 'task_history', 'task_evidence')
    ORDER BY c.relname, p.polname
  LOOP
    RAISE NOTICE 'BEFORE %.%  cmd=%  using=%  check=%',
      r.tbl, r.polname, r.polcmd, COALESCE(r.using_expr, '-'), COALESCE(r.check_expr, '-');
  END LOOP;
END $$;


-- ============================================================================
-- 1. P1-1 — task_history becomes a server-only audit trail.
--    Drop EVERY write-capable policy, whatever it is named (the live DB
--    carries policy names this repo never declared, so we match on polcmd
--    instead of guessing names).
--      polcmd: r = SELECT, a = INSERT, w = UPDATE, d = DELETE, * = ALL
-- ============================================================================
DO $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT c.relname AS tbl, p.polname, p.polcmd
    FROM pg_policy p
    JOIN pg_class     c ON c.oid = p.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname IN ('task_history', 'task_evidence')
      AND p.polcmd IN ('a', 'w', 'd', '*')
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', r.polname, r.tbl);
    RAISE NOTICE 'P1-1 dropped write policy public.%.% (cmd=%)', r.tbl, r.polname, r.polcmd;
  END LOOP;
END $$;

-- A "*" (FOR ALL) policy also carried SELECT. If dropping it removed the last
-- readable policy, restore read access — history must stay readable by its
-- actor and by admins, exactly as it is today.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_policy p
    JOIN pg_class     c ON c.oid = p.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'task_history'
      AND p.polcmd IN ('r', '*')
  ) THEN
    CREATE POLICY "History: select" ON public.task_history
      FOR SELECT USING (is_admin() OR actor_id = auth.uid());
    RAISE NOTICE 'P1-1 recreated "History: select" (read access preserved)';
  END IF;
END $$;

-- Defence in depth: take the privilege away as well as the policy. The RPCs are
-- SECURITY DEFINER (owner: postgres), so they keep working; PostgREST running
-- as `authenticated` loses the ability to attempt the write at all, even if a
-- future GRANT or policy reopens the door.
-- Rollback: GRANT INSERT, UPDATE, DELETE ON public.task_history TO authenticated;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    EXECUTE 'REVOKE INSERT, UPDATE, DELETE ON public.task_history FROM authenticated';
    RAISE NOTICE 'P1-1 revoked INSERT/UPDATE/DELETE on task_history from authenticated';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE INSERT, UPDATE, DELETE ON public.task_history FROM anon';
    RAISE NOTICE 'P1-1 revoked INSERT/UPDATE/DELETE on task_history from anon';
  END IF;
END $$;


-- ============================================================================
-- 2. P1-2 — tasks evidence/status become server-only.
--    Drop every UPDATE-capable policy (again matched on polcmd, so the
--    live-only "Update tasks" duplicate goes too) and replace with a single
--    admin-only UPDATE policy. Drivers mutate through
--    update_task_status_atomic (SECURITY DEFINER), which enforces
--    NOT_ASSIGNED_DRIVER, the transition whitelist, and the evidence gates.
--
--    SELECT / INSERT / DELETE policies are left exactly as they are: reads are
--    unchanged, and INSERT/DELETE are already admin-only.
-- ============================================================================
DO $$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT p.polname, p.polcmd
    FROM pg_policy p
    JOIN pg_class     c ON c.oid = p.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'tasks'
      AND p.polcmd IN ('w', '*')
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.tasks', r.polname);
    RAISE NOTICE 'P1-2 dropped tasks update policy % (cmd=%)', r.polname, r.polcmd;
  END LOOP;
END $$;

DROP POLICY IF EXISTS "Tasks: admin update" ON public.tasks;
DROP POLICY IF EXISTS "Tasks: update admin only" ON public.tasks;
CREATE POLICY "Tasks: update admin only" ON public.tasks
  FOR UPDATE
  USING (is_admin())
  WITH CHECK (is_admin());


-- ============================================================================
-- 3. POST-CONDITIONS — must print exactly what the verification expects.
-- ============================================================================
DO $$
DECLARE
  v_write_policies INT;
  v_update_policies INT;
BEGIN
  SELECT count(*) INTO v_write_policies
  FROM pg_policy p
  JOIN pg_class c ON c.oid = p.polrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname='public' AND c.relname IN ('task_history','task_evidence')
    AND p.polcmd IN ('a','w','d','*');

  SELECT count(*) INTO v_update_policies
  FROM pg_policy p
  JOIN pg_class c ON c.oid = p.polrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname='public' AND c.relname='tasks' AND p.polcmd IN ('w','*');

  RAISE NOTICE 'P1 POST: task_history/task_evidence write policies = % (expect 0)', v_write_policies;
  RAISE NOTICE 'P1 POST: tasks UPDATE policies                = % (expect 1)', v_update_policies;

  IF v_write_policies <> 0 THEN
    RAISE EXCEPTION 'P1 FAILED: % write policy(ies) still present on task_history/task_evidence', v_write_policies;
  END IF;
  IF v_update_policies <> 1 THEN
    RAISE EXCEPTION 'P1 FAILED: expected exactly 1 tasks UPDATE policy, found %', v_update_policies;
  END IF;

  RAISE NOTICE 'P1 OK';
END $$;
