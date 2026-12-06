import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/features/map/map_style_builder.dart';
import 'package:strasse/features/settings/settings_model.dart';

void main() {
  group('Strasse map style across data providers', () {
    test('uses OpenMapTiles data but never copies the provider style layers', () {
      final providerStyle = <String, dynamic>{
        'version': 8,
        'sources': {'openmaptiles': {'type': 'vector', 'url': '../../tiles/planet.json'}},
        'layers': [
          {'id': 'provider-background', 'type': 'background'},
          {'id': 'provider-poi', 'type': 'symbol', 'source': 'openmaptiles', 'source-layer': 'poi'},
          {'id': 'provider-road', 'type': 'line', 'source': 'openmaptiles', 'source-layer': 'transportation'},
        ],
      };
      final style = jsonDecode(MapStyleBuilder.buildFromProviderStyle(
        sourceStyle: providerStyle,
        baseUri: Uri.parse('https://tiles.example/styles/liberty/style.json'),
        palette: MapPalette.light,
        settings: const AppSettings(),
        glyphsUrl: 'https://fonts.example/{fontstack}/{range}.pbf',
        font: 'Noto Sans Regular',
        attribution: 'Provider attribution',
      )) as Map<String, dynamic>;
      final sources = style['sources'] as Map<String, dynamic>;
      final vector = sources['strasse'] as Map<String, dynamic>;
      final ids = ((style['layers'] as List).cast<Map<String, dynamic>>()).map((layer) => layer['id']).toList();
      expect(style['name'], 'Strasse');
      expect(vector['type'], 'vector');
      expect(vector['url'], 'https://tiles.example/tiles/planet.json');
      expect(vector['attribution'], contains('Provider attribution'));
      expect(style['glyphs'], 'https://fonts.example/{fontstack}/{range}.pbf');
      expect(ids, contains('road-labels'));
      expect(ids, contains('poi-dots'));
      expect(ids, isNot(contains('provider-background')));
      expect(ids, isNot(contains('provider-poi')));
      expect(ids, isNot(contains('provider-road')));
    });

    test('detects Shortbread and builds Strasse road, POI, school and park layers', () {
      final providerStyle = <String, dynamic>{
        'version': 8,
        'sources': {'osm-shortbread': {'type': 'vector', 'url': 'https://tiles.example/shortbread/tiles.json'}},
        'layers': [
          for (final sourceLayer in const ['streets', 'street_labels', 'land', 'sites', 'buildings', 'pois', 'public_transport', 'place_labels'])
            {'id': 'provider-$sourceLayer', 'type': 'line', 'source': 'osm-shortbread', 'source-layer': sourceLayer},
        ],
      };
      final style = jsonDecode(MapStyleBuilder.buildFromProviderStyle(
        sourceStyle: providerStyle,
        baseUri: Uri.parse('https://tiles.example/styles/colorful/style.json'),
        palette: MapPalette.light,
        settings: const AppSettings(),
        glyphsUrl: '',
        font: 'Noto Sans Regular',
      )) as Map<String, dynamic>;
      final ids = ((style['layers'] as List).cast<Map<String, dynamic>>()).map((layer) => layer['id']).toSet();
      expect(ids, contains('shortbread-road-labels'));
      expect(ids, contains('shortbread-poi-badges'));
      expect(ids, contains('shortbread-site-badges'));
      expect(ids, contains('shortbread-land-badges'));
      expect(ids, contains('shortbread-buildings'));
      expect(MapStyleBuilder.sourcesFromProviderStyle(
        providerStyle,
        Uri.parse('https://tiles.example/styles/colorful/style.json'),
      ).schema, MapVectorSchema.shortbread);
    });

    test('uses a raster provider as the base and overlays Strasse vector data', () {
      final providerStyle = <String, dynamic>{
        'version': 8,
        'sources': {'imagery': {'type': 'raster', 'tiles': ['../raster/{z}/{x}/{y}.jpg'], 'tileSize': 256}},
        'layers': [{'id': 'provider-imagery', 'type': 'raster', 'source': 'imagery'}],
      };
      final style = jsonDecode(MapStyleBuilder.buildFromProviderStyle(
        sourceStyle: providerStyle,
        baseUri: Uri.parse('https://tiles.example/styles/imagery/style.json'),
        palette: MapPalette.light,
        settings: const AppSettings(),
        glyphsUrl: '',
        font: 'Noto Sans Regular',
        fallbackTilesUrl: 'https://tiles.openfreemap.org/planet',
      )) as Map<String, dynamic>;
      final sources = style['sources'] as Map<String, dynamic>;
      final raster = sources['provider-raster'] as Map<String, dynamic>;
      final vector = sources['strasse'] as Map<String, dynamic>;
      final ids = ((style['layers'] as List).cast<Map<String, dynamic>>()).map((layer) => layer['id']).toList();
      expect(raster['tiles'], ['https://tiles.example/styles/raster/{z}/{x}/{y}.jpg']);
      expect(vector['url'], 'https://tiles.openfreemap.org/planet');
      expect(ids.indexOf('provider-raster-base'), lessThan(ids.indexOf('road-minor')));
    });

    test('uses the OpenFreeMap Noto glyph endpoint and OpenMapTiles layers for its data', () {
      final style = MapStyleBuilder.buildMap(
        palette: MapPalette.light,
        settings: const AppSettings(),
        tilesUrl: 'https://tiles.openfreemap.org/planet',
        glyphsUrl: '',
        font: 'Noto Sans Regular',
      );
      final source = (style['sources'] as Map<String, dynamic>)['strasse'] as Map<String, dynamic>;
      final layers = (style['layers'] as List).cast<Map<String, dynamic>>();
      expect(source['url'], 'https://tiles.openfreemap.org/planet');
      expect(source['type'], 'vector');
      expect(style['glyphs'], 'https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf');
      expect(layers.any((layer) => layer['id'] == 'road-labels' && layer['source-layer'] == 'transportation_name'), isTrue);
      expect(layers.any((layer) => layer['id'] == 'building' && layer['source-layer'] == 'building'), isTrue);
      for (final layer in layers) {
        final sourceId = layer['source'];
        if (sourceId != null) expect((style['sources'] as Map).containsKey(sourceId), isTrue);
      }
    });

    test('builds a non-empty Strasse style from the direct VersaTiles Shortbread template', () {
      final style = MapStyleBuilder.buildMap(
        palette: MapPalette.light,
        settings: const AppSettings(showTransit: true),
        tilesUrl: 'https://tiles.versatiles.org/tiles/osm-vector/{z}/{x}/{y}',
        glyphsUrl: 'https://fonts.openmaptiles.org/{fontstack}/{range}.pbf',
        font: 'Noto Sans Regular',
        schema: MapVectorSchema.shortbread,
      );
      final source = (style['sources'] as Map<String, dynamic>)['strasse'] as Map<String, dynamic>;
      final layers = (style['layers'] as List).cast<Map<String, dynamic>>();
      final sourceLayers = layers.map((layer) => layer['source-layer']).whereType<String>().toSet();
      expect(source['tiles'], ['https://tiles.versatiles.org/tiles/osm-vector/{z}/{x}/{y}']);
      expect(source['maxzoom'], 14);
      expect(style['glyphs'], 'https://fonts.openmaptiles.org/{fontstack}/{range}.pbf');
      expect(sourceLayers, containsAll(['ocean', 'water_polygons', 'land', 'sites', 'buildings', 'streets', 'street_labels', 'pois', 'public_transport']));
      expect(layers.any((layer) => layer['id'] == 'shortbread-road-minor'), isTrue);
      expect(layers.any((layer) => layer['id'] == 'shortbread-buildings'), isTrue);
      final railLayer = layers.singleWhere((layer) => layer['id'] == 'shortbread-rail');
      expect(railLayer['filter'], ['==', ['get', 'rail'], true]);
      expect(layers.any((layer) => layer['id'] == 'shortbread-poi-badges'), isTrue);
    });

    test('detects Shortbread from TileJSON vector_layers', () {
      expect(
        MapStyleBuilder.schemaFromTileJson({
          'vector_layers': [{'id': 'streets'}, {'id': 'pois'}, {'id': 'sites'}],
        }),
        MapVectorSchema.shortbread,
      );
    });
  });
}
