import 'package:flutter_test/flutter_test.dart';
import 'package:strasse/data/providers/otp_client.dart';
import 'package:strasse/data/providers/transit_lines_client.dart';
import 'package:strasse/domain/domain.dart';

void main() {
  group('OpenStreetMap transit data', () {
    const bounds = GeoBounds(south: 45.0, west: 4.0, north: 45.02, east: 4.02);

    test('stop query includes bus, platform and railway stops', () {
      final query = TransitLinesClient.buildStopsQuery(bounds);
      expect(query, contains('bus_stop'));
      expect(query, contains('platform'));
      expect(query, contains('station'));
      expect(query, contains('45.00000,4.00000,45.02000,4.02000'));
    });

    test('stop parser reads nodes and way centers and skips incomplete entries', () {
      final stops = TransitLinesClient.parseStops({
        'elements': [
          {
            'type': 'node',
            'id': 12,
            'lat': 45.001,
            'lon': 4.002,
            'tags': {'name': 'Gare routière', 'highway': 'bus_stop'},
          },
          {
            'type': 'way',
            'id': 13,
            'center': {'lat': 45.01, 'lon': 4.01},
            'tags': {'name': 'Gare SNCF', 'railway': 'station'},
          },
          {
            'type': 'node',
            'id': 14,
            'lat': 45.015,
            'lon': 4.015,
            'tags': {'highway': 'bus_stop'},
          },
          {
            'type': 'node',
            'id': 15,
            'tags': {'name': 'Sans coordonnées', 'highway': 'bus_stop'},
          },
        ],
      });

      expect(stops, hasLength(2));
      expect(stops[0].id, 'osm:node/12');
      expect(stops[0].name, 'Gare routière');
      expect(stops[0].modes, ['BUS']);
      expect(stops[1].point.lat, 45.01);
      expect(stops[1].modes, ['RAIL']);
    });

    test('line parser reads mapped route relations and aerialways', () {
      final lines = TransitLinesClient.parse({
        'elements': [
          {
            'type': 'relation',
            'id': 1,
            'tags': {'route': 'tram', 'ref': 'A', 'colour': '#E2001A', 'from': 'X', 'to': 'Y'},
            'members': [
              {
                'type': 'way',
                'role': '',
                'geometry': [
                  {'lat': 48.0, 'lon': 7.0},
                  {'lat': 48.1, 'lon': 7.1},
                ],
              },
              {'type': 'node', 'role': 'stop'},
            ],
          },
          {
            'type': 'way',
            'id': 2,
            'tags': {'aerialway': 'gondola', 'name': 'Télécabine'},
            'geometry': [
              {'lat': 45.0, 'lon': 6.0},
              {'lat': 45.01, 'lon': 6.01},
            ],
          },
        ],
      });

      expect(lines, hasLength(2));
      expect(lines.first.colorHex, '#e2001a');
      expect(lines.last.mode, 'aerialway');
      expect(lines.last.name, 'Télécabine');
    });
  });

  test('OpenTripPlanner parser preserves intermediate stops and timetable metadata', () {
    final start = DateTime.utc(2026, 11, 29, 10).millisecondsSinceEpoch;
    final middleArrival = DateTime.utc(2026, 11, 29, 10, 12).millisecondsSinceEpoch;
    final middleDeparture = DateTime.utc(2026, 11, 29, 10, 13).millisecondsSinceEpoch;
    final end = DateTime.utc(2026, 11, 29, 10, 30).millisecondsSinceEpoch;
    final itineraries = OtpTransitRouter.parse({
      'plan': {
        'itineraries': [
          {
            'startTime': start,
            'endTime': end,
            'transfers': 0,
            'walkDistance': 0,
            'legs': [
              {
                'mode': 'BUS',
                'routeShortName': '12',
                'routeColor': '123456',
                'routeTextColor': 'FFFFFF',
                'realTime': true,
                'startTime': start,
                'endTime': end,
                'scheduledStartTime': start - 60000,
                'scheduledEndTime': end - 120000,
                'distance': 9200,
                'from': {
                  'name': 'Gare',
                  'lat': 45.0,
                  'lon': 4.0,
                  'stopId': 'stop-a',
                  'track': '1',
                },
                'to': {
                  'name': 'Centre',
                  'lat': 45.1,
                  'lon': 4.1,
                  'stopId': 'stop-b',
                },
                'intermediateStops': [
                  {
                    'name': 'Hôtel de ville',
                    'lat': 45.05,
                    'lon': 4.05,
                    'arrival': middleArrival,
                    'departure': middleDeparture,
                    'scheduledArrival': middleArrival - 30000,
                    'scheduledDeparture': middleDeparture - 30000,
                  },
                ],
              },
            ],
          },
        ],
      },
    });

    expect(itineraries, hasLength(1));
    final leg = itineraries.single.legs.single;
    expect(leg.routeName, '12');
    expect(leg.realTime, isTrue);
    expect(leg.routeColor, '123456');
    expect(leg.fromStopId, 'stop-a');
    expect(leg.fromTrack, '1');
    expect(leg.intermediateStops, hasLength(1));
    expect(leg.intermediateStops.single.name, 'Hôtel de ville');
    expect(leg.intermediateStops.single.arrival, DateTime.fromMillisecondsSinceEpoch(middleArrival));
    expect(leg.scheduledStart, DateTime.fromMillisecondsSinceEpoch(start - 60000));
  });
}
