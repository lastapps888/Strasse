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

    test('Transitous is not available in the proprietary Strasse build', () {
      expect(ProviderCatalog.byId('transitous'), isNull);
    });
  });
}
