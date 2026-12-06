import 'package:strasse/core/core.dart';

enum RouteActivity { cycling, walking, running }

extension RouteActivityPresentation on RouteActivity {
  String get label {
    switch (this) {
      case RouteActivity.cycling:
        return 'Vélo';
      case RouteActivity.walking:
        return 'Marche';
      case RouteActivity.running:
        return 'Course';
    }
  }

  static RouteActivity fromName(String? value) {
    return RouteActivity.values.firstWhere(
      (activity) => activity.name == value,
      orElse: () => RouteActivity.walking,
    );
  }
}

/// One GPS sample from a recorded route. Altitude remains nullable when the device cannot provide it.
class RouteTracePoint {
  const RouteTracePoint({
    required this.point,
    required this.recordedAt,
    required this.accuracyM,
    required this.speedMps,
    this.altitudeM,
  });

  final GeoPoint point;
  final DateTime recordedAt;
  final double accuracyM;
  final double speedMps;
  final double? altitudeM;

  Map<String, dynamic> toJson() => {
        'lat': point.lat,
        'lon': point.lon,
        'altitudeM': altitudeM,
        'recordedAt': recordedAt.toUtc().toIso8601String(),
        'accuracyM': accuracyM,
        'speedMps': speedMps,
      };

  factory RouteTracePoint.fromJson(Map<String, dynamic> json) => RouteTracePoint(
        point: GeoPoint(
          (json['lat'] as num).toDouble(),
          (json['lon'] as num).toDouble(),
        ),
        altitudeM: (json['altitudeM'] as num?)?.toDouble(),
        recordedAt: DateTime.parse(json['recordedAt'] as String).toLocal(),
        accuracyM: (json['accuracyM'] as num?)?.toDouble() ?? 999,
        speedMps: (json['speedMps'] as num?)?.toDouble() ?? 0,
      );
}

/// Locally stored GPS activity, independent from the turn-by-turn navigation history.
class RecordedRoute {
  const RecordedRoute({
    required this.id,
    required this.name,
    required this.activity,
    required this.startedAt,
    required this.endedAt,
    required this.durationS,
    required this.distanceM,
    required this.averageSpeedMps,
    required this.maxSpeedMps,
    required this.ascentM,
    required this.descentM,
    required this.points,
    this.minAltitudeM,
    this.maxAltitudeM,
    this.notes = '',
  });

  final String id;
  final String name;
  final RouteActivity activity;
  final DateTime startedAt;
  final DateTime endedAt;
  final double durationS;
  final double distanceM;
  final double averageSpeedMps;
  final double maxSpeedMps;
  final double ascentM;
  final double descentM;
  final double? minAltitudeM;
  final double? maxAltitudeM;
  final List<RouteTracePoint> points;
  final String notes;

  double get totalElevationM => ascentM + descentM;

  RecordedRoute copyWith({
    String? id,
    String? name,
    RouteActivity? activity,
    DateTime? startedAt,
    DateTime? endedAt,
    double? durationS,
    double? distanceM,
    double? averageSpeedMps,
    double? maxSpeedMps,
    double? ascentM,
    double? descentM,
    double? minAltitudeM,
    double? maxAltitudeM,
    List<RouteTracePoint>? points,
    String? notes,
    bool clearMinAltitude = false,
    bool clearMaxAltitude = false,
  }) =>
      RecordedRoute(
        id: id ?? this.id,
        name: name ?? this.name,
        activity: activity ?? this.activity,
        startedAt: startedAt ?? this.startedAt,
        endedAt: endedAt ?? this.endedAt,
        durationS: durationS ?? this.durationS,
        distanceM: distanceM ?? this.distanceM,
        averageSpeedMps: averageSpeedMps ?? this.averageSpeedMps,
        maxSpeedMps: maxSpeedMps ?? this.maxSpeedMps,
        ascentM: ascentM ?? this.ascentM,
        descentM: descentM ?? this.descentM,
        minAltitudeM: clearMinAltitude ? null : (minAltitudeM ?? this.minAltitudeM),
        maxAltitudeM: clearMaxAltitude ? null : (maxAltitudeM ?? this.maxAltitudeM),
        points: points ?? this.points,
        notes: notes ?? this.notes,
      );
}
