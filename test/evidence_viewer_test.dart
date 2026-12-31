import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dispatch_tracking/features/evidence/presentation/evidence_viewer.dart';
import 'package:dispatch_tracking/features/tasks/data/task_repository.dart';

Widget _thumbnail({required Future<String?> Function() resolveUrl}) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: EvidenceThumbnail(
          label: 'Bukti Pengambilan',
          taskId: 'task-1',
          evidenceType: 'Pickup',
          storagePath: 'task-1/pickup.jpg',
          resolveUrl: resolveUrl,
        ),
      ),
    ),
  );
}

void main() {
  group('EvidenceThumbnail', () {
    testWidgets('shows a loading state while the URL is signed', (
      tester,
    ) async {
      final gate = Completer<String?>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete(null);
      });

      await tester.pumpWidget(_thumbnail(resolveUrl: () => gate.future));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Bukti Pengambilan'), findsOneWidget);
    });

    testWidgets('shows an error state with retry when signing fails', (
      tester,
    ) async {
      var calls = 0;
      await tester.pumpWidget(
        _thumbnail(
          resolveUrl: () async {
            calls++;
            return null;
          },
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('Bukti tidak dapat dimuat.'), findsOneWidget);
      expect(find.text('Coba Lagi'), findsOneWidget);

      await tester.tap(find.text('Coba Lagi'));
      await tester.pump();
      await tester.pump();

      expect(calls, 2);
    });

    testWidgets('tapping opens a full-screen zoomable viewer', (tester) async {
      await tester.pumpWidget(
        _thumbnail(
          resolveUrl: () async => 'https://example.test/task-1/pickup.jpg',
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('Ketuk untuk memperbesar'), findsOneWidget);

      await tester.tap(find.byType(InkWell).first);
      await tester.pumpAndSettle();

      expect(find.byType(EvidenceViewerPage), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(EvidenceViewerPage),
          matching: find.text('Bukti Pengambilan'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Task: task-1'), findsOneWidget);
      expect(find.textContaining('Tipe: Pickup'), findsOneWidget);
      expect(find.textContaining('Path: task-1/pickup.jpg'), findsOneWidget);

      // The Admin can return to the task details.
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      expect(find.byType(EvidenceViewerPage), findsNothing);
      expect(find.text('Bukti Pengambilan'), findsOneWidget);
    });
  });

  group('Private Storage authorization contract', () {
    late String sql;

    setUpAll(() {
      sql = File('supabase/patch_final.sql').readAsStringSync();
    });

    test('the bucket remains private and image-only', () {
      final bucket = RegExp(r'INSERT INTO storage\.buckets[\s\S]*?;')
          .firstMatch(sql)
          ?.group(0);
      expect(bucket, isNotNull);
      expect(bucket, contains('false'));
      expect(bucket, contains('image/jpeg'));
      expect(bucket, contains('5242880'));
    });

    test('read access is scoped through can_read_evidence + is_admin', () {
      expect(sql, contains('CREATE POLICY "Evidence storage: read scoped"'));
      expect(sql, contains('public.can_read_evidence('));
      final helper = RegExp(
        r'CREATE OR REPLACE FUNCTION public\.can_read_evidence[\s\S]*?\$\$;',
      ).firstMatch(sql)?.group(0);
      expect(helper, isNotNull);
      expect(helper, contains('public.is_admin()'));
      expect(helper, contains('public.is_assigned_driver('));
    });

    test('signed URLs are short-lived, not permanent', () {
      expect(TaskRepository.evidenceUrlTtlSeconds, 3600);
      expect(TaskRepository.evidenceBucket, 'task_evidence');
      final detail = File(
        'lib/features/tasks/presentation/task_detail_screen.dart',
      ).readAsStringSync();
      expect(detail, contains('EvidenceThumbnail('));
      expect(detail, contains('evidenceUrl('));
    });
  });
}
