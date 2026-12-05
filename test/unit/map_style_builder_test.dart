import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/features/map/map_style_builder.dart';
import 'package:strasse/features/settings/settings_model.dart';

void main() {
  group('External map style theming', () {
    final sourceStyle = <String, dynamic>{
      'version': 8,
      'name': 'Provider style',
      'glyphs': '../fonts/{fontstack}/{range}.pbf',
      'sprite': '../sprites/sprite',
      'sources': {
        'vector': {
          'type': 'vector',
          'url': '../tiles/planet.json',
          'tiles': ['../tiles/{z}/{x}/{y}.pbf'],
        },
      },
      'layers': [
        {
          'id': 'background',
          'type': 'background',
          'paint': {'background-color': '#000000'},
        },
        {
          'id': 'water',
          'type': 'fill',
          'source-layer': 'water',
          'paint': {'fill-color': '#0000ff'},
        },
        {
          'id': 'park',
          'type': 'fill',
          'source-layer': 'park',
          'paint': {'fill-color': '#00ff00'},
        },
        {
          'id': 'building',
          'type': 'fill',
          'source-layer': 'building',
          'paint': {'fill-color': '#888888'},
        },
        {
          'id': 'road-motorway',
          'type': 'line',
          'source-layer': 'transportation',
          'filter': ['==', ['get', 'class'], 'motorway'],
          'paint': {'line-color': '#ff0000'},
        },
        {
          'id': 'road-label',
          'type': 'symbol',
          'source-layer': 'transportation_name',
          'layout': {'text-field': ['get', 'name']},
          'paint': {'text-color': '#000000', 'text-halo-color': '#ffffff', 'text-halo-width': 0.5},
        },
        {
          'id': 'poi-labels',
          'type': 'symbol',
          'source-layer': 'poi',
          'layout': {'text-field': ['get', 'name']},
          'paint': {'text-color': '#000000'},
        },
        {
          'id': 'cycleway',
          'type': 'line',
          'source-layer': 'transportation',
          'filter': ['==', ['get', 'subclass'], 'cycleway'],
          'paint': {'line-color': '#00ff00'},
        },
      ],
    };

    test('preserves external sources and resolves relative resources before local loading', () {
      final output = MapStyleBuilder.restyleExternal(
        sourceStyle: sourceStyle,
        baseUri: Uri.parse('https://tiles.example/assets/styles/main.json'),
        palette: MapPalette.light,
        settings: const AppSettings(),
      );
      final style = jsonDecode(output) as Map<String, dynamic>;
      final sources = style['sources'] as Map<String, dynamic>;
      final vector = sources['vector'] as Map<String, dynamic>;

      expect(style['name'], 'Strasse');
      expect(style['glyphs'], 'https://tiles.example/assets/fonts/{fontstack}/{range}.pbf');
      expect(style['sprite'], 'https://tiles.example/assets/sprites/sprite');
      expect(vector['url'], 'https://tiles.example/assets/tiles/planet.json');
      expect((vector['tiles'] as List).single, 'https://tiles.example/assets/tiles/{z}/{x}/{y}.pbf');
    });

    test('applies the Strasse palette to background, water, parks, buildings and roads', () {
      final output = MapStyleBuilder.restyleExternal(
        sourceStyle: sourceStyle,
        baseUri: Uri.parse('https://tiles.example/style.json'),
        palette: MapPalette.light,
        settings: const AppSettings(),
      );
      final style = jsonDecode(output) as Map<String, dynamic>;
      final layers = (style['layers'] as List).cast<Map<String, dynamic>>();
      final paintFor = (String id) => layers.singleWhere((layer) => layer['id'] == id)['paint'] as Map<String, dynamic>;

      expect(paintFor('background')['background-color'], '#f6f7f4');
      expect(paintFor('water')['fill-color'], '#b7d7e8');
      expect(paintFor('park')['fill-color'], '#e0ebd8');
      expect(paintFor('building')['fill-color'], '#e7e9e5');
      expect(paintFor('road-motorway')['line-color'], '#ebcb9d');
      expect(paintFor('road-label')['text-color'], '#3d4549');
      expect(paintFor('road-label')['text-halo-width'], 1.4);
    });

    test('hides disabled detail layers without hiding road labels', () {
      final output = MapStyleBuilder.restyleExternal(
        sourceStyle: sourceStyle,
        baseUri: Uri.parse('https://tiles.example/style.json'),
        palette: MapPalette.light,
        settings: const AppSettings(
          showBuildings: false,
          showPoi: false,
          showTransit: false,
          showCycleways: false,
        ),
      );
      final style = jsonDecode(output) as Map<String, dynamic>;
      final layers = (style['layers'] as List).cast<Map<String, dynamic>>();
      final layoutFor = (String id) => layers.singleWhere((layer) => layer['id'] == id)['layout'] as Map<String, dynamic>;

      expect(layoutFor('building')['visibility'], 'none');
      expect(layoutFor('poi-labels')['visibility'], 'none');
      expect(layoutFor('cycleway')['visibility'], 'none');
      expect(layoutFor('road-label')['visibility'], isNot('none'));
    });
  });
}
