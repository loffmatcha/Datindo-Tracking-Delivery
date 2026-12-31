/// Normalizes a free-text address before it is used as a geocoding query and
/// as the cache key.
///
/// The stored task address is never rewritten. This only removes control
/// characters and repeated whitespace from the copy sent to Geoapify.
String normalizeAddress(String input) {
  return input
      .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
