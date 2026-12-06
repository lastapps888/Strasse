import 'package:flutter/material.dart' hide Text;
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:strasse/app/theme/app_theme.dart';
import 'package:strasse/app/widgets/common.dart';
import 'package:strasse/app/widgets/nav_helpers.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';
import 'package:strasse/features/map/strasse_map.dart';
import 'package:strasse/features/trips/recorded_route_detail_page.dart';
import 'package:strasse/features/trips/route_recording_controller.dart';

enum _RouteChartMetric { distance, speed, elevation }

class RouteRecordingScreen extends ConsumerStatefulWidget {
  const RouteRecordingScreen({super.key});

  @override
  ConsumerState<RouteRecordingScreen> createState() => _RouteRecordingScreenState();
}

class _RouteRecordingScreenState extends ConsumerState<RouteRecordingScreen> {
  StrasseMapController? _map;
  GeoPoint? _lastMapPoint;
  int _lastDrawnPointCount = -1;
  _RouteChartMetric _chartMetric = _RouteChartMetric.distance;

  bool get _reduce => ref.read(settingsProvider).reduceAnimations;

  @override
  void dispose() {
    _map = null;
    super.dispose();
  }

  void _drawRecording(RouteRecordingState state) {
    final map = _map;
    if (map == null || state.points.length == _lastDrawnPointCount) return;
    _lastDrawnPointCount = state.points.length;
    final points = [for (final sample in state.points) sample.point];
    map.setExtraLines([
      if (points.length >= 2)
        MapPolyline(points: points, color: context.cs.primary, width: 6),
    ]);
    map.setPins(points.isEmpty
        ? const []
        : [
            MapPin(id: 'recording-start', point: points.first, color: context.sc.success, radius: 8),
            MapPin(id: 'recording-current', point: points.last, color: context.cs.primary, radius: 10),
          ]);
    if (points.isNotEmpty) {
      if (_lastMapPoint != points.last) {
        _lastMapPoint = points.last;
        map.flyTo(points.last, zoom: 16);
      }
    }
  }

