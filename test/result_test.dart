import 'package:flutter_test/flutter_test.dart';
import 'package:dispatch_tracking/core/errors/result.dart';

/// Regression tests for the bug that made every task mutation report an error
/// while the database had in fact been updated.
///
/// `Result<void>` carries `data == null` on SUCCESS. Any code that treats
/// "data is null" as "failure" turns every successful void mutation into a
/// reported failure — the UI shows a red error, the user refreshes, and the
/// change is there. These tests pin the correct semantics down.
void main() {
  group('Result<void> success semantics', () {
    test('a void success is a success even though data is null', () {
      final Result<void> result = Result.success(null);

      expect(result.isSuccess, isTrue);
      expect(result.isFailure, isFalse);
    });

    test('when() routes a void success to the success branch', () {
      final Result<void> result = Result.success(null);

      final outcome = result.when(
        success: (_) => 'SUCCESS',
        failure: (error) => 'FAILURE: $error',
      );

      expect(outcome, 'SUCCESS');
    });

    test('when() does not invent an "Unknown error" for a void success', () {
      final Result<void> result = Result.success(null);

      final outcome = result.when(
        success: (_) => 'ok',
        failure: (error) => error,
      );

      expect(outcome, isNot('Unknown error'));
    });

    test('map() maps a void success instead of short-circuiting to failure', () {
      final Result<void> result = Result.success(null);

      final mapped = result.map((_) => 'mapped');

      expect(mapped.isSuccess, isTrue);
      expect(mapped.data, 'mapped');
    });

    test('a failure still routes to the failure branch', () {
      final Result<void> result = Result.failure('Transisi tidak diizinkan.');

      final outcome = result.when(
        success: (_) => 'SUCCESS',
        failure: (error) => error,
      );

      expect(result.isFailure, isTrue);
      expect(outcome, 'Transisi tidak diizinkan.');
    });

    test('a failure preserves its message through map()', () {
      final Result<void> result = Result.failure('Gagal mengunggah bukti.');

      final mapped = result.map((_) => 'never');

      expect(mapped.isFailure, isTrue);
      expect(mapped.error, 'Gagal mengunggah bukti.');
    });
  });

  group('Result<T> with a value', () {
    test('success carries its data', () {
      final result = Result<String>.success('task-123');

      expect(result.isSuccess, isTrue);
      expect(result.data, 'task-123');
      expect(
        result.when(success: (d) => d, failure: (e) => e),
        'task-123',
      );
    });

    test('an empty-string payload is still a success', () {
      final result = Result<String>.success('');

      expect(result.isSuccess, isTrue);
      expect(result.when(success: (_) => true, failure: (_) => false), isTrue);
    });
  });
}
