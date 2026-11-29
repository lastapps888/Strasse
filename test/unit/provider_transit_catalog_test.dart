import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/features/services/provider_catalog.dart';
import 'package:strasse/features/services/provider_models.dart';

void main() {
  group('Transit provider defaults', () {
    test('a self-hosted OpenTripPlanner instance is selected by default', () {
      expect(
        ProviderCatalog.recommendedFor(ServiceCategory.transit).id,
        'otp-instance',
      );
    });

    test('Transitous is not automatically recommended for the proprietary Strasse build', () {
      final transitous = ProviderCatalog.byId('transitous');
      expect(transitous, isNotNull);
      expect(transitous!.recommended, isFalse);
      expect(transitous.limits, contains('code source complet'));
      expect(transitous.limits, contains('licence open source'));
    });
  });
}