  Future<void> _start() async {
    final activity = await showModalBottomSheet<RouteActivity>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Choisir une activité', style: context.tt.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.pedal_bike_rounded),
                title: const Text('Vélo'),
                onTap: () => Navigator.pop(context, RouteActivity.cycling),
              ),
              ListTile(
                leading: const Icon(Icons.directions_walk_rounded),
                title: const Text('Marche'),
                onTap: () => Navigator.pop(context, RouteActivity.walking),
              ),
              ListTile(
                leading: const Icon(Icons.directions_run_rounded),
                title: const Text('Course'),
                onTap: () => Navigator.pop(context, RouteActivity.running),
              ),
            ],
          ),
        ),
      ),
    );
    if (activity == null || !mounted) return;
    _lastMapPoint = null;
    _lastDrawnPointCount = -1;
    await ref.read(routeRecordingProvider.notifier).start(activity);
  }

  Future<void> _finish() async {
    try {
      final saved = await ref.read(routeRecordingProvider.notifier).finish();
      ref.invalidate(recordedRoutesProvider);
      if (mounted) {
        showMessage(context, 'Trajet enregistré : ${formatDistance(saved.distanceM, ref.read(settingsProvider).units)}.');
      }
    } catch (error) {
      if (mounted) showMessage(context, error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  Future<void> _discard() async {
    final state = ref.read(routeRecordingProvider);
    final confirmed = await confirm(
      context,
      title: 'Abandonner ce trajet ?',
      message: 'Le parcours GPS enregistré depuis le début de cette session sera supprimé sans être sauvegardé.',
      confirmLabel: 'Abandonner',
    );
    if (!confirmed || !mounted) return;
    await ref.read(routeRecordingProvider.notifier).discard();
    _lastMapPoint = null;
    _lastDrawnPointCount = -1;
    _map?.setExtraLines(const []);
    _map?.setPins(const []);
    if (mounted && state.points.isNotEmpty) showMessage(context, 'Enregistrement abandonné.');
  }

  IconData _activityIcon(RouteActivity activity) {
    switch (activity) {
      case RouteActivity.cycling:
        return Icons.pedal_bike_rounded;
      case RouteActivity.walking:
        return Icons.directions_walk_rounded;
      case RouteActivity.running:
        return Icons.directions_run_rounded;
    }
  }

  String _speed(double metresPerSecond) => '${(metresPerSecond * 3.6).toStringAsFixed(1)} km/h';

  Widget _metric(BuildContext context, String label, String value, IconData icon) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 19, color: context.cs.primary),
              const SizedBox(height: 8),
              Text(value, style: context.tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              Text(label, style: context.tt.bodySmall),
            ],
          ),
        ),
      );

  Widget _chart(BuildContext context, List<RecordedRoute> allRoutes) {
    final routes = allRoutes.take(8).toList().reversed.toList(growable: false);
    final values = <double>[
      for (final route in routes)
        switch (_chartMetric) {
          _RouteChartMetric.distance => route.distanceM / 1000,
          _RouteChartMetric.speed => route.averageSpeedMps * 3.6,
          _RouteChartMetric.elevation => route.totalElevationM,
        },
    ];
    final maxValue = values.fold<double>(0, (current, value) => value > current ? value : current);
    final unit = switch (_chartMetric) {
      _RouteChartMetric.distance => 'km',
      _RouteChartMetric.speed => 'km/h',
      _RouteChartMetric.elevation => 'm',
    };

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Évolution de vos trajets', style: context.tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            SegmentedButton<_RouteChartMetric>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _RouteChartMetric.distance, label: Text('Distance')),
                ButtonSegment(value: _RouteChartMetric.speed, label: Text('Vitesse')),
                ButtonSegment(value: _RouteChartMetric.elevation, label: Text('Dénivelé')),
              ],
              selected: {_chartMetric},
              onSelectionChanged: (value) => setState(() => _chartMetric = value.first),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 130,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < routes.length; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Tooltip(
                          message: '${values[i].toStringAsFixed(1)} ${unit} · ${routes[i].name}',
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Text(values[i].toStringAsFixed(1), style: context.tt.labelSmall, maxLines: 1),
                              const SizedBox(height: 3),
                              Container(
                                height: maxValue <= 0 ? 3 : (values[i] / maxValue * 82).clamp(3.0, 82.0).toDouble(),
                                decoration: BoxDecoration(color: context.cs.primary, borderRadius: BorderRadius.circular(5)),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                '${routes[i].startedAt.day.toString().padLeft(2, '0')}/${routes[i].startedAt.month.toString().padLeft(2, '0')}',
                                style: context.tt.labelSmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _recordingPanel(BuildContext context, RouteRecordingState state, String units) {
    final activity = state.activity ?? RouteActivity.walking;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(_activityIcon(activity), color: context.sc.success, size: 25),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Enregistrement en cours · ${activity.label}', style: context.tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                ),
                const Icon(Icons.fiber_manual_record_rounded, color: Colors.red, size: 13),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              formatDuration(state.durationS),
              textAlign: TextAlign.center,
              style: context.tt.displaySmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            Text('Durée', textAlign: TextAlign.center, style: context.tt.bodySmall),
            const SizedBox(height: 12),
            SizedBox(
              height: 250,
              child: StrasseMap(
                initialTarget: state.points.isEmpty ? null : state.points.first.point,
                initialZoom: 15,
                onReady: (controller) {
                  _map = controller;
                  _drawRecording(ref.read(routeRecordingProvider));
                },
              ),
            ),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: MediaQuery.sizeOf(context).width < 400 ? 2 : 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.4,
              children: [
                _metric(context, 'Distance', formatDistance(state.distanceM, units), Icons.straighten_rounded),
                _metric(context, 'Vitesse moyenne', _speed(state.averageSpeedMps), Icons.speed_rounded),
                _metric(context, 'Vitesse maximale', _speed(state.maxSpeedMps), Icons.speed_rounded),
                _metric(context, 'D+', '${state.ascentM.toStringAsFixed(0)} m', Icons.trending_up_rounded),
                _metric(context, 'D−', '${state.descentM.toStringAsFixed(0)} m', Icons.trending_down_rounded),
                _metric(context, 'Dénivelé total', '${state.totalElevationM.toStringAsFixed(0)} m', Icons.terrain_rounded),
                _metric(context, 'Altitude maximale', state.maxAltitudeM == null ? '—' : '${state.maxAltitudeM!.toStringAsFixed(0)} m', Icons.arrow_upward_rounded),
                _metric(context, 'Altitude minimale', state.minAltitudeM == null ? '—' : '${state.minAltitudeM!.toStringAsFixed(0)} m', Icons.arrow_downward_rounded),
                _metric(context, 'Positions GPS', '${state.points.length}', Icons.my_location_rounded),
              ],
            ),
            if (state.error != null) ...[
              const SizedBox(height: 8),
              InfoBanner(icon: Icons.warning_amber_rounded, message: state.error!),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () {
                    final notifier = ref.read(routeRecordingProvider.notifier);
                    if (state.error!.contains('services de localisation')) {
                      notifier.openLocationSettings();
                    } else {
                      notifier.openAppSettings();
                    }
                  },
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('Ouvrir les réglages'),
                ),
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              height: 52,
              child: FilledButton.icon(
                onPressed: state.points.length >= 2 ? _finish : null,
                icon: const Icon(Icons.save_rounded),
                label: const Text('Terminer et enregistrer'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                onPressed: _discard,
                icon: const Icon(Icons.close_rounded),
                label: const Text('Abandonner'),
                style: OutlinedButton.styleFrom(foregroundColor: context.cs.error),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _routeHistory(BuildContext context, AsyncValue<List<RecordedRoute>> routes) {
    return routes.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: Text('Impossible de charger les trajets enregistrés : ${error}'),
      ),
      data: (items) {
        if (items.isEmpty) {
          return const EmptyView(
            icon: Icons.route_outlined,
            title: 'Aucun trajet enregistré',
            message: 'Les parcours que vous enregistrez apparaîtront ici. Ils restent stockés sur votre appareil.',
          );
        }
        return Column(
          children: [
            for (final route in items)
              Dismissible(
                key: ValueKey(route.id),
                direction: DismissDirection.endToStart,
                background: Container(
                  color: context.cs.error,
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 24),
                  child: Icon(Icons.delete_rounded, color: context.cs.onError),
                ),
                confirmDismiss: (_) => confirm(
                  context,
                  title: 'Supprimer « ${route.name} » ?',
                  message: 'Le tracé GPS et ses statistiques seront supprimés de cet appareil.',
                  confirmLabel: 'Supprimer',
                ),
                onDismissed: (_) async {
                  await ref.read(recordedRoutesRepositoryProvider).delete(route.id);
                  ref.invalidate(recordedRoutesProvider);
                },
                child: ListTile(
                  leading: IconBadge(icon: _activityIcon(route.activity)),
                  title: Text(route.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${formatDate(route.startedAt)} · ${route.activity.label} · ${formatDistance(route.distanceM, ref.read(settingsProvider).units)} · ${formatDuration(route.durationS)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => pushPage(context, RecordedRouteDetailPage(route: route), reduce: _reduce),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final recording = ref.watch(routeRecordingProvider);
    final routes = ref.watch(recordedRoutesProvider);
    final units = ref.watch(settingsProvider.select((settings) => settings.units));
    final padding = MediaQuery.paddingOf(context);

    ref.listen<RouteRecordingState>(routeRecordingProvider, (_, next) {
      _drawRecording(next);
    });

    return Scaffold(
      appBar: AppBar(title: const Text('Enregistrement des trajets')),
      body: ListView(
        padding: EdgeInsets.only(bottom: 100 + padding.bottom),
        children: [
          routes.whenData(
            (items) => items.length >= 2 ? _chart(context, items) : const SizedBox.shrink(),
          ).valueOrNull ?? const SizedBox.shrink(),
          if (recording.recording)
            _recordingPanel(context, recording, units)
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton.icon(
                  onPressed: recording.starting ? null : _start,
                  icon: recording.starting
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.fiber_manual_record_rounded),
                  label: Text(recording.starting ? 'Préparation du GPS…' : 'Démarrer un trajet'),
                ),
              ),
            ),
            if (recording.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    InfoBanner(icon: Icons.location_off_rounded, message: recording.error!),
                    TextButton.icon(
                      onPressed: () {
                        final notifier = ref.read(routeRecordingProvider.notifier);
                        if (recording.error!.contains('services de localisation')) {
                          notifier.openLocationSettings();
                        } else {
                          notifier.openAppSettings();
                        }
                      },
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('Ouvrir les réglages'),
                    ),
                  ],
                ),
              ),
          ],
          const SectionTitle('Historique des trajets'),
          _routeHistory(context, routes),
        ],
      ),
    );
  }
}
