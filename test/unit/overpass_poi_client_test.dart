import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/data/providers/overpass_poi_client.dart';

void main() {
  test('large map viewports are reduced to a nearby Overpass query area', () {
    const visible = GeoBounds(south: 40, west: -6, north: 50, east: 8);
    final area = OverpassPoiClient.queryBounds(visible);

    expect(area.latSpan, lessThanOrEqualTo(OverpassPoiClient.maxSpanDeg));
    expect(area.lonSpan, lessThanOrEqualTo(OverpassPoiClient.maxSpanDeg));
    expect(area.center.lat, closeTo(visible.center.lat, 1e-9));
    expect(area.center.lon, closeTo(visible.center.lon, 1e-9));
  });

  test('small map viewports keep their original bounds', () {
    const visible = GeoBounds(south: 45, west: 4, north: 45.04, east: 4.04);
    final area = OverpassPoiClient.queryBounds(visible);

    expect(area.south, closeTo(visible.south, 1e-9));
    expect(area.west, closeTo(visible.west, 1e-9));
    expect(area.north, closeTo(visible.north, 1e-9));
    expect(area.east, closeTo(visible.east, 1e-9));
  });
}
