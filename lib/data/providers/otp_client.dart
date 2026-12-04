import 'package:dio/dio.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/domain/domain.dart';

abstract class TransitRouter {
  bool get available;
  String get unavailableReason;
  Future<List<TransitItinerary>> plan(GeoPoint from, GeoPoint to, {DateTime? departAt});
}

class UnavailableTransitRouter implements TransitRouter {
  const UnavailableTransitRouter();

  @override
  bool get available => false;

  @override
  String get unavailableReason =>
      'Aucune source de données de transports en commun (GTFS) n’est configurée. '
      'Renseignez un serveur OpenTripPlanner dans Réglages > Services pour activer cette fonction.';

  @override
  Future<List<TransitItinerary>> plan(GeoPoint from, GeoPoint to, {DateTime? departAt}) async =>
      throw Failure(FailureKind.notConfigured, unavailableReason, code: 'transit_unavailable');
}

/// Routeur public Transitous (MOTIS 2), sans clé. Sa couverture dépend des flux GTFS/GTFS-RT publiés par les réseaux.
class TransitousRouter implements TransitRouter {
  TransitousRouter({Dio? dio, String userAgent = '', this.language = 'fr'})
      : _dio = dio ?? Dio(BaseOptions(
          baseUrl: 'https://api.transitous.org/api',
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 25),
          sendTimeout: const Duration(seconds: 8),
          headers: {
            'Accept': 'application/json',
            'Accept-Language': language,
            if (userAgent.trim().isNotEmpty) 'User-Agent': userAgent.trim(),
          },
        ));

  final Dio _dio;
  final String language;

  @override
  bool get available => true;

  @override
  String get unavailableReason => 'Le service public Transitous est momentanément indisponible.';

  @override
  Future<List<TransitItinerary>> plan(GeoPoint from, GeoPoint to, {DateTime? departAt}) async {
    final time = (departAt ?? DateTime.now()).toUtc();
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/v6/plan',
        queryParameters: {
          'fromPlace': '${from.lat},${from.lon}',
          'toPlace': '${to.lat},${to.lon}',
          'time': time.toIso8601String(),
          'transitModes': 'TRANSIT',
          'directModes': 'WALK',
          'detailedLegs': true,
          'detailedTransfers': true,
        },
      );
      final payload = response.data ?? const <String, dynamic>{};
      final raw = payload['itineraries'];
      if (raw is! List) {
        final message = payload['error'] is Map
            ? ((payload['error'] as Map)['message'] ?? (payload['error'] as Map)['error'])?.toString()
            : null;
        if (message != null && message.isNotEmpty) {
          throw Failure(FailureKind.server, message, code: 'transitous_error');
        }
        throw const Failure(FailureKind.server, 'Réponse Transitous invalide.', code: 'transitous_invalid_response');
      }

      final legacy = <String, dynamic>{
        'plan': {
          'itineraries': [
            for (final item in raw)
              if (item is Map)
                {
                  'startTime': item['startTime'],
                  'endTime': item['endTime'],
                  'transfers': item['transfers'] ?? 0,
                  'walkDistance': ((item['legs'] as List?) ?? const [])
                      .whereType<Map>()
                      .where((leg) => '${leg['mode']}'.toUpperCase() == 'WALK')
                      .fold<num>(0, (total, leg) => total + ((leg['distance'] as num?) ?? 0)),
                  'legs': [
                    for (final rawLeg in (item['legs'] as List?) ?? const [])
                      if (rawLeg is Map)
                        _legacyLeg(Map<String, dynamic>.from(rawLeg)),
                  ],
                },
          ],
        },
      };
      return OtpTransitRouter._parseLegacy(legacy);
    } on DioException catch (error) {
      throw Failure.fromDio(error);
    }
  }

  static Map<String, dynamic> _legacyPlace(Object? value) {
    if (value is! Map) return const {};
    return {
      'name': value['name'] ?? '',
      'lat': value['lat'],
      'lon': value['lon'],
      'stopId': value['stopId'],
      'track': value['track'] ?? value['scheduledTrack'],
      'arrival': value['arrival'],
      'departure': value['departure'],
      'scheduledArrival': value['scheduledArrival'],
      'scheduledDeparture': value['scheduledDeparture'],
      'cancelled': value['cancelled'] == true,
    };
  }

  static Map<String, dynamic> _legacyLeg(Map<String, dynamic> leg) {
    final geometry = leg['legGeometry'];
    final points = geometry is Map ? geometry['points'] : null;
    final from = _legacyPlace(leg['from']);
    final to = _legacyPlace(leg['to']);
    final intermediate = (leg['intermediateStops'] as List?) ?? const [];
    return {
      'mode': leg['mode'] ?? 'WALK',
      'from': from,
      'to': to,
      'duration': leg['duration'],
      'distance': leg['distance'],
      'startTime': leg['startTime'],
      'endTime': leg['endTime'],
      'scheduledStartTime': leg['scheduledStartTime'],
      'scheduledEndTime': leg['scheduledEndTime'],
      'realTime': leg['realTime'] == true,
      'cancelled': leg['cancelled'] == true || from['cancelled'] == true || to['cancelled'] == true,
      'legGeometry': points is String ? {'points': points} : null,
      'routeShortName': leg['routeShortName'],
      'routeColor': leg['routeColor'],
      'routeTextColor': leg['routeTextColor'],
      'agencyName': leg['agencyName'],
      'headsign': leg['headsign'],
      'tripId': leg['tripId'],
      'intermediateStops': [for (final stop in intermediate) if (stop is Map) _legacyPlace(stop)],
    };
  }
}

