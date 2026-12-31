import 'navigation_route.dart';

enum RoutingStatus {
  success,
  notConfigured,
  unauthorized,
  quotaExceeded,
  noRoute,
  networkError,
  serverError,
  invalidResponse,
}

/// Routing outcome that keeps transport failures out of the widget tree.
class RouteResult {
  const RouteResult._({required this.status, this.route, this.message});

  factory RouteResult.success(NavigationRoute route) {
    return RouteResult._(status: RoutingStatus.success, route: route);
  }

  factory RouteResult.notConfigured() {
    return const RouteResult._(
      status: RoutingStatus.notConfigured,
      message: 'Layanan rute belum dikonfigurasi. Isi GEOAPIFY_API_KEY.',
    );
  }

  factory RouteResult.unauthorized() {
    return const RouteResult._(
      status: RoutingStatus.unauthorized,
      message: 'Kunci Geoapify ditolak. Periksa konfigurasi aplikasi.',
    );
  }

  factory RouteResult.quotaExceeded() {
    return const RouteResult._(
      status: RoutingStatus.quotaExceeded,
      message: 'Kuota perhitungan rute habis. Coba lagi nanti.',
    );
  }

  factory RouteResult.noRoute() {
    return const RouteResult._(
      status: RoutingStatus.noRoute,
      message: 'Rute tidak ditemukan untuk kendaraan ini.',
    );
  }

  factory RouteResult.networkError() {
    return const RouteResult._(
      status: RoutingStatus.networkError,
      message: 'Tidak dapat menghubungi layanan rute. Periksa koneksi.',
    );
  }

  factory RouteResult.serverError() {
    return const RouteResult._(
      status: RoutingStatus.serverError,
      message: 'Layanan rute sedang bermasalah. Coba lagi.',
    );
  }

  factory RouteResult.invalidResponse() {
    return const RouteResult._(
      status: RoutingStatus.invalidResponse,
      message: 'Jawaban layanan rute tidak dapat dibaca.',
    );
  }

  final RoutingStatus status;
  final NavigationRoute? route;
  final String? message;

  bool get isSuccess => status == RoutingStatus.success && route != null;

  bool get isRetryable =>
      status == RoutingStatus.networkError ||
      status == RoutingStatus.serverError ||
      status == RoutingStatus.noRoute ||
      status == RoutingStatus.invalidResponse;
}
