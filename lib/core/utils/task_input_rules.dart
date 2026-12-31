/// Client-side rules for the task form.
///
/// These mirror the validation inside `create_task_atomic_v2`. The RPC remains
/// the security boundary; this class only keeps the form and its tests in sync
/// with the server contract.
class TaskInputRules {
  TaskInputRules._();

  /// Task plates are stored and compared without surrounding whitespace and in
  /// uppercase. Never fall back to a driver's legacy profile plate.
  static String normalizePlate(String raw) => raw.trim().toUpperCase();

  static String? validateItemName(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return 'Nama barang wajib diisi.';
    }
    return null;
  }

  static String? validatePlate(String? raw) {
    if (raw == null || normalizePlate(raw).isEmpty) {
      return 'Plat nomor wajib diisi.';
    }
    return null;
  }

  /// Dimensions are optional, but entering any of them makes all three
  /// mandatory.
  static bool hasAnyDimension(Iterable<String?> values) {
    return values.any((value) => value != null && value.trim().isNotEmpty);
  }

  static String? validateDimension(String? raw, {required bool anyDimension}) {
    if (raw == null || raw.trim().isEmpty) {
      return anyDimension ? 'Isi juga ukuran ini, atau kosongkan ketiganya.' : null;
    }

    final parsed = parseDimensionCm(raw);
    if (parsed == null || !parsed.isFinite || parsed <= 0) {
      return 'Isi angka lebih dari 0.';
    }
    return null;
  }

  /// Accepts both `12.5` and the Indonesian decimal comma `12,5`.
  static double? parseDimensionCm(String raw) {
    final normalized = raw.trim().replaceAll(',', '.');
    if (normalized.isEmpty) return null;
    return double.tryParse(normalized);
  }
}