/// Essaie d'abord le serveur choisi par l'utilisateur, puis Transitous si ce dernier échoue ou ne renvoie aucun trajet.
class TransitFailoverRouter implements TransitRouter {
  TransitFailoverRouter(this.primary, this.fallback);

  final TransitRouter primary;
  final TransitRouter fallback;

  @override
  bool get available => primary.available || fallback.available;

  @override
  String get unavailableReason => fallback.unavailableReason;

  @override
  Future<List<TransitItinerary>> plan(GeoPoint from, GeoPoint to, {DateTime? departAt}) async {
    Object? firstError;
    if (primary.available) {
      try {
        final results = await primary.plan(from, to, departAt: departAt);
        if (results.isNotEmpty) return results;
      } catch (error) {
        firstError = error;
      }
    }
    if (fallback.available) {
      try {
        final results = await fallback.plan(from, to, departAt: departAt);
        if (results.isNotEmpty) return results;
      } catch (error) {
        if (firstError == null) rethrow;
        throw Failure(
          FailureKind.server,
          'Le fournisseur de transports principal et Transitous sont indisponibles. ${toFailure(firstError).message}',
          code: 'transit_providers_unavailable',
        );
      }
    }
    if (firstError != null) throw firstError;
    return const [];
  }
}

class OtpTransitRouter implements TransitRouter {
  OtpTransitRouter(this.baseUrl, {Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: baseUrl,
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 35),
              sendTimeout: const Duration(seconds: 10),
              headers: const {'Accept': 'application/json', 'Accept-Language': 'fr'},
            ));

  static const String endpointPath = '/otp/gtfs/v1';

  static const String planQuery = r'''
query StrassePlan(
  $origin: PlanLabeledLocationInput!,
  $destination: PlanLabeledLocationInput!,
  $dateTime: PlanDateTimeInput!,
  $first: Int!
) {
  planConnection(
    origin: $origin,
    destination: $destination,
    dateTime: $dateTime,
    first: $first,
    modes: { transitOnly: true }
  ) {
    edges {
      node {
        start
        end
        duration
        numberOfTransfers
        walkDistance
        legs {
          mode
          distance
          start {
            scheduledTime
            estimated { time }
          }
          end {
            scheduledTime
            estimated { time }
          }
          from {
            name
            lat
            lon
            stop { gtfsId platformCode }
          }
          to {
            name
            lat
            lon
            stop { gtfsId platformCode }
          }
          route {
            shortName
            longName
            color
            textColor
            agency { name }
          }
          headsign
          legGeometry { points }
          tripOnServiceDate { trip { gtfsId } }
          stopCalls {
            stopLocation {
              __typename
              ... on Stop {
                name
                lat
                lon
                gtfsId
                platformCode
              }
            }
            schedule {
              time {
                ... on ArrivalDepartureTime {
                  arrival
                  departure
                }
                ... on TimeWindow {
                  start
                  end
                }
              }
            }
            realTime {
              canceled
              arrival { time }
              departure { time }
            }
          }
        }
      }
    }
    routingErrors {
      code
      description
      inputField
    }
  }
}
''';

  final String baseUrl;
  final Dio _dio;

  @override
  bool get available => baseUrl.trim().isNotEmpty;

  @override
  String get unavailableReason => 'Le serveur de transports en commun n’est pas configuré.';

  Future<List<TransitItinerary>> _planLegacy(GeoPoint from, GeoPoint to, DateTime time) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/otp/routers/default/plan',
      queryParameters: {
        'fromPlace': '${from.lat},${from.lon}',
        'toPlace': '${to.lat},${to.lon}',
        'mode': 'TRANSIT,WALK',
        'date': '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}',
        'time': formatClock(time),
        'numItineraries': 4,
        'showIntermediateStops': true,
        'locale': 'fr',
      },
    );
    final data = response.data ?? const <String, dynamic>{};
    if (data['error'] is Map) {
      final message = (data['error'] as Map)['msg']?.toString();
      throw Failure(FailureKind.client, message ?? 'Aucun trajet en transports en commun trouvé.');
    }
    return _parseLegacy(data);
  }

  @override
  Future<List<TransitItinerary>> plan(GeoPoint from, GeoPoint to, {DateTime? departAt}) async {
    if (!available) throw Failure(FailureKind.notConfigured, unavailableReason, code: 'transit_unavailable');
    final time = departAt ?? DateTime.now();
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        endpointPath,
        data: {
          'operationName': 'StrassePlan',
          'query': planQuery,
          'variables': {
            'origin': {
              'location': {
                'coordinate': {'latitude': from.lat, 'longitude': from.lon},
              },
              'label': 'Départ',
            },
            'destination': {
              'location': {
                'coordinate': {'latitude': to.lat, 'longitude': to.lon},
              },
              'label': 'Destination',
            },
            'dateTime': {'earliestDeparture': time.toIso8601String()},
            'first': 4,
          },
        },
        options: Options(contentType: Headers.jsonContentType),
      );

      final data = response.data ?? const <String, dynamic>{};
      final errors = data['errors'];
      if (errors is List && errors.isNotEmpty) {
        final messages = errors
            .whereType<Map>()
            .map((item) => item['message']?.toString() ?? '')
            .where((message) => message.isNotEmpty)
            .take(2)
            .join(' ');
        if (messages.contains('Cannot query field') || messages.contains('planConnection')) {
          try {
            return await _planLegacy(from, to, time);
          } on DioException catch (legacyError) {
            throw Failure.fromDio(legacyError);
          }
        }
        throw Failure(
          FailureKind.server,
          messages.isEmpty ? 'Le serveur OpenTripPlanner a refusé la requête GraphQL.' : messages,
          code: 'otp_graphql_error',
        );
      }

      final itineraries = parse(data);
      if (itineraries.isNotEmpty) return itineraries;

      final connection = (data['data'] as Map?)?['planConnection'];
      final routingErrors = connection is Map ? connection['routingErrors'] : null;
      if (routingErrors is List && routingErrors.isNotEmpty) {
        final messages = routingErrors
            .whereType<Map>()
            .map((item) => item['description']?.toString() ?? '')
            .where((message) => message.isNotEmpty)
            .take(2)
            .join(' ');
        if (messages.isNotEmpty) {
          throw Failure(FailureKind.client, messages, code: 'otp_no_route');
        }
      }
      return const [];
    } on DioException catch (error) {
      if (error.response?.statusCode == 404 || error.response?.statusCode == 405) {
        try {
          return await _planLegacy(from, to, time);
        } on DioException catch (legacyError) {
          throw Failure.fromDio(legacyError);
        }
      }
      throw Failure.fromDio(error);
    }
  }

  static DateTime? _time(Object? value) {
    if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    if (value is String) {
      final epoch = int.tryParse(value);
      return epoch == null ? DateTime.tryParse(value) : DateTime.fromMillisecondsSinceEpoch(epoch);
    }
    return null;
  }

  static ({DateTime? actual, DateTime? scheduled, bool realTime}) _legTime(Object? value) {
    if (value is! Map) return (actual: null, scheduled: null, realTime: false);
    final scheduled = _time(value['scheduledTime']);
    final estimated = value['estimated'];
    final actual = estimated is Map ? _time(estimated['time']) : null;
    return (actual: actual ?? scheduled, scheduled: scheduled, realTime: actual != null);
  }

  static TransitCall? _parseLegacyCall(Object? value) {
    if (value is! Map) return null;
    final stop = Map<String, dynamic>.from(value);
    final lat = stop['lat'], lon = stop['lon'];
    if (lat is! num || lon is! num) return null;
    return TransitCall(
      name: (stop['name'] as String?) ?? '',
      point: GeoPoint(lat.toDouble(), lon.toDouble()),
      stopId: (stop['stopId'] ?? stop['id'])?.toString(),
      arrival: _time(stop['arrival'] ?? stop['arrivalTime']),
      departure: _time(stop['departure'] ?? stop['departureTime']),
      scheduledArrival: _time(stop['scheduledArrival'] ?? stop['scheduledArrivalTime']),
      scheduledDeparture: _time(stop['scheduledDeparture'] ?? stop['scheduledDepartureTime']),
      track: (stop['track'] ?? stop['platformCode'])?.toString(),
      cancelled: stop['cancelled'] == true,
      realTime: _time(stop['arrival'] ?? stop['arrivalTime']) != null &&
              _time(stop['arrival'] ?? stop['arrivalTime']) != _time(stop['scheduledArrival'] ?? stop['scheduledArrivalTime']) ||
          _time(stop['departure'] ?? stop['departureTime']) != null &&
              _time(stop['departure'] ?? stop['departureTime']) != _time(stop['scheduledDeparture'] ?? stop['scheduledDepartureTime']),
    );
  }

  static TransitCall? _parseGraphQlCall(Object? value) {
    if (value is! Map) return null;
    final call = Map<String, dynamic>.from(value);
    final location = call['stopLocation'];
    if (location is! Map) return null;
    final stop = Map<String, dynamic>.from(location);
    final lat = stop['lat'], lon = stop['lon'];
    if (lat is! num || lon is! num) return null;

    final schedule = call['schedule'];
    final scheduleTime = schedule is Map ? schedule['time'] : null;
    DateTime? scheduledArrival, scheduledDeparture;
    if (scheduleTime is Map) {
      scheduledArrival = _time(scheduleTime['arrival'] ?? scheduleTime['start']);
      scheduledDeparture = _time(scheduleTime['departure'] ?? scheduleTime['end']);
    }

    final realTime = call['realTime'];
    final arrivalEstimate = realTime is Map ? realTime['arrival'] : null;
    final departureEstimate = realTime is Map ? realTime['departure'] : null;
    final actualArrival = arrivalEstimate is Map ? _time(arrivalEstimate['time']) : null;
    final actualDeparture = departureEstimate is Map ? _time(departureEstimate['time']) : null;

    return TransitCall(
      name: (stop['name'] as String?) ?? '',
      point: GeoPoint(lat.toDouble(), lon.toDouble()),
      stopId: stop['gtfsId']?.toString(),
      arrival: actualArrival ?? scheduledArrival,
      departure: actualDeparture ?? scheduledDeparture,
      scheduledArrival: scheduledArrival,
      scheduledDeparture: scheduledDeparture,
      track: stop['platformCode']?.toString(),
      cancelled: realTime is Map && realTime['canceled'] == true,
      realTime: actualArrival != null || actualDeparture != null,
    );
  }

  static TransitLeg? _parseGraphQlLeg(Object? raw) {
    if (raw is! Map) return null;
    try {
      final leg = Map<String, dynamic>.from(raw);
      final from = leg['from'] is Map ? Map<String, dynamic>.from(leg['from'] as Map) : null;
      final to = leg['to'] is Map ? Map<String, dynamic>.from(leg['to'] as Map) : null;
      if (from == null || to == null) return null;

      final fromLat = from['lat'], fromLon = from['lon'];
      final toLat = to['lat'], toLon = to['lon'];
      if (fromLat is! num || fromLon is! num || toLat is! num || toLon is! num) return null;

      final start = _legTime(leg['start']);
      final end = _legTime(leg['end']);
      if (start.actual == null || end.actual == null) return null;

      final route = leg['route'] is Map ? Map<String, dynamic>.from(leg['route'] as Map) : null;
      final agency = route?['agency'];
      final fromStop = from['stop'];
      final toStop = to['stop'];
      final geometry = leg['legGeometry'] is Map ? (leg['legGeometry'] as Map)['points'] : null;

      final allCalls = <TransitCall>[];
      for (final rawCall in (leg['stopCalls'] as List?) ?? const []) {
        final call = _parseGraphQlCall(rawCall);
        if (call != null) allCalls.add(call);
      }

      final middleCalls = allCalls.length > 2
          ? allCalls.sublist(1, allCalls.length - 1)
          : const <TransitCall>[];

      return TransitLeg(
        mode: (leg['mode'] as String?) ?? 'WALK',
        from: GeoPoint(fromLat.toDouble(), fromLon.toDouble()),
        to: GeoPoint(toLat.toDouble(), toLon.toDouble()),
        fromName: (from['name'] as String?) ?? '',
        toName: (to['name'] as String?) ?? '',
        start: start.actual!,
        end: end.actual!,
        distanceM: (leg['distance'] as num?)?.toDouble() ?? 0,
        shape: geometry is String ? decodePolyline(geometry, precision: 5) : const [],
        routeName: route?['shortName']?.toString() ?? route?['longName']?.toString(),
        headsign: leg['headsign'] as String?,
        agency: agency is Map ? agency['name']?.toString() : null,
        routeColor: route?['color']?.toString(),
        routeTextColor: route?['textColor']?.toString(),
        realTime: start.realTime || end.realTime || allCalls.any((call) => call.realTime),
        tripId: leg['tripOnServiceDate'] is Map &&
                (leg['tripOnServiceDate'] as Map)['trip'] is Map
            ? ((leg['tripOnServiceDate'] as Map)['trip'] as Map)['gtfsId']?.toString()
            : null,
        fromStopId: fromStop is Map ? fromStop['gtfsId']?.toString() : null,
        toStopId: toStop is Map ? toStop['gtfsId']?.toString() : null,
        fromTrack: fromStop is Map ? fromStop['platformCode']?.toString() : null,
        toTrack: toStop is Map ? toStop['platformCode']?.toString() : null,
        intermediateStops: middleCalls,
        scheduledStart: start.scheduled,
        scheduledEnd: end.scheduled,
        cancelled: allCalls.any((call) => call.cancelled),
      );
    } catch (_) {
      return null;
    }
  }

  static List<TransitItinerary> _parseGraphQl(Map<String, dynamic> json) {
    final data = json['data'];
    final connection = data is Map ? data['planConnection'] : null;
    if (connection is! Map) return const [];
    final edges = connection['edges'];
    final out = <TransitItinerary>[];

    for (final rawEdge in (edges as List?) ?? const []) {
      if (rawEdge is! Map) continue;
      final rawNode = rawEdge['node'];
      if (rawNode is! Map) continue;
      final node = Map<String, dynamic>.from(rawNode);
      final legs = <TransitLeg>[];
      for (final rawLeg in (node['legs'] as List?) ?? const []) {
        final leg = _parseGraphQlLeg(rawLeg);
        if (leg != null) legs.add(leg);
      }
      if (legs.isEmpty) continue;

      final start = _time(node['start']) ?? legs.first.start;
      final end = _time(node['end']) ?? legs.last.end;
      final duration = (node['duration'] as num?)?.toDouble();
      final walkDistance = (node['walkDistance'] as num?)?.toDouble();
      out.add(TransitItinerary(
        start: start,
        end: _time(node['end']) ?? (duration == null ? end : start.add(Duration(seconds: duration.round()))),
        legs: legs,
        transfers: (node['numberOfTransfers'] as num?)?.toInt() ?? 0,
        walkDistanceM: walkDistance ?? legs.where((leg) => leg.isWalk).fold(0.0, (total, leg) => total + leg.distanceM),
      ));
    }
    return out;
  }

  static List<TransitItinerary> _parseLegacy(Map<String, dynamic> json) {
    final rawPlan = json['plan'];
    final itineraries = rawPlan is Map ? rawPlan['itineraries'] : null;
    final out = <TransitItinerary>[];
    for (final rawItinerary in (itineraries as List?) ?? const []) {
      if (rawItinerary is! Map) continue;
      final itinerary = Map<String, dynamic>.from(rawItinerary);
      final legs = <TransitLeg>[];
      for (final rawLeg in (itinerary['legs'] as List?) ?? const []) {
        if (rawLeg is! Map) continue;
        try {
          final leg = Map<String, dynamic>.from(rawLeg);
          final from = leg['from'] is Map ? Map<String, dynamic>.from(leg['from'] as Map) : null;
          final to = leg['to'] is Map ? Map<String, dynamic>.from(leg['to'] as Map) : null;
          if (from == null || to == null) continue;
          final fromLat = from['lat'], fromLon = from['lon'];
          final toLat = to['lat'], toLon = to['lon'];
          if (fromLat is! num || fromLon is! num || toLat is! num || toLon is! num) continue;
          final start = _time(leg['startTime']);
          final end = _time(leg['endTime']);
          if (start == null || end == null) continue;
          final geometry = leg['legGeometry'] is Map ? (leg['legGeometry'] as Map)['points'] : null;
          final route = leg['route'];
          final routeName = (leg['routeShortName'] as String?) ??
              (route is String ? route : (route is Map ? route['shortName']?.toString() : null));
          final intermediateStops = <TransitCall>[];
          for (final rawStop in (leg['intermediateStops'] as List?) ?? const []) {
            final stop = _parseLegacyCall(rawStop);
            if (stop != null) intermediateStops.add(stop);
          }
          legs.add(TransitLeg(
            mode: (leg['mode'] as String?) ?? 'WALK',
            from: GeoPoint(fromLat.toDouble(), fromLon.toDouble()),
            to: GeoPoint(toLat.toDouble(), toLon.toDouble()),
            fromName: (from['name'] as String?) ?? '',
            toName: (to['name'] as String?) ?? '',
            start: start,
            end: end,
            distanceM: (leg['distance'] as num?)?.toDouble() ?? 0,
            shape: geometry is String ? decodePolyline(geometry, precision: 5) : const [],
            routeName: routeName,
            headsign: leg['headsign'] as String?,
            agency: leg['agencyName'] as String?,
            routeColor: leg['routeColor'] as String?,
            routeTextColor: leg['routeTextColor'] as String?,
            realTime: leg['realTime'] == true,
            cancelled: leg['cancelled'] == true,
            tripId: leg['tripId']?.toString(),
            fromStopId: from['stopId']?.toString(),
            toStopId: to['stopId']?.toString(),
            fromTrack: (from['track'] ?? from['platformCode'])?.toString(),
            toTrack: (to['track'] ?? to['platformCode'])?.toString(),
            intermediateStops: intermediateStops,
            scheduledStart: _time(leg['scheduledStartTime'] ?? from['scheduledDeparture']),
            scheduledEnd: _time(leg['scheduledEndTime'] ?? to['scheduledArrival']),
          ));
        } catch (_) {
          continue;
        }
      }
      if (legs.isEmpty) continue;
      final start = _time(itinerary['startTime']) ?? legs.first.start;
      final end = _time(itinerary['endTime']) ?? legs.last.end;
      out.add(TransitItinerary(
        start: start,
        end: end,
        legs: legs,
        transfers: (itinerary['transfers'] as num?)?.toInt() ?? 0,
        walkDistanceM: (itinerary['walkDistance'] as num?)?.toDouble() ??
            legs.where((leg) => leg.isWalk).fold(0.0, (total, leg) => total + leg.distanceM),
      ));
    }
    return out;
  }

  static List<TransitItinerary> parse(Map<String, dynamic> json) {
    if (json.containsKey('data')) return _parseGraphQl(json);
    return _parseLegacy(json);
  }
}
