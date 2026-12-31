import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Offline contract test for `supabase/patch_evidence_object_guard.sql`.
///
/// This proves the PATCH FILE contains the required guard. It does NOT prove
/// the patch is applied to the remote database — only applying it and running
/// the verification queries in the file can prove that.
void main() {
  late String sql;

  setUpAll(() {
    sql = File('supabase/patch_evidence_object_guard.sql').readAsStringSync();
  });

  group('Evidence object-existence guard contract', () {
    test('preserves the existing five-parameter RPC signature', () {
      expect(
        sql,
        contains(
          'CREATE OR REPLACE FUNCTION public.update_task_status_atomic(',
        ),
      );
      expect(sql, contains('p_task_id       UUID'));
      expect(sql, contains('p_new_status    public.task_status'));
      expect(sql, contains('p_evidence_type TEXT'));
      expect(sql, contains('p_file_path     TEXT'));
      expect(sql, contains('p_reason        TEXT'));
    });

    test('queries storage.objects at the exact bucket and path', () {
      expect(sql, contains('FROM storage.objects o'));
      expect(sql, contains("o.bucket_id = 'task_evidence'"));
      expect(sql, contains('o.name = v_evidence_path'));
    });

    test('rejects a missing object before committing', () {
      expect(sql, contains("RAISE EXCEPTION 'EVIDENCE_OBJECT_MISSING'"));
      // The guard runs before the UPDATE of public.tasks.
      final guard = sql.indexOf('EVIDENCE_OBJECT_MISSING');
      final update = sql.indexOf('UPDATE public.tasks SET');
      expect(guard, greaterThan(0));
      expect(update, greaterThan(guard));
    });

    test('validates owner with owner_id and the deprecated owner fallback', () {
      expect(sql, contains("to_jsonb(o) ->> 'owner_id'"));
      expect(sql, contains("to_jsonb(o) ->> 'owner'"));
      expect(sql, contains("RAISE EXCEPTION 'EVIDENCE_OWNER_MISMATCH'"));
    });

    test('validates path shape, MIME type and size', () {
      expect(sql, contains("RAISE EXCEPTION 'EVIDENCE_PATH_INVALID'"));
      expect(sql, contains("RAISE EXCEPTION 'EVIDENCE_MIME_INVALID'"));
      expect(sql, contains("RAISE EXCEPTION 'EVIDENCE_SIZE_INVALID'"));
      expect(sql, contains('image/jpeg'));
      expect(sql, contains('5242880'));
    });

    test('is idempotent for a retried transition', () {
      expect(sql, contains('IF v_old_status = p_new_status THEN'));
      expect(sql, contains('RETURN v_row;'));
    });

    test('keeps SECURITY DEFINER and a fixed search_path', () {
      expect(sql, contains('SECURITY DEFINER'));
      expect(sql, contains('SET search_path = public, pg_temp'));
    });

    test('keeps the authenticated-only grant surface', () {
      expect(sql, contains('REVOKE ALL ON FUNCTION'));
      expect(sql, contains('FROM PUBLIC, anon'));
      expect(sql, contains('TO authenticated'));
    });

    test('is explicitly marked as not applied', () {
      expect(sql, contains('STATUS: NOT APPLIED'));
    });
  });
}
