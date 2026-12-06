import 'package:flutter/material.dart' hide Text;
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:strasse/app/theme/app_theme.dart';
import 'package:strasse/app/widgets/common.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';
import 'package:strasse/features/map/strasse_map.dart';

class RecordedRouteDetailPage extends ConsumerStatefulWidget {
  const RecordedRouteDetailPage({super.key, required this.route});

  final RecordedRoute route;

  @override
  ConsumerState<RecordedRouteDetailPage> createState() => _RecordedRouteDetailPageState();
}

class _RecordedRouteDetailPageState extends ConsumerState<RecordedRouteDetailPage> {
  late RecordedRoute _route = widget.route;
  bool _saving = false;

  Future<void> _edit() async {
    final name = TextEditingController(text: _route.name);
    final notes = TextEditingController(text: _route.notes);
    var activity = _route.activity;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          title: const Text('Modifier le trajet'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  maxLength: 80,
                  decoration: const InputDecoration(labelText: 'Nom du trajet'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<RouteActivity>(
                  value: activity,
                  decoration: const InputDecoration(labelText: 'Type d’activité'),
                  items: [
                    for (final item in RouteActivity.values)
                      DropdownMenuItem(value: item, child: Text(item.label)),
                  ],
                  onChanged: (value) {
                    if (value != null) updateDialog(() => activity = value);
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: notes,
                  maxLines: 4,
                  maxLength: 1000,
                  decoration: const InputDecoration(
                    labelText: 'Notes',
                    hintText: 'Conditions, remarques, informations complémentaires…',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && mounted) {
      final trimmedName = name.text.trim();
      final updated = _route.copyWith(
        name: trimmedName.isEmpty ? _route.name : trimmedName,
        activity: activity,
        notes: notes.text.trim(),
      );
      setState(() => _saving = true);
      try {
        await ref.read(recordedRoutesRepositoryProvider).save(updated);
        if (!mounted) return;
        setState(() {
          _route = updated;
          _saving = false;
        });
        ref.invalidate(recordedRoutesProvider);
      } catch (error) {
        if (mounted) setState(() => _saving = false);
        if (mounted) showMessage(context, 'Enregistrement impossible : ${error}');
      }
    }
    name.dispose();
    notes.dispose();
  }

  Future<void> _delete() async {
    final confirmed = await confirm(
      context,
      title: 'Supprimer ce trajet ?',
      message: 'Le parcours et toutes ses statistiques seront supprimés de cet appareil.',
      confirmLabel: 'Supprimer',
    );
    if (!confirmed || !mounted) return;
    await ref.read(recordedRoutesRepositoryProvider).delete(_route.id);
    ref.invalidate(recordedRoutesProvider);
    if (mounted) Navigator.of(context).pop();
  }

  void _drawRoute(StrasseMapController controller) {
    final points = [for (final sample in _route.points) sample.point];
    controller.setExtraLines([
      if (points.length >= 2)
        MapPolyline(
          points: points,
          color: context.cs.primary,
          width: 6,
        ),
    ]);
    if (points.isNotEmpty) {
      controller.setPins([
        MapPin(id: 'recorded-start', point: points.first, color: context.sc.success, radius: 8),
        MapPin(id: 'recorded-end', point: points.last, color: context.cs.error, radius: 9),
      ]);
      controller.fitPoints(points, left: 36, top: 36, right: 36, bottom: 36);
    }
  }

  String _speed(double metresPerSecond) =>
      '${(metresPerSecond * 3.6).toStringAsFixed(1)} km/h';

  Widget _metric(String label, String value, IconData icon) => Card(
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

  @override
  Widget build(BuildContext context) {
    final units = ref.watch(settingsProvider.select((settings) => settings.units));
    final routePoints = [for (final point in _route.points) point.point];

    return Scaffold(
      appBar: AppBar(
        title: Text(_route.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Modifier le trajet',
            onPressed: _saving ? null : _edit,
            icon: const Icon(Icons.edit_rounded),
          ),
          IconButton(
            tooltip: 'Supprimer le trajet',
            onPressed: _delete,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          SizedBox(
            height: 300,
            child: routePoints.isEmpty
                ? const Center(child: Text('Aucun point GPS enregistré.'))
                : StrasseMap(
                    initialTarget: routePoints.first,
                    initialZoom: 14,
                    onReady: _drawRoute,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                IconBadge(
                  icon: _route.activity == RouteActivity.cycling
                      ? Icons.pedal_bike_rounded
                      : (_route.activity == RouteActivity.running
                          ? Icons.directions_run_rounded
                          : Icons.directions_walk_rounded),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_route.activity.label, style: context.tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                      Text(formatDate(_route.startedAt), style: context.tt.bodySmall),
                    ],
                  ),
                ),
                Text(formatDistance(_route.distanceM, units), style: context.tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          const SectionTitle('Statistiques détaillées'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: GridView.count(
              crossAxisCount: MediaQuery.sizeOf(context).width < 400 ? 2 : 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.35,
              children: [
                _metric('Durée', formatDuration(_route.durationS), Icons.timer_outlined),
                _metric('Vitesse moyenne', _speed(_route.averageSpeedMps), Icons.speed_rounded),
                _metric('Vitesse maximale', _speed(_route.maxSpeedMps), Icons.speed_rounded),
                _metric('D+', '${_route.ascentM.toStringAsFixed(0)} m', Icons.trending_up_rounded),
                _metric('D−', '${_route.descentM.toStringAsFixed(0)} m', Icons.trending_down_rounded),
                _metric('Dénivelé total', '${_route.totalElevationM.toStringAsFixed(0)} m', Icons.terrain_rounded),
                _metric('Altitude maximale', _route.maxAltitudeM == null ? '—' : '${_route.maxAltitudeM!.toStringAsFixed(0)} m', Icons.arrow_upward_rounded),
                _metric('Altitude minimale', _route.minAltitudeM == null ? '—' : '${_route.minAltitudeM!.toStringAsFixed(0)} m', Icons.arrow_downward_rounded),
                _metric('Distance', formatDistance(_route.distanceM, units), Icons.straighten_rounded),
              ],
            ),
          ),
          if (_route.notes.trim().isNotEmpty) ...[
            const SectionTitle('Notes'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(_route.notes),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
            child: Text(
              '${_route.points.length} positions GPS conservées avec leur horodatage, leur précision et leur altitude disponible.',
              style: context.tt.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
