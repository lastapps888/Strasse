import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/data/providers/tripadvisor_client.dart';
import 'package:strasse/domain/domain.dart';

Place place(String name, String? category) => Place(
      id: 'test',
      name: name,
      point: GeoPoint(45.9, 4.4),
      category: category,
    );

void main() {
  group('TripadvisorClient.localizedValue', () {
    test('prefers French text when several translations are returned', () {
      expect(
        TripadvisorClient.localizedValue([
          {'language': 'en', 'primary': true, 'value': 'The museum'},
          {'language': 'fr', 'primary': false, 'value': 'Le musée'},
        ]),
        'Le musée',
      );
    });

    test('falls back to the primary translation and then to a plain string', () {
      expect(
        TripadvisorClient.localizedValue([
          {'language': 'en', 'primary': true, 'value': 'The museum'},
          {'language': 'de', 'primary': false, 'value': 'Das Museum'},
        ]),
        'The museum',
      );
      expect(TripadvisorClient.localizedValue('Legacy value'), 'Legacy value');
      expect(TripadvisorClient.localizedValue(null), isNull);
    });
  });

  group('TripadvisorClient.categoryFor', () {
    test('maps restaurants and cafés to Tripadvisor restaurants', () {
      expect(TripadvisorClient.categoryFor(place('Le Bistrot', 'Restaurant')), 'RESTAURANT');
      expect(TripadvisorClient.categoryFor(place('Le Café', 'Café')), 'RESTAURANT');
      expect(TripadvisorClient.categoryFor(place('Snack', 'Restauration rapide')), 'RESTAURANT');
    });

    test('maps accommodation to hotels', () {
      expect(TripadvisorClient.categoryFor(place('Hôtel du Parc', 'Hôtel')), 'HOTEL');
      expect(TripadvisorClient.categoryFor(place('Auberge', 'Auberge')), 'HOTEL');
    });

    test('maps tourist places to attractions and ignores unrelated addresses', () {
      expect(TripadvisorClient.categoryFor(place('Musée', 'Musée')), 'ATTRACTION');
      expect(TripadvisorClient.categoryFor(place('Point de vue', 'Point de vue')), 'ATTRACTION');
      expect(TripadvisorClient.categoryFor(place('12 rue des Lilas', 'Adresse')), isNull);
      expect(TripadvisorClient.categoryFor(place('Point', null)), isNull);
    });
  });
}
