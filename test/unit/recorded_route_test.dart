import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/domain/domain.dart';

void main() {
  test('route trace points preserve coordinates and altitude in JSON', () {
    final timestamp = DateTime.utc(2026, 12, 6, 10, 30);
    final point = RouteTracePoint(
      point: const GeoPoint(45.9, 4.4),
      altitudeM: 382.5,
      recordedAt: timestamp,
      accuracyM: 4.2,
      speedMps: 2.8,
    );

    final decoded = RouteTracePoint.fromJson(point.toJson());

    expect(decoded.point.lat, 45.9);
    expect(decoded.point.lon, 4.4);
    expect(decoded.altitudeM, 382.5);
    expect(decoded.recordedAt.toUtc(), timestamp);
    expect(decoded.accuracyM, 4.2);
    expect(decoded.speedMps, 2.8);
  });

  test('recorded route exposes combined elevation gain and loss', () {
    final route = RecordedRoute(
      id: 'route-1',
      name: 'Walk',
      activity: RouteActivity.walking,
      startedAt: DateTime.utc(2026, 12, 6),
      endedAt: DateTime.utc(2026, 12, 6, 1),
      durationS: 3600,
      distanceM: 5000,
      averageSpeedMps: 1.38,
      maxSpeedMps: 2.5,
      ascentM: 120,
      descentM: 90,
      points: const [],
    );

    expect(route.totalElevationM, 210);
    expect(RouteActivityPresentation.fromName('running'), RouteActivity.running);
  });
}
