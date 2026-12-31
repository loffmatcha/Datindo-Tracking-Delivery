import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:dispatch_tracking/core/config/geoapify_api.dart';
import 'package:dispatch_tracking/features/navigation/domain/address_query.dart';
import 'package:dispatch_tracking/features/navigation/domain/geoapify_place.dart';
import 'package:dispatch_tracking/features/navigation/domain/geocode_result.dart';
import 'package:dispatch_tracking/features/navigation/domain/navigation_gateways.dart';

/// Geoapify Forward Geocoding client.
///
/// Query results are cached by normalized address so a Realtime task update
/// never re-geocodes an unchanged address. Transport failures are not cached,
/// which keeps the retry button meaningful.
class GeocodingService implements GeocodingGateway {
  GeocodingService({
    required String apiKey,
    http.Client? httpClient,
    Uri? endpoint,
    Duration timeout = GeoapifyApi.geocodingTimeout,
    double reliableConfidence = GeoapifyApi.reliableConfidence,
    double minimumConfidence = GeoapifyApi.minimumConfidence,
  }) : _apiKey = apiKey.trim(),
       _httpClient = httpClient ?? http.Client(),
       _endpoint = endpoint ?? Uri.parse(GeoapifyApi.geocodingEndpoint),
       _timeout = timeout,
       _reliableConfidence = reliableConfidence,
       _minimumConfidence = minimumConfidence;

  final String _apiKey;
  final http.Client _httpClient;
  final Uri _endpoint;
  final Duration _timeout;
  final double _reliableConfidence;
  final double _minimumConfidence;

  final Map<String, GeocodeResult> _cache = {};

  int get cacheSize => _cache.length;

  void clearCache() => _cache.clear();

  @override
  Future<GeocodeResult> geocode(
    String address, {
    bool forceRefresh = false,
  }) async {
    final normalized = normalizeAddress(address);
    if (normalized.length < 3) {
      return GeocodeResult.invalidAddress(
        'Alamat terlalu pendek untuk dicari. Lengkapi alamat pada tugas.',
      );
    }

    final cacheKey = normalized.toLowerCase();
    if (!forceRefresh) {
      final cached = _cache[cacheKey];
      if (cached != null) return cached;
    }

    if (_apiKey.isEmpty) return GeocodeResult.notConfigured();

    final uri = _endpoint.replace(
      queryParameters: <String, String>{
        'text': normalized,
        'format': 'json',
        'limit': '${GeoapifyApi.candidateLimit}',
        'lang': GeoapifyApi.language,
        'apiKey': _apiKey,
      },
    );

    try {
      final response = await _httpClient.get(uri).timeout(_timeout);
      final result = _parseResponse(response);

      if (result.status == GeocodeStatus.success ||
          result.status == GeocodeStatus.ambiguous ||
          result.status == GeocodeStatus.notFound ||
          result.status == GeocodeStatus.invalidAddress) {
        _cache[cacheKey] = result;
      }
      return result;
    } on TimeoutException {
      return GeocodeResult.networkError();
    } on http.ClientException {
      return GeocodeResult.networkError();
    } catch (_) {
      // Never include the request URI in an error: it carries the API key.
      return GeocodeResult.networkError();
    }
  }

  GeocodeResult _parseResponse(http.Response response) {
    switch (response.statusCode) {
      case 200:
        break;
      case 401:
      case 403:
        return GeocodeResult.unauthorized();
      case 429:
        return GeocodeResult.quotaExceeded();
      default:
        return response.statusCode >= 500
            ? GeocodeResult.serverError()
            : GeocodeResult.networkError();
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      return GeocodeResult.invalidResponse();
    }

    if (decoded is! Map) return GeocodeResult.invalidResponse();
    final results = decoded['results'];
    if (results is! List) return GeocodeResult.invalidResponse();
    if (results.isEmpty) {
      return GeocodeResult.notFound(
        'Alamat tidak ditemukan. Periksa kembali alamat pada tugas.',
      );
    }

    final candidates = <GeoapifyPlace>[];
    for (final item in results.take(GeoapifyApi.candidateLimit)) {
      if (item is! Map) continue;
      final place = GeoapifyPlace.tryParse(Map<String, dynamic>.from(item));
      if (place != null) candidates.add(place);
    }

    if (candidates.isEmpty) return GeocodeResult.invalidResponse();

    final best = candidates.first;
    if (best.confidence >= _reliableConfidence) {
      return GeocodeResult.success(best);
    }
    if (best.confidence >= _minimumConfidence) {
      return GeocodeResult.ambiguous(best, candidates);
    }

    return GeocodeResult.notFound(
      'Alamat ditemukan tetapi tingkat keyakinannya terlalu rendah. '
      'Lengkapi alamat pada tugas.',
    );
  }
}
