/// Generic result wrapper for operations that can succeed or fail.
/// Avoids throwing exceptions for expected business errors.
///
/// IMPORTANT: success is discriminated by [error] ALONE — never by
/// `data != null`. A `Result<void>` carries `data == null` on success, so
/// testing `data != null` makes every void mutation report as a failure even
/// though the server-side change already committed. That bug is what made
/// task mutations show an error while the database had in fact updated.
class Result<T> {
  final T? data;
  final String? error;

  const Result._({this.data, this.error});

  factory Result.success(T data) => Result._(data: data);
  factory Result.failure(String error) => Result._(error: error);

  bool get isSuccess => error == null;
  bool get isFailure => error != null;

  /// Maps the success value. If this is a failure, returns a failure with the same error.
  Result<R> map<R>(R Function(T data) mapper) {
    if (isSuccess) {
      return Result.success(mapper(data as T));
    }
    return Result.failure(error ?? 'Unknown error');
  }

  /// Executes [onSuccess] or [onFailure] based on the result.
  R when<R>({
    required R Function(T data) success,
    required R Function(String error) failure,
  }) {
    if (isSuccess) {
      return success(data as T);
    }
    return failure(error ?? 'Unknown error');
  }
}
