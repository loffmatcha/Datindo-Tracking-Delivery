/// Classification of evidence pipeline failures.
enum EvidenceFailureKind {
  unsupportedFormat,
  unreadableImage,
  tooLarge,
  upload,
  verification,
  objectMissing,
  unauthorized,
  conflict,
  invalidPath,
  serverRejected,
  storage,
  locationUnavailable,
  unknown,
}

/// A failure raised while processing, queueing, or synchronizing evidence.
///
/// [retryable] is explicit so the queue never turns a permanent problem (an
/// unsupported file, an unauthorized session, a reassigned task) into an
/// unbounded retry loop.
class EvidenceException implements Exception {
  final String message;
  final EvidenceFailureKind kind;
  final bool retryable;
  final Object? cause;

  const EvidenceException(
    this.message, {
    required this.kind,
    this.retryable = false,
    this.cause,
  });

  @override
  String toString() => message;
}
