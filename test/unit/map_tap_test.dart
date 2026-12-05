import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/features/map/strasse_map.dart';

void main() {
  group('MapLibre rendered POI hit testing', () {
    test('opens a named point from a provider POI source layer', () {
      final place = StrasseMapController.placeFromRenderedFeature({
        'id': 123,
        'sourceLayer': 'poi',
        'properties': {
          'name': 'Musée des beaux-arts',
          'class': 'tourism',
          'subclass': 'museum',
        },
        'geometry': {
          'type': 'Point',
          'coordinates': [4.8357, 45.7640],
        },
      });

      expect(place, isNotNull);
      expect(place!.id, 'map:123');
      expect(place.name, 'Musée des beaux-arts');
      expect(place.category, 'Musée');
      expect(place.point.lat, 45.7640);
      expect(place.point.lon, 4.8357);
    });

    test('accepts point features from custom layer names when their class is a POI', () {
      final place = StrasseMapController.placeFromRenderedFeature({
        'layer': {'id': 'strasse-custom-place-icons'},
        'properties': {
          'name:fr': 'Restaurant Exemple',
          'class': 'amenity',
          'subclass': 'restaurant',
        },
        'geometry': {
          'type': 'Point',
          'coordinates': [2.3522, 48.8566],
        },
      });

      expect(place, isNotNull);
      expect(place!.name, 'Restaurant Exemple');
      expect(place.category, 'Restaurant');
    });


    test('opens a named park polygon at the tapped coordinate', () {
      const tapped = GeoPoint(45.7642, 4.8359);
      final place = StrasseMapController.placeFromRenderedFeature({
        'id': 987,
        'sourceLayer': 'landuse',
        'properties': {
          'name': 'Parc de la Tête d’Or',
          'class': 'leisure',
          'subclass': 'park',
        },
        'geometry': {
          'type': 'Polygon',
          'coordinates': [],
        },
      }, tappedPoint: tapped);

      expect(place, isNotNull);
      expect(place!.name, 'Parc de la Tête d’Or');
      expect(place.category, 'Parc');
      expect(place.point, tapped);
    });

    test('opens unnamed parks and natural landcover from a single tap', () {
      const tapped = GeoPoint(45.7642, 4.8359);
      final unnamed = StrasseMapController.placeFromRenderedFeature({
        'sourceLayer': 'landuse',
        'properties': {
          'class': 'leisure',
          'subclass': 'park',
        },
        'geometry': {'type': 'Polygon', 'coordinates': []},
      }, tappedPoint: tapped);
      final woodland = StrasseMapController.placeFromRenderedFeature({
        'sourceLayer': 'landcover',
        'properties': {'class': 'wood', 'subclass': 'wood'},
        'geometry': {'type': 'Polygon', 'coordinates': []},
      }, tappedPoint: tapped);

      expect(unnamed, isNotNull);
      expect(unnamed!.name, 'Parc');
      expect(unnamed.category, 'Parc');
      expect(woodland, isNotNull);
      expect(woodland!.name, 'Forêt');
      expect(woodland.category, 'Forêt');
    });

    test('opens named buildings and any supported OSM tag', () {
      final building = StrasseMapController.placeFromRenderedFeature({
        'id': 1122,
        'sourceLayer': 'building',
        'properties': {
          'name': 'Hôtel de Ville',
          'building': 'civic',
          'class': 'building',
        },
        'geometry': {
          'type': 'Polygon',
          'coordinates': [],
        },
      }, tappedPoint: const GeoPoint(45.767, 4.834));

      final school = StrasseMapController.placeFromRenderedFeature({
        'id': 1123,
        'sourceLayer': 'poi',
        'properties': {
          'name': 'École exemple',
          'amenity': 'school',
        },
        'geometry': {
          'type': 'Point',
          'coordinates': [4.834, 45.767],
        },
      });

      expect(building, isNotNull);
      expect(building!.name, 'Hôtel de Ville');
      expect(building.category, 'Équipement public');
      expect(school, isNotNull);
      expect(school!.name, 'École exemple');
      expect(school.category, 'École');
    });

    test('opens a named road from a single tap', () {
      final place = StrasseMapController.placeFromRenderedFeature({
        'sourceLayer': 'transportation',
        'properties': {'name': 'Rue de la République', 'class': 'primary'},
        'geometry': {
          'type': 'Point',
          'coordinates': [4.83, 45.76],
        },
      });

      expect(place, isNotNull);
      expect(place!.name, 'Rue de la République');
      expect(place.category, 'Route principale');
    });

    test('opens an unnamed point of interest using its OSM category label', () {
      final place = StrasseMapController.placeFromRenderedFeature({
        'sourceLayer': 'poi',
        'properties': {
          'class': 'amenity',
          'subclass': 'school',
          'amenity': 'school',
        },
        'geometry': {
          'type': 'Point',
          'coordinates': [4.8357, 45.7640],
        },
      });

      expect(place, isNotNull);
      expect(place!.category, 'École');
      expect(place.name, isNotEmpty);
    });

    test('does not turn a generic polygon into a place sheet', () {
      final polygon = StrasseMapController.placeFromRenderedFeature({
        'sourceLayer': 'poi',
        'properties': {'name': 'Place'},
        'geometry': {
          'type': 'Polygon',
          'coordinates': [],
        },
      });

      expect(polygon, isNull);
    });

    test('opens an unnamed vector-tile POI from its class and subclass', () {
      final place = StrasseMapController.placeFromRenderedFeature({
        'sourceLayer': 'poi',
        'properties': {'class': 'tourism', 'subclass': 'museum'},
        'geometry': {
          'type': 'Point',
          'coordinates': [4.83, 45.76],
        },
      });

      expect(place, isNotNull);
      expect(place!.category, 'Musée');
      expect(place.name, isNotEmpty);
    });
  });
}
