import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:strasse/core/storage/app_database.dart';
import 'package:strasse/domain/domain.dart';
import 'package:uuid/uuid.dart';

/// SQLite persistence for GPS activities recorded on this device.
class RecordedRoutesRepository {
  RecordedRoutesRepository(this._app);

  final AppDatabase _app;
  Database get _db => _app.db;

  static const _uuid = Uuid();

  RecordedRoute _fromRow(Map<String, Object?> row) {
    final rawPoints = jsonDecode(row['points_json'] as String) as List;
    return RecordedRoute(
      id: row['id'] as String,
      name: row['name'] as String,
      activity: RouteActivityPresentation.fromName(row['activity'] as String?),
      startedAt: DateTime.parse(row['started_at'] as String).toLocal(),
      endedAt: DateTime.parse(row['ended_at'] as String).toLocal(),
      durationS: (row['duration_s'] as num).toDouble(),
      distanceM: (row['distance_m'] as num).toDouble(),
      averageSpeedMps: (row['average_speed_mps'] as num).toDouble(),
      maxSpeedMps: (row['max_speed_mps'] as num).toDouble(),
      ascentM: (row['ascent_m'] as num).toDouble(),
      descentM: (row['descent_m'] as num).toDouble(),
      minAltitudeM: (row['min_altitude_m'] as num?)?.toDouble(),
      maxAltitudeM: (row['max_altitude_m'] as num?)?.toDouble(),
      points: [
        for (final item in rawPoints)
          RouteTracePoint.fromJson(Map<String, dynamic>.from(item as Map)),
      ],
      notes: (row['notes'] as String?) ?? '',
    );
  }

  Map<String, Object?> _toRow(RecordedRoute route) => {
        'id': route.id,
        'name': route.name,
        'activity': route.activity.name,
        'started_at': route.startedAt.toUtc().toIso8601String(),
        'ended_at': route.endedAt.toUtc().toIso8601String(),
        'duration_s': route.durationS,
        'distance_m': route.distanceM,
        'average_speed_mps': route.averageSpeedMps,
        'max_speed_mps': route.maxSpeedMps,
        'ascent_m': route.ascentM,
        'descent_m': route.descentM,
        'min_altitude_m': route.minAltitudeM,
        'max_altitude_m': route.maxAltitudeM,
        'points_json': jsonEncode(route.points.map((point) => point.toJson()).toList()),
        'notes': route.notes,
      };

  Future<List<RecordedRoute>> all({int limit = 1000}) async {
    final rows = await _db.query(
      'recorded_routes',
      orderBy: 'started_at DESC',
      limit: limit,
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  Future<RecordedRoute> save(RecordedRoute route) async {
    final saved = route.id.isEmpty ? route.copyWith(id: _uuid.v4()) : route;
    await _db.insert(
      'recorded_routes',
      _toRow(saved),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return saved;
  }

  Future<void> delete(String id) =>
      _db.delete('recorded_routes', where: 'id = ?', whereArgs: [id]);

  Future<void> clear() => _db.delete('recorded_routes');
}
