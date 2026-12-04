import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:strasse/features/services/provider_models.dart';
import 'package:strasse/features/services/provider_resolver.dart';

/// Vérifie le style, les tuiles vectorielles, les glyphes et les sprites avant de garder un fournisseur.
class MapProviderHealthCheck {
  MapProviderHealthCheck({required String userAgent, Dio? dio})
      : _dio = dio ?? Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 3),
          receiveTimeout: const Duration(seconds: 5),
          sendTimeout: const Duration(seconds: 3),
          validateStatus: (_) => true,
          headers: {'Accept': 'application/json', 'User-Agent': userAgent},
        ));

  final Dio _dio;

  Future<bool> isHealthy(ServiceProvider provider, ProviderResolver resolver) async {
    final url = ProviderResolver.normalize(resolver.urlOf(provider));
    if (url.isEmpty) return false;
    try {
      final response = await _dio.get<Object>(url);
      if (!_success(response.statusCode)) return false;
      final document = _decode(response.data);
      if (document is! Map) return false;

      String? tileTemplate;
      String? glyphTemplate;
      String? spriteTemplate;

      if (provider.adapter == 'styleurl') {
        final version = document['version'];
        final sources = document['sources'];
        final layers = document['layers'];
        if (!(version == 8 || version == '8') || sources is! Map || sources.isEmpty || layers is! List || layers.isEmpty) {
          return false;
        }
        glyphTemplate = document['glyphs'] is String ? document['glyphs'] as String : null;
        spriteTemplate = document['sprite'] is String ? document['sprite'] as String : null;
        final base = Uri.tryParse(url);
        for (final rawSource in sources.values) {
          if (rawSource is! Map) continue;
          final tiles = rawSource['tiles'];
          if (tiles is List && tiles.isNotEmpty && tiles.first is String) {
            tileTemplate = _absolute(tiles.first as String, base);
            if (tileTemplate != null) break;
          }
          final sourceUrl = rawSource['url'];
          if (sourceUrl is String && base != null) {
            final resolvedSourceUrl = _absolute(sourceUrl, base);
            if (resolvedSourceUrl == null) continue;
            try {
              final tileJsonResponse = await _dio.get<Object>(resolvedSourceUrl);
              if (!_success(tileJsonResponse.statusCode)) continue;
              final tileJson = _decode(tileJsonResponse.data);
              final sourceTiles = tileJson is Map ? tileJson['tiles'] : null;
              if (sourceTiles is List && sourceTiles.isNotEmpty && sourceTiles.first is String) {
                tileTemplate = _absolute(sourceTiles.first as String, Uri.tryParse(resolvedSourceUrl));
                if (tileTemplate != null) break;
              }
            } on DioException {
              // Une source secondaire peut être hors ligne : les autres sources restent candidates.
            }
          }
        }
      } else if (provider.adapter == 'tilejson') {
        final tiles = document['tiles'];
        if (tiles is List && tiles.isNotEmpty && tiles.first is String) {
          tileTemplate = tiles.first as String;
        }
        glyphTemplate = document['glyphs'] is String ? document['glyphs'] as String : null;
      } else {
        return false;
      }

      if (tileTemplate == null || !await _probeTemplate(tileTemplate!, glyphs: false)) return false;

      final configuredGlyphs = glyphTemplate ??
          ProviderResolver.normalize(resolver.urlOf(resolver.selected(ServiceCategory.glyphs)));
      if (configuredGlyphs.isNotEmpty &&
          configuredGlyphs.contains('{fontstack}') &&
          configuredGlyphs.contains('{range}') &&
          !await _probeTemplate(configuredGlyphs, glyphs: true)) {
        return false;
      }

      if (spriteTemplate != null && spriteTemplate.trim().isNotEmpty) {
        final base = Uri.tryParse(url);
        final sprite = _absolute(spriteTemplate, base);
        if (sprite == null || !await _probeSprite(sprite)) return false;
      }
      return true;
    } on DioException {
      return false;
    } catch (_) {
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

  Future<bool> _probeTemplate(String template, {required bool glyphs}) async {
    final uri = template
        .replaceAll('{z}', '5')
        .replaceAll('{x}', '16')
        .replaceAll('{y}', '10')
        .replaceAll('{fontstack}', Uri.encodeComponent('Noto Sans Regular'))
        .replaceAll('{range}', '0-255');
    if (!uri.startsWith('https://')) return false;
    try {
      final response = await _dio.get<List<int>>(
        uri,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'Accept': glyphs ? 'application/x-protobuf' : 'application/x-protobuf,image/*,*/*'},
        ),
      );
      return _success(response.statusCode) && (response.data?.isNotEmpty ?? false);
    } on DioException {
      return false;
    }
  }

  Future<bool> _probeSprite(String sprite) async {
    for (final extension in const ['.json', '.png']) {
      try {
        final response = await _dio.get<Object>(
          '$sprite$extension',
          options: Options(responseType: extension == '.json' ? ResponseType.json : ResponseType.bytes),
        );
        if (!_success(response.statusCode)) return false;
        if (extension == '.json' && _decode(response.data) is! Map) return false;
        if (extension == '.png' && (response.data is! List<int> || (response.data as List<int>).isEmpty)) return false;
      } on DioException {
        return false;
      }
    }
    return true;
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
