import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/data/repositories/recorded_routes_repository.dart';
import 'package:strasse/domain/domain.dart';
import 'package:uuid/uuid.dart';

class RouteRecordingState {
  const RouteRecordingState({
    this.starting = false,
    this.recording = false,
    this.activity,
    this.startedAt,
    this.durationS = 0,
    this.distanceM = 0,
    this.maxSpeedMps = 0,
    this.ascentM = 0,
    this.descentM = 0,
    this.minAltitudeM,
    this.maxAltitudeM,
    this.points = const [],
    this.error,
  });

  final bool starting;
  final bool recording;
  final RouteActivity? activity;
  final DateTime? startedAt;
  final double durationS;
  final double distanceM;
  final double maxSpeedMps;
  final double ascentM;
  final double descentM;
  final double? minAltitudeM;
  final double? maxAltitudeM;
  final List<RouteTracePoint> points;
  final String? error;

  double get averageSpeedMps => durationS <= 0 ? 0 : distanceM / durationS;
  double get totalElevationM => ascentM + descentM;

  RouteRecordingState copyWith({
    bool? starting,
    bool? recording,
    double? durationS,
    double? distanceM,
    double? maxSpeedMps,
    double? ascentM,
    double? descentM,
    double? minAltitudeM,
    double? maxAltitudeM,
    List<RouteTracePoint>? points,
    String? error,
    bool clearError = false,
  }) =>
      RouteRecordingState(
        starting: starting ?? this.starting,
        recording: recording ?? this.recording,
        activity: activity,
        startedAt: startedAt,
        durationS: durationS ?? this.durationS,
        distanceM: distanceM ?? this.distanceM,
        maxSpeedMps: maxSpeedMps ?? this.maxSpeedMps,
        ascentM: ascentM ?? this.ascentM,
        descentM: descentM ?? this.descentM,
        minAltitudeM: minAltitudeM ?? this.minAltitudeM,
        maxAltitudeM: maxAltitudeM ?? this.maxAltitudeM,
        points: points ?? this.points,
        error: clearError ? null : (error ?? this.error),
      );
}

/// GPS path recording with platform-specific background location settings.
class RouteRecordingController extends StateNotifier<RouteRecordingState> {
  RouteRecordingController(this._repository) : super(const RouteRecordingState());

  final RecordedRoutesRepository _repository;
  static const _uuid = Uuid();

  StreamSubscription<Position>? _positionSubscription;
  Timer? _clock;
  DateTime? _startedAt;
  final List<RouteTracePoint> _points = [];
  RouteTracePoint? _lastReliablePoint;
  double _distanceM = 0;
  double _maxSpeedMps = 0;
  double _ascentM = 0;
  double _descentM = 0;
  double? _minAltitudeM;
  double? _maxAltitudeM;
  bool _finishing = false;

  Future<void> start(RouteActivity activity) async {
    if (state.starting || state.recording) return;
    state = const RouteRecordingState(starting: true);

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('Activez les services de localisation pour enregistrer un trajet.');
      }

      var foreground = await Permission.locationWhenInUse.status;
      if (!foreground.isGranted) {
        foreground = await Permission.locationWhenInUse.request();
      }
      if (!foreground.isGranted) {
        throw StateError('Autorisez Strasse à accéder à votre position pour démarrer l’enregistrement.');
      }

      var background = await Permission.locationAlways.status;
      if (!background.isGranted) {
        background = await Permission.locationAlways.request();
      }
      if (!background.isGranted) {
        throw StateError('Autorisez la localisation « Toujours » dans les réglages pour conserver le suivi lorsque Strasse passe en arrière-plan.');
      }

      await _positionSubscription?.cancel();
      _clock?.cancel();
      _points.clear();
      _lastReliablePoint = null;
      _distanceM = 0;
      _maxSpeedMps = 0;
      _ascentM = 0;
      _descentM = 0;
      _minAltitudeM = null;
      _maxAltitudeM = null;
      _finishing = false;
      _startedAt = DateTime.now();

      state = RouteRecordingState(
        recording: true,
        activity: activity,
        startedAt: _startedAt,
      );

      _positionSubscription = Geolocator.getPositionStream(
        locationSettings: _locationSettings(),
      ).listen(
        _onPosition,
        onError: (Object error) {
          if (!mounted) return;
          state = state.copyWith(error: 'Le flux GPS a rencontré une erreur : $error');
        },
        cancelOnError: false,
      );

