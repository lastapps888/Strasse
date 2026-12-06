import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/core/config/app_config.dart';
import 'package:strasse/features/services/provider_models.dart';
import 'package:strasse/features/services/provider_resolver.dart';
import 'package:strasse/features/settings/settings_model.dart';

void main() {
  group('Map provider fallback candidates', () {
    ProviderResolver makeResolver({bool autoFallback = true, Map<String, String> selections = const {}}) => ProviderResolver(
          AppSettings(autoFallback: autoFallback, providerSelections: selections),
          const AppConfig(
            env: 'test',
            apiUrl: '',
            tilesUrl: '',
            tilesAttribution: '',
            glyphsUrl: '',
            mapFont: 'Noto Sans Regular',
            valhallaUrl: '',
            geocoderUrl: '',
            otpUrl: '',
          ),
        );

    test('returns an independent backup after the default OpenFreeMap source', () {
      expect(makeResolver().mapCandidates().map((p) => p.id), ['openfreemap', 'versatiles-demo']);
    });

    test('keeps the selected data provider first and retains a different data fallback', () {
      expect(
        makeResolver(selections: const {'tiles': 'versatiles-demo'}).mapCandidates().map((p) => p.id),
        ['versatiles-demo', 'openfreemap'],
      );
    });

    test('does not fail over when the user disabled automatic switching', () {
      expect(
        makeResolver(autoFallback: false, selections: const {'tiles': 'versatiles-demo'}).mapCandidates().map((p) => p.id),
        ['versatiles-demo'],
      );
    });

    test('uses the Shortbread vector tile endpoint directly for VersaTiles', () {
      final r = makeResolver();
      final fallback = r.mapCandidates().last;
      final source = r.mapSource(provider: fallback);
      expect(fallback.adapter, 'shortbread-tiles');
      expect(source.styleUrl, isNull);
      expect(source.tilesUrl, 'https://tiles.versatiles.org/tiles/osm-vector/{z}/{x}/{y}');
      expect(source.schema, 'shortbread');
      expect(source.glyphsUrl, 'https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf');
      expect(source.available, isTrue);
    });
  });
}
