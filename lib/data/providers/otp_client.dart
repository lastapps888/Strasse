import 'package:dio/dio.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/domain/domain.dart';

/// Fournisseur de transports en commun : interface indépendante du moteur.
abstract class TransitRouter {
  bool get available;
  String get unavailableReason;
  Future<List<TransitItinerary>> plan(GeoPoint from, GeoPoint to, {DateTime? departAt});
}

/// Aucune source de données configurée : on le dit clairement, sans inventer ni horaires ni correspondances.
class UnavailableTransitRouter implements TransitRouter {
  const UnavailableTransitRouter();

  @override
  bool get available => false;

  @override
  String get unavailableReason =>
      'Aucune source de données de transports en commun (GTFS) n\'est configurée. '
      'Renseignez un serveur OpenTripPlanner dans Réglages > Services pour activer cette fonction.';

  @override
  Future<List<TransitItinerary>> plan(GeoPoint from, GeoPoint to, {DateTime? departAt}) async =>
      throw Failure(FailureKind.notConfigured, unavailableReason, code: 'transit_unavailable');
}

/// Client OpenTripPlanner (API REST `/otp/routers/default/plan`), alimenté par vos flux GTFS.
class OtpTransitRouter implements TransitRouter {
  OtpTransitRouter(this.baseUrl, {Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: baseUrl,
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 20),
            ));

  final String baseUrl;
  final Dio _dio;

  @override
  bool get available => baseUrl.isNotEmpty;

  @override
  String get unavailableReason => 'Le serveur de transports en commun n\'est pas configuré.';

  @override
  Future<List<TransitItinerary>> plan(GeoPoint from, GeoPoint to, {DateTime? departAt}) async {
    final t = departAt ?? DateTime.now();
    try {
      final r = await _dio.get<Map<String, dynamic>>(
        '/otp/routers/default/plan',
        queryParameters: {
          'fromPlace': '${from.lat},${from.lon}',
          'toPlace': '${to.lat},${to.lon}',
          'mode': 'TRANSIT,WALK',
          'date': '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}',
          'time': formatClock(t),
          'numItineraries': 4,
          'showIntermediateStops': true,
          'locale': 'fr',
        },
      );
      final data = r.data ?? const {};
      if (data['error'] != null) {
        final msg = (data['error'] as Map?)?['msg']?.toString();
        throw Failure(FailureKind.client, msg ?? 'Aucun trajet en transports en commun trouvé.');
      }
      return parse(data);
    } on DioException catch (e) {
      throw Failure.fromDio(e);
    }
  }

  static DateTime? _time(Object? value) {
    if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  static TransitCall? _parseCall(Object? value) {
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
    );
  }

  /// Parse the legacy OTP trip-plan response.
  static List<TransitItinerary> parse(Map<String, dynamic> json) {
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
            final stop = _parseCall(rawStop);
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
}
