import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:strasse/features/services/provider_models.dart';
import 'package:strasse/features/services/provider_resolver.dart';

/// Vérifie rapidement le document de style ou TileJSON. Les glyphes et sprites facultatifs ne
/// doivent pas invalider une source de tuiles qui fonctionne.
class MapProviderHealthCheck {
  MapProviderHealthCheck({required String userAgent, Dio? dio})
      : _dio = dio ?? Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 1),
          receiveTimeout: const Duration(seconds: 2),
          sendTimeout: const Duration(seconds: 1),
          validateStatus: (_) => true,
          headers: {'Accept': 'application/json', 'User-Agent': userAgent},
        ));

  final Dio _dio;

  Future<bool> isHealthy(ServiceProvider provider, ProviderResolver _resolver) async {
    final url = ProviderResolver.normalize(_resolver.urlOf(provider));
    if (url.isEmpty || !url.startsWith('https://')) return false;
    try {
      final response = await _dio.get<Object>(url);
      if (!_success(response.statusCode)) return false;
      final document = _decode(response.data);
      if (document is! Map) return false;

      if (provider.adapter == 'styleurl') {
        final version = document['version'];
        final sources = document['sources'];
        final layers = document['layers'];
        if (!(version == 8 || version == '8') || sources is! Map || sources.isEmpty || layers is! List || layers.isEmpty) return false;
        return sources.values.any((raw) {
          if (raw is! Map) return false;
          final type = raw['type'];
          if (type != 'vector' && type != 'raster' && type != 'raster-dem') return false;
          final tiles = raw['tiles'];
          final sourceUrl = raw['url'];
          return (tiles is List && tiles.any((tile) => tile is String && tile.startsWith('https://'))) ||
              (sourceUrl is String && sourceUrl.startsWith('https://'));
        });
      }
      if (provider.adapter == 'tilejson') {
        final tiles = document['tiles'];
        return tiles is List && tiles.any((tile) => tile is String && tile.startsWith('https://'));
      }
      return false;
    } on DioException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static bool _success(int? status) => status != null && status >= 200 && status < 300;

  static Object? _decode(Object? value) {
    if (value is Map || value is List) return value;
    if (value is String) {
      try {
        return jsonDecode(value);
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  void close() => _dio.close(force: true);
}
