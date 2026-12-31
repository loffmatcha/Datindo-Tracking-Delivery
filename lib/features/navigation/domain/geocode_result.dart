import 'geoapify_place.dart';

/// Outcome of one forward-geocoding query.
enum GeocodeStatus {
  success,
  ambiguous,
  notFound,
  invalidAddress,
  notConfigured,
  unauthorized,
  quotaExceeded,
  networkError,
  serverError,
  invalidResponse,
}

/// A geocoding outcome that never throws into the UI.
///
/// [success] carries a place that may be used directly. [ambiguous] carries
/// the best candidate but the driver must confirm it. Every other status
/// carries no usable coordinate.
class GeocodeResult {
  const GeocodeResult._({
    required this.status,
    this.place,
    this.candidates = const [],
    this.message,
  });

  factory GeocodeResult.success(GeoapifyPlace place) {
    return GeocodeResult._(
      status: GeocodeStatus.success,
      place: place,
      candidates: [place],
    );
  }

  factory GeocodeResult.ambiguous(
    GeoapifyPlace place,
    List<GeoapifyPlace> candidates,
  ) {
    return GeocodeResult._(
      status: GeocodeStatus.ambiguous,
      place: place,
      candidates: candidates.isEmpty ? [place] : candidates,
      message:
          'Alamat tidak dapat dipastikan sepenuhnya. Pilih lokasi yang benar.',
    );
  }

  factory GeocodeResult.notFound(String message) {
    return GeocodeResult._(status: GeocodeStatus.notFound, message: message);
  }

  factory GeocodeResult.invalidAddress(String message) {
    return GeocodeResult._(
      status: GeocodeStatus.invalidAddress,
      message: message,
    );
  }

  factory GeocodeResult.notConfigured() {
    return const GeocodeResult._(
      status: GeocodeStatus.notConfigured,
      message: 'Layanan alamat belum dikonfigurasi. Isi GEOAPIFY_API_KEY.',
    );
  }

  factory GeocodeResult.unauthorized() {
    return const GeocodeResult._(
      status: GeocodeStatus.unauthorized,
      message: 'Kunci Geoapify ditolak. Periksa konfigurasi aplikasi.',
    );
  }

  factory GeocodeResult.quotaExceeded() {
    return const GeocodeResult._(
      status: GeocodeStatus.quotaExceeded,
      message: 'Kuota pencarian alamat habis. Coba lagi nanti.',
    );
  }

  factory GeocodeResult.networkError() {
    return const GeocodeResult._(
      status: GeocodeStatus.networkError,
      message: 'Tidak dapat menghubungi layanan alamat. Periksa koneksi.',
    );
  }

  factory GeocodeResult.serverError() {
    return const GeocodeResult._(
      status: GeocodeStatus.serverError,
      message: 'Layanan alamat sedang bermasalah. Coba lagi.',
    );
  }

  factory GeocodeResult.invalidResponse() {
    return const GeocodeResult._(
      status: GeocodeStatus.invalidResponse,
      message: 'Jawaban layanan alamat tidak dapat dibaca.',
    );
  }

  final GeocodeStatus status;
  final GeoapifyPlace? place;
  final List<GeoapifyPlace> candidates;
  final String? message;

  bool get needsConfirmation => status == GeocodeStatus.ambiguous;

  bool get hasUsablePlace => place != null && !needsConfirmation;

  bool get isRetryable =>
      status == GeocodeStatus.networkError ||
      status == GeocodeStatus.serverError ||
      status == GeocodeStatus.notFound ||
      status == GeocodeStatus.invalidResponse;
}
