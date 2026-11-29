import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/features/services/provider_catalog.dart';
import 'package:strasse/features/services/provider_models.dart';

void main() {
  test('OpenTripPlanner is the only supported transit itinerary provider', () {
    final providers = ProviderCatalog.of(ServiceCategory.transit);
    expect(providers, hasLength(1));
    expect(providers.single.id, 'otp-instance');
    expect(providers.single.adapter, 'otp');
    expect(providers.single.needsSetup, isTrue);
  });
}
