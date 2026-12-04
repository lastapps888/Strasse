import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/data/providers/place_info_service.dart';

void main() {
  group('Wikipedia preview language', () {
    test('uses the base language from a regional locale', () {
      expect(PlaceInfoService.normalizeLanguage('fr-FR'), 'fr');
      expect(PlaceInfoService.normalizeLanguage('fr_FR'), 'fr');
      expect(PlaceInfoService.normalizeLanguage('es-ES'), 'es');
      expect(PlaceInfoService.normalizeLanguage('pt-BR'), 'pt');
    });

    test('rejects invalid language values safely', () {
      expect(PlaceInfoService.normalizeLanguage(''), 'fr');
      expect(PlaceInfoService.normalizeLanguage('en-US-variant'), 'en');
      expect(PlaceInfoService.normalizeLanguage('123'), 'fr');
      expect(PlaceInfoService.normalizeLanguage('f'), 'fr');
    });
  });
}
