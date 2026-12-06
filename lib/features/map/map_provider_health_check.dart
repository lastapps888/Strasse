import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:strasse/features/services/provider_models.dart';
import 'package:strasse/features/services/provider_resolver.dart';

/// Vérifie le style et une tuile vectorielle réelle. Les glyphes/sprites facultatifs ne
/// doivent pas invalider une source de carte, mais un serveur de tuiles en panne doit déclencher le fallback.
class MapProviderHealthCheck {
  MapProviderHealthCheck({required String userAgent, Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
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
      return await _check(provider, url).timeout(const Duration(seconds: 3), onTimeout: () => false);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _check(ServiceProvider provider, String url) async {
    if (provider.adapter == 'shortbread-tiles') return _probeTile(url);
    final response = await _dio.get<Object>(url);
    if (!_success(response.statusCode)) return false;
    final document = _decode(response.data);
    if (document is! Map) return false;

    String? tileTemplate;
    Uri? base;
    if (provider.adapter == 'styleurl') {
      final version = document['version'];
      final sources = document['sources'];
      final layers = document['layers'];
      if (!(version == 8 || version == '8') || sources is! Map || sources.isEmpty || layers is! List || layers.isEmpty) return false;
      base = Uri.tryParse(url);
      for (final raw in sources.values) {
        if (raw is! Map) continue;
        final type = raw['type'];
        if (type != 'vector' && type != 'raster' && type != 'raster-dem') continue;
        final tiles = raw['tiles'];
        if (tiles is List && tiles.isNotEmpty && tiles.first is String) {
          tileTemplate = _absolute(tiles.first as String, base);
        }
        final sourceUrl = raw['url'];
        if (tileTemplate == null && sourceUrl is String) {
          final sourceUri = _absolute(sourceUrl, base);
          if (sourceUri != null) {
            try {
              final tileJsonResponse = await _dio.get<Object>(sourceUri);
              final tileJson = _success(tileJsonResponse.statusCode) ? _decode(tileJsonResponse.data) : null;
              final sourceTiles = tileJson is Map ? tileJson['tiles'] : null;
              if (sourceTiles is List && sourceTiles.isNotEmpty && sourceTiles.first is String) {
                tileTemplate = _absolute(sourceTiles.first as String, Uri.tryParse(sourceUri));
              }
            } on DioException {
              // Une autre source du style peut encore fournir un jeu de tuiles valide.
            }
          }
        }
        if (tileTemplate != null) break;
      }
    } else if (provider.adapter == 'tilejson') {
      final tiles = document['tiles'];
      if (tiles is List && tiles.isNotEmpty && tiles.first is String) tileTemplate = tiles.first as String;
      base = Uri.tryParse(url);
    } else {
      return false;
    }

    if (tileTemplate == null) return false;
    return _probeTile(tileTemplate);
  }

  Future<bool> _probeTile(String template) async {
    final z = 5;
    final scale = math.pow(2, z).toDouble();
    const lon = 2.3522;
    const lat = 48.8566;
    final x = ((lon + 180) / 360 * scale).floor();
    final latRadians = lat * math.pi / 180;
    final y = ((1 - math.log(math.tan(latRadians) + 1 / math.cos(latRadians)) / math.pi) / 2 * scale).floor();
    final uri = template
        .replaceAll('{z}', '$z')
        .replaceAll('{x}', '$x')
        .replaceAll('{y}', '$y')
        .replaceAll('{s}', 'a')
        .replaceAll('{fontstack}', Uri.encodeComponent('Noto Sans Regular'))
        .replaceAll('{range}', '0-255');
    if (!uri.startsWith('https://')) return false;
    try {
      final response = await _dio.get<List<int>>(
        uri,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'Accept': 'application/x-protobuf,image/*,*/*'},
        ),
      );
      return _success(response.statusCode) && (response.data?.isNotEmpty ?? false);
    } on DioException {
      return false;
    }
  }

  static bool _success(int? status) => status != null && status >= 200 && status < 300;

  static String? _absolute(String value, Uri? base) {
    final clean = value.trim();
    if (clean.startsWith('https://')) return clean;
    if (base == null || clean.isEmpty || clean.startsWith('data:')) return null;
    return base.resolve(clean).toString();
  }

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
