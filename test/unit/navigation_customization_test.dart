import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/features/settings/settings_model.dart';

void main() {
  test('vehicle and voice settings persist locally', () {
    const settings = AppSettings(
      vehicleIcon: VehicleIcon.motorcycleSport,
      vehicleIconColor: 0xFFE53935,
      vehicleCustomImagePath: '/private/strasse/vehicle.png',
      guidanceVoicePack: GuidanceVoicePack.playful,
    );

    final restored = AppSettings.fromJson(settings.toJson());

    expect(restored.vehicleIcon, VehicleIcon.motorcycleSport);
    expect(restored.vehicleIconColor, 0xFFE53935);
    expect(restored.vehicleCustomImagePath, '/private/strasse/vehicle.png');
    expect(restored.guidanceVoicePack, GuidanceVoicePack.playful);
  });

  test('custom vehicle image path stays local when settings are synchronized', () {
    const settings = AppSettings(
      vehicleCustomImagePath: '/private/strasse/vehicle.png',
      guidanceVoicePack: GuidanceVoicePack.playful,
    );

    final synchronized = settings.toSyncJson();
    expect(synchronized.containsKey('vehicleCustomImagePath'), isFalse);
    expect(
      settings.mergedWithSync({
        'vehicleCustomImagePath': '/remote/should-not-be-used.png',
      }).vehicleCustomImagePath,
      '/private/strasse/vehicle.png',
    );
  });

  test('copyWith can restore the built-in vehicle icon after a PNG import', () {
    const settings = AppSettings(
      vehicleCustomImagePath: '/private/strasse/vehicle.png',
    );
    final restored = settings.copyWith(
      vehicleIcon: VehicleIcon.car,
      clearVehicleCustomImagePath: true,
    );

    expect(restored.vehicleIcon, VehicleIcon.car);
    expect(restored.vehicleCustomImagePath, isNull);
  });
}