      _clock = Timer.periodic(const Duration(seconds: 1), (_) {
        final started = _startedAt;
        if (started == null || !state.recording || !mounted) return;
        state = state.copyWith(
          durationS: DateTime.now().difference(started).inMilliseconds / 1000,
        );
      });
    } catch (error) {
      _clock?.cancel();
      await _positionSubscription?.cancel();
      _positionSubscription = null;
      state = RouteRecordingState(error: error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  LocationSettings _locationSettings() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        forceLocationManager: true,
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 2,
        intervalDuration: const Duration(seconds: 1),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Strasse — Enregistrement en cours',
          notificationText: 'Votre parcours GPS est enregistré.',
          notificationChannelName: 'Enregistrement des trajets',
          enableWakeLock: true,
        ),
      );
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        activityType: ActivityType.fitness,
        distanceFilter: 2,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 2,
    );
  }

  void _onPosition(Position position) {
    if (!mounted || !state.recording || _finishing) return;
    if (!position.latitude.isFinite || !position.longitude.isFinite) return;

    final accuracy = position.accuracy.isFinite ? position.accuracy : 999.0;
    final recordedAt = position.timestamp;
    final point = GeoPoint(position.latitude, position.longitude);
    final altitude = position.altitude.isFinite ? position.altitude : null;
    final reliable = accuracy <= 50;
    var segmentDistance = 0.0;
    var segmentSpeed = reliable && position.speed.isFinite && position.speed > 0 && position.speed <= 55
        ? position.speed
        : 0.0;

    final previous = reliable ? _lastReliablePoint : null;
    if (previous != null) {
      final seconds = recordedAt.difference(previous.recordedAt).inMilliseconds / 1000;
      if (seconds > 0) {
        final measuredDistance = distanceM(previous.point, point);
        final measuredSpeed = measuredDistance / seconds;
        if ((measuredDistance >= 1.2 || seconds >= 3) && measuredSpeed <= 55) {
          segmentDistance = measuredDistance;
          if (measuredSpeed > segmentSpeed) segmentSpeed = measuredSpeed;
        }

        if (previous.altitudeM != null && altitude != null) {
          final elevationChange = altitude - previous.altitudeM!;
          if (elevationChange >= 3) {
            _ascentM += elevationChange;
          } else if (elevationChange <= -3) {
            _descentM += -elevationChange;
          }
        }
      }
    }

    final sample = RouteTracePoint(
      point: point,
      altitudeM: altitude,
      recordedAt: recordedAt,
      accuracyM: accuracy,
      speedMps: segmentSpeed,
    );
    _points.add(sample);
    if (reliable) {
      _lastReliablePoint = sample;
      if (altitude != null) {
        _minAltitudeM = _minAltitudeM == null || altitude < _minAltitudeM! ? altitude : _minAltitudeM;
        _maxAltitudeM = _maxAltitudeM == null || altitude > _maxAltitudeM! ? altitude : _maxAltitudeM;
      }
    }

    _distanceM += segmentDistance;
    if (segmentSpeed > _maxSpeedMps) _maxSpeedMps = segmentSpeed;

    final started = _startedAt;
    state = state.copyWith(
      points: List<RouteTracePoint>.unmodifiable(_points),
      distanceM: _distanceM,
      maxSpeedMps: _maxSpeedMps,
      ascentM: _ascentM,
      descentM: _descentM,
      minAltitudeM: _minAltitudeM,
      maxAltitudeM: _maxAltitudeM,
      durationS: started == null ? state.durationS : DateTime.now().difference(started).inMilliseconds / 1000,
      clearError: true,
    );
  }

  Future<void> openAppSettings() async {
    await Geolocator.openAppSettings();
  }

  Future<void> openLocationSettings() async {
    await Geolocator.openLocationSettings();
  }

  Future<RecordedRoute> finish() async {
    if (!state.recording || _startedAt == null) {
      throw StateError('Aucun trajet n’est en cours d’enregistrement.');
    }
    if (_points.length < 2) {
      throw StateError('Attendez d’avoir obtenu au moins deux positions GPS avant d’enregistrer.');
    }

    _finishing = true;
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    _clock?.cancel();
    _clock = null;

    final started = _startedAt!;
    final ended = DateTime.now();
    final duration = ended.difference(started).inMilliseconds / 1000;
    final activity = state.activity ?? RouteActivity.walking;
    final route = RecordedRoute(
      id: _uuid.v4(),
      name: '${activity.label} · ${started.toLocal().toString().substring(0, 16)}',
      activity: activity,
      startedAt: started,
      endedAt: ended,
      durationS: duration < 0 ? 0 : duration,
      distanceM: _distanceM,
      averageSpeedMps: duration <= 0 ? 0 : _distanceM / duration,
      maxSpeedMps: _maxSpeedMps,
      ascentM: _ascentM,
      descentM: _descentM,
      minAltitudeM: _minAltitudeM,
      maxAltitudeM: _maxAltitudeM,
      points: List<RouteTracePoint>.unmodifiable(_points),
    );

    try {
      final saved = await _repository.save(route);
      _reset();
      return saved;
    } catch (error) {
      _finishing = false;
      state = state.copyWith(error: 'Impossible d’enregistrer le trajet localement : $error');
      rethrow;
    }
  }

  Future<void> discard() async {
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    _clock?.cancel();
    _clock = null;
    _reset();
  }

  void _reset() {
    _startedAt = null;
    _points.clear();
    _lastReliablePoint = null;
    _distanceM = 0;
    _maxSpeedMps = 0;
    _ascentM = 0;
    _descentM = 0;
    _minAltitudeM = null;
    _maxAltitudeM = null;
    _finishing = false;
    state = const RouteRecordingState();
  }

  @override
  void dispose() {
    _clock?.cancel();
    _positionSubscription?.cancel();
    super.dispose();
  }
}
