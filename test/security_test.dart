import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dispatch_tracking/core/constants/supabase_config.dart';
import 'package:dispatch_tracking/core/constants/enums.dart';

/// Live database tests only run when explicitly requested:
///
///   flutter test --dart-define=LIVE_DB_TEST=true
///
/// They need an authenticated session against the real Supabase project, so
/// they are opt-in. Everything in the first group runs offline.
const bool _liveDbTest = bool.fromEnvironment('LIVE_DB_TEST');

void main() {
  // ────────────────────────────────────────────────────────────────────
  // Offline: the security controls the patch is required to install.
  // This proves the PATCH FILE is correct. It does NOT prove the patch has
  // been applied to the database — only the live group below can show that.
  // ────────────────────────────────────────────────────────────────────
  group('Security contract in supabase/patch_final.sql', () {
    late String sql;

    setUpAll(() {
      sql = File('supabase/patch_final.sql').readAsStringSync();
    });

    test('evidence bucket is private', () {
      final insert = RegExp(r'INSERT INTO storage\.buckets[\s\S]*?;')
          .firstMatch(sql)
          ?.group(0);
      expect(insert, isNotNull, reason: 'no bucket definition found');

      // `public` is false, and nothing in the statement forces it to true.
      expect(insert, contains('false'));
      expect(insert, isNot(matches(RegExp(r'\btrue\b'))));
      // Re-running the patch must re-assert privacy, not leave it as-is.
      expect(insert, matches(RegExp(r'DO UPDATE\s+SET public\s+= false')));
      // Upload limits are enforced by Storage, not by the client.
      expect(insert, contains('file_size_limit'));
      expect(insert, contains('allowed_mime_types'));
    });

    test('the blanket "any authenticated user" storage policies are dropped', () {
      expect(
        sql,
        contains(
          'DROP POLICY IF EXISTS "Drivers can upload evidence for their tasks"',
        ),
      );
      expect(
        sql,
        contains(
          'DROP POLICY IF EXISTS "Drivers can view their own evidence, Admins can view all"',
        ),
      );
    });

    test('storage policies are scoped to the assigned driver or an admin', () {
      expect(sql, contains('public.is_assigned_driver('));
      expect(sql, contains('public.is_admin()'));
      expect(sql, contains('Evidence storage: read scoped'));
      expect(sql, contains('Evidence storage: insert scoped'));
    });

    test('a malformed storage path cannot satisfy the policy', () {
      // storage_object_task_id returns NULL for a non-UUID folder, so the
      // ownership predicate is NULL → denied rather than erroring.
      expect(sql, contains('storage_object_task_id'));
      expect(sql, contains('ELSE NULL'));
    });

    test('task_evidence has no client-side write policy', () {
      expect(sql, contains('ENABLE ROW LEVEL SECURITY'));
      expect(sql, contains('"Evidence: read own task or admin"'));
      expect(sql, isNot(contains('ON public.task_evidence FOR INSERT')));
      expect(sql, isNot(contains('ON public.task_evidence FOR UPDATE')));
      expect(sql, isNot(contains('ON public.task_evidence FOR DELETE')));
    });

    test('duplicate evidence is constrained per (task, type)', () {
      expect(sql, contains('UNIQUE (task_id, evidence_type)'));
      expect(sql, contains('ON CONFLICT (task_id, evidence_type)'));
    });

    test('the mutation RPCs refuse anonymous callers', () {
      for (final fn in const [
        'update_task_status_atomic',
        'reject_task_atomic',
        'assign_task_atomic',
        'create_task_atomic',
      ]) {
        expect(sql, contains('REVOKE ALL ON FUNCTION public.$fn'));
        expect(sql, contains('FROM PUBLIC, anon'));
        expect(sql, contains('GRANT EXECUTE ON FUNCTION public.$fn'));
      }
    });

    test(
      'the status RPC derives the actor from the JWT, not from a parameter',
      () {
        expect(sql, contains('v_actor            UUID := auth.uid()'));
        // `driverId` must never be a parameter the client can set.
        expect(sql, isNot(contains('p_driver_id')));
      },
    );

    test('PICKED_UP and COMPLETED are gated on evidence server-side', () {
      expect(sql, contains('EVIDENCE_REQUIRED_PICKUP'));
      expect(sql, contains('EVIDENCE_REQUIRED_DELIVERY'));
    });

    test('the transition whitelist matches the fixed business flow', () {
      expect(
        sql,
        contains("v_old_status = 'PENDING'     AND p_new_status = 'ACCEPTED'"),
      );
      expect(
        sql,
        contains(
          "v_old_status = 'ACCEPTED'    AND p_new_status = 'ON_THE_WAY'",
        ),
      );
      expect(
        sql,
        contains("v_old_status = 'ON_THE_WAY'  AND p_new_status = 'PICKED_UP'"),
      );
      expect(
        sql,
        contains("v_old_status = 'PICKED_UP'   AND p_new_status = 'COMPLETED'"),
      );
    });

    test('exactly two task webhook triggers are defined', () {
      final creates = RegExp(r'CREATE TRIGGER (\w+)')
          .allMatches(sql)
          .map((m) => m.group(1))
          .where((name) => name!.contains('notify'))
          .toList();
      expect(creates.toSet(), {
        'on_task_created_notify',
        'on_task_changed_notify',
      });
      expect(creates.length, 2, reason: 'duplicate triggers would double-send');
    });

    test('the webhook cannot fail the mutation it reports on', () {
      // The dispatch is wrapped so a transport error becomes a warning.
      expect(sql, contains('FCM webhook dispatch failed'));
      expect(sql, contains('RAISE WARNING'));
      expect(sql, contains('timeout_milliseconds'));
    });

    test('the webhook secret is not hardcoded', () {
      expect(sql, contains('vault.decrypted_secrets'));
      expect(sql, contains("name = 'fcm_webhook_secret'"));
    });
  });

  // ────────────────────────────────────────────────────────────────────
  // Offline: the Dart enum names must match the PostgreSQL enum labels, or
  // every history row fails to parse.
  // ────────────────────────────────────────────────────────────────────
  group('Task vehicle-info migration contract', () {
    late String schema;
    late String migration;

    setUpAll(() {
      schema = File('supabase/schema.sql').readAsStringSync();
      migration = File('supabase/patch_task_vehicle_info.sql')
          .readAsStringSync();
    });

    test('schema and migration add the new task columns', () {
      for (final column in const [
        'item_name',
        'item_length_cm',
        'item_width_cm',
        'item_height_cm',
        'license_plate',
      ]) {
        expect(schema, contains(column));
        expect(migration, contains(column));
      }
    });

    test('dimensions are optional but all-or-none and positive', () {
      expect(schema, contains('tasks_item_dimensions_all_or_none'));
      expect(migration, contains('tasks_item_dimensions_all_or_none'));
      expect(migration, contains('DIMENSIONS_INCOMPLETE'));
      expect(migration, contains('DIMENSIONS_INVALID'));
    });

    test('driver plate is nullable but existing data is preserved', () {
      expect(schema, contains('license_plate TEXT,'));
      expect(migration, contains('ALTER COLUMN license_plate DROP NOT NULL'));
      expect(migration, isNot(contains('DROP COLUMN')));
    });

    test('v2 enforces item name and task plate server-side', () {
      expect(migration, contains('create_task_atomic_v2'));
      expect(migration, contains('ITEM_NAME_REQUIRED'));
      expect(migration, contains('LICENSE_PLATE_REQUIRED'));
      expect(migration, contains('upper(btrim(p_license_plate))'));
    });

    test('the legacy RPC remains available for older clients', () {
      expect(migration, isNot(contains('DROP FUNCTION')));
      expect(migration, contains('create_task_atomic_v2'));
      expect(migration, contains('legacy'));
    });

    test('v2 is callable only by authenticated users', () {
      expect(
        migration,
        contains('REVOKE ALL ON FUNCTION public.create_task_atomic_v2'),
      );
      expect(migration, contains('FROM PUBLIC, anon'));
      expect(
        migration,
        contains('GRANT EXECUTE ON FUNCTION public.create_task_atomic_v2'),
      );
      expect(migration, contains('TO authenticated'));
    });
  });

  group('Enum names match the database', () {
    late String sql;

    setUpAll(() => sql = File('supabase/patch_final.sql').readAsStringSync());

    test(
      'every TaskAction name appears in the SQL enum or is added by patch',
      () {
        for (final action in TaskAction.values) {
          final inBase = sql.contains("'${action.name}'");
          final inPatch = sql.contains(
            "ADD VALUE IF NOT EXISTS '${action.name}'",
          );
          expect(
            inBase || inPatch,
            isTrue,
            reason: '${action.name} has no counterpart in the database enum',
          );
        }
      },
    );

    test('evidence type names match the CHECK constraint', () {
      expect(sql, contains("CHECK (evidence_type IN ('PICKUP', 'DELIVERY'))"));
      expect(EvidenceType.values.map((e) => e.name).toSet(), {
        'PICKUP',
        'DELIVERY',
      });
    });
  });

  // ────────────────────────────────────────────────────────────────────
  // Offline: P1 — the audit trail and the evidence columns are server-only.
  //
  // Both defects were reproduced live (2026-10-07): a driver could POST a
  // forged TASK_COMPLETED row to /rest/v1/task_history (201), and could
  // PATCH tasks.pickup_evidence_url (200) or PATCH status ON_THE_WAY →
  // PICKED_UP with task_evidence left EMPTY (200), skipping the evidence gate.
  // These assertions lock the fix into the canonical schema so a fresh
  // bootstrap cannot reintroduce either hole.
  // ────────────────────────────────────────────────────────────────────
  group('P1: history and evidence are server-only', () {
    late String schema;
    late String patch;

    setUpAll(() {
      schema = File('supabase/schema.sql').readAsStringSync();
      patch = File('supabase/patch_p1_security.sql').readAsStringSync();
    });

    test('task_history has a read policy and no client write policy', () {
      expect(
        schema,
        contains('CREATE POLICY "History: select" ON task_history'),
      );
      expect(schema, isNot(contains('ON task_history FOR INSERT')));
      expect(schema, isNot(contains('ON task_history FOR UPDATE')));
      expect(schema, isNot(contains('ON task_history FOR DELETE')));
    });

    test('history is still readable by its actor and by admins', () {
      // Tightening writes must not narrow reads: the driver history screen and
      // the admin history screen both read this table directly.
      expect(schema, contains('is_admin() OR actor_id = auth.uid()'));
    });

    test('tasks UPDATE is admin-only, so a driver cannot forge evidence', () {
      expect(
        schema,
        isNot(contains('FOR UPDATE USING (is_admin() OR assigned_driver_id')),
      );
      expect(
        schema,
        contains(
          'CREATE POLICY "Tasks: update admin only" ON tasks FOR UPDATE '
          'USING (is_admin()) WITH CHECK (is_admin())',
        ),
      );
    });

    test('drivers still reach the state machine through the RPC', () {
      // The evidence gate lives in the RPC and must stay there.
      expect(patch, contains('EVIDENCE_REQUIRED_PICKUP'));
      expect(patch, contains('EVIDENCE_REQUIRED_DELIVERY'));
      expect(schema, isNot(contains('EVIDENCE_REQUIRED')));
    });

    test('the patch drops policies by polcmd, not by hardcoded name', () {
      // The live project carries policy names this repo never declared, so the
      // patch must enumerate pg_policy rather than name each one.
      expect(patch, contains('FROM pg_policy'));
      expect(patch, contains("p.polcmd IN ('a', 'w', 'd', '*')"));
      expect(patch, contains("p.polcmd IN ('w', '*')"));
    });

    test('the patch fails loudly if a write policy survives', () {
      expect(patch, contains('P1 FAILED'));
      expect(patch, contains('RAISE EXCEPTION'));
    });
  });

  // ────────────────────────────────────────────────────────────────────
  // Live — opt in with --dart-define=LIVE_DB_TEST=true
  //
  // Everything below runs with the publishable (anon) key and NO user
  // session. That is enough to answer the only question source code cannot:
  // *has the patch actually been applied to this project?* A missing table
  // or a missing function is indistinguishable from a correct refusal when
  // you only read the patch file.
  // ────────────────────────────────────────────────────────────────────
  group('Live: is patch_final.sql applied?', () {
    const nil = '00000000-0000-0000-0000-000000000000';
    late SupabaseClient supabase;

    setUpAll(() async {
      // A bare client, deliberately — no Supabase.initialize, no auth
      // storage, no plugins. These probes must run headless and must prove
      // what an ANONYMOUS caller can and cannot do.
      supabase = SupabaseClient(
        SupabaseConfig.url,
        SupabaseConfig.publishableKey,
      );
    });

    /// True when PostgREST could not find the function or table at all —
    /// i.e. the object does not exist in the database.
    bool isMissing(PostgrestException e) =>
        e.code == 'PGRST202' ||
        e.code == 'PGRST205' ||
        e.message.contains('Could not find the function') ||
        e.message.contains('Could not find the table') ||
        e.message.contains('schema cache');

    test('the task_evidence table exists', () async {
      try {
        await supabase.from('task_evidence').select('id').limit(1);
      } on PostgrestException catch (e) {
        expect(
          isMissing(e),
          isFalse,
          reason:
              'task_evidence is absent — run supabase/patch_final.sql '
              'in the Supabase SQL editor. Raw error: $e',
        );
      }
    });

    test(
      'the patched mutation RPCs exist and refuse an anonymous caller',
      () async {
        final probes = <String, Map<String, dynamic>>{
          'update_task_status_atomic': {
            'p_task_id': nil,
            'p_new_status': 'ACCEPTED',
            'p_evidence_type': null,
            'p_file_path': null,
            'p_reason': null,
          },
          'reject_task_atomic': {
            'p_task_id': nil,
            'p_reason': 'probe',
            'p_suggested_driver_id': null,
          },
          'assign_task_atomic': {'p_task_id': nil, 'p_new_driver_id': nil},
          'create_task_atomic': {
            'p_task_type': 'probe',
            'p_vehicle_required': 'probe',
            'p_item_size': 'probe',
            'p_pickup_location': 'probe',
            'p_destination_location': 'probe',
            'p_assigned_driver_id': null,
          },
          'create_task_atomic_v2': {
            'p_task_type': 'probe',
            'p_item_name': 'probe',
            'p_vehicle_required': 'probe',
            'p_item_size': 'probe',
            'p_pickup_location': 'probe',
            'p_destination_location': 'probe',
            'p_license_plate': 'B 0000 PROBE',
            'p_assigned_driver_id': null,
            'p_item_length_cm': null,
            'p_item_width_cm': null,
            'p_item_height_cm': null,
          },
        };

        for (final entry in probes.entries) {
          PostgrestException? failure;
          try {
            await supabase.rpc(entry.key, params: entry.value);
          } on PostgrestException catch (e) {
            failure = e;
          }

          expect(
            failure,
            isNotNull,
            reason:
                '${entry.key} succeeded with no session — mutations are '
                'not authenticated',
          );
          expect(
            isMissing(failure!),
            isFalse,
            reason:
                '${entry.key} does not exist — run supabase/patch_final.sql. '
                'Raw error: $failure',
          );
          // Reaching either of these means the function ran and refused:
          // EXECUTE was revoked from anon, or the body hit its auth check.
          expect(
            failure.message.contains('UNAUTHENTICATED') ||
                failure.message.contains('permission denied') ||
                failure.code == '42501',
            isTrue,
            reason:
                '${entry.key} refused an anonymous caller for the wrong '
                'reason: $failure',
          );
        }
      },
    );

    test('the legacy non-atomic overload has been dropped', () async {
      // The pre-patch database exposes this 6-argument VOID/SECURITY INVOKER
      // version. If it still resolves, CREATE OR REPLACE added an overload
      // instead of replacing it.
      PostgrestException? failure;
      try {
        await supabase.rpc(
          'update_task_status_atomic',
          params: {
            'p_task_id': nil,
            'p_new_status': 'ACCEPTED',
            'p_action': 'TASK_ACCEPTED',
            'p_pickup_evidence': null,
            'p_delivery_evidence': null,
            'p_reason': null,
          },
        );
      } on PostgrestException catch (e) {
        failure = e;
      }

      expect(failure, isNotNull);
      expect(
        failure!.code,
        'PGRST202',
        reason: 'the legacy 6-argument overload still exists and is callable',
      );
    });
  }, skip: _liveDbTest ? false : 'Opt in with --dart-define=LIVE_DB_TEST=true');

  group('Live RLS & state machine', () {
    late SupabaseClient supabase;

    setUpAll(() async {
      // Bare client: `Supabase.initialize` needs the shared_preferences
      // platform channel, which does not exist under `flutter test`, so it
      // would abort this group before a single assertion ran. A session is
      // established here only when one is already persisted by the app.
      supabase = SupabaseClient(
        SupabaseConfig.url,
        SupabaseConfig.publishableKey,
      );
    });

    test('an anonymous caller cannot invoke the mutation RPCs', () async {
      // No session is established, so these must be refused by the grant
      // rather than silently succeeding. A `permission denied` (42501) or an
      // `UNAUTHENTICATED` raise both count; "function not found" does not —
      // a missing function also throws, and would otherwise read as a pass.
      PostgrestException? failure;
      try {
        await supabase.rpc(
          'assign_task_atomic',
          params: {
            'p_task_id': '00000000-0000-0000-0000-000000000000',
            'p_new_driver_id': '00000000-0000-0000-0000-000000000000',
          },
        );
      } on PostgrestException catch (e) {
        failure = e;
      }

      expect(
        failure,
        isNotNull,
        reason: 'the call succeeded without a session',
      );
      expect(
        failure!.code,
        isNot('PGRST202'),
        reason: 'assign_task_atomic is missing — run supabase/patch_final.sql',
      );
      expect(
        failure.message.contains('UNAUTHENTICATED') ||
            failure.message.contains('permission denied') ||
            failure.code == '42501',
        isTrue,
        reason: 'refused for the wrong reason: $failure',
      );
    });

    test('driver role escalation is denied', () async {
      final session = supabase.auth.currentSession;
      if (session == null) {
        markTestSkipped('No active session — log in first to exercise RLS.');
        return;
      }

      await expectLater(
        supabase
            .from('users')
            .update({'role': UserRole.ADMIN.name})
            .eq('id', session.user.id),
        throwsA(
          predicate(
            (e) =>
                e.toString().contains('Role escalation denied') ||
                e.toString().contains('row-level security'),
          ),
        ),
      );
    });

    test('the state machine rejects an illegal transition', () async {
      final session = supabase.auth.currentSession;
      if (session == null) {
        markTestSkipped('No active session — log in first to exercise RLS.');
        return;
      }

      final task = await supabase
          .from('tasks')
          .insert({
            'admin_id': session.user.id,
            'task_type': 'State machine probe',
            'vehicle_required': 'Any',
            'item_size': 'Small',
            'pickup_location': 'A',
            'destination_location': 'B',
            'status': 'PENDING',
          })
          .select()
          .single();

      try {
        await expectLater(
          supabase
              .from('tasks')
              .update({'status': 'COMPLETED'})
              .eq('id', task['id']),
          throwsA(
            predicate((e) => e.toString().contains('Illegal transition')),
          ),
        );
      } finally {
        await supabase.from('tasks').delete().eq('id', task['id']);
      }
    });
  }, skip: _liveDbTest ? false : 'Opt in with --dart-define=LIVE_DB_TEST=true');
}
