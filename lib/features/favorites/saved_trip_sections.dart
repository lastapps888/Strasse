import 'package:flutter/material.dart' hide Text;
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:strasse/app/theme/app_theme.dart';
import 'package:strasse/app/widgets/common.dart';
import 'package:strasse/app/widgets/nav_helpers.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';
import 'package:strasse/features/routing/route_preview_page.dart';
import 'package:strasse/features/trips/planner_page.dart';
import 'package:strasse/features/trips/statistics_page.dart';

/// Planned trips and navigation history displayed together in the Favorites library.
class SavedTripSections extends ConsumerStatefulWidget {
  const SavedTripSections({super.key});

  @override
  ConsumerState<SavedTripSections> createState() => _SavedTripSectionsState();
}

class _SavedTripSectionsState extends ConsumerState<SavedTripSections> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  bool get _reduce => ref.read(settingsProvider).reduceAnimations;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final planned = ref.watch(plannedTripsProvider);
    final history = ref.watch(historyProvider(_query));
    final units = ref.watch(settingsProvider.select((settings) => settings.units));
    final historyOn = ref.watch(settingsProvider.select((settings) => settings.historyEnabled));
    final statsOn = ref.watch(settingsProvider.select((settings) => settings.statsEnabled && settings.historyEnabled));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          'Trajets planifiés',
          trailing: TextButton.icon(
            onPressed: () => pushPage(context, const PlannerPage(), reduce: _reduce),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Planifier'),
          ),
        ),
        planned.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('Impossible de charger les trajets planifiés : $error'),
          ),
          data: (trips) {
            if (trips.isEmpty) {
              return const _SavedEmptyView(
                icon: Icons.route_outlined,
                text: 'Aucun trajet planifié.',
              );
            }
            return Column(
              children: [
                for (final trip in trips)
                  Dismissible(
                    key: ValueKey('planned-${trip.id}'),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: context.cs.error,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 24),
                      child: Icon(Icons.delete_rounded, color: context.cs.onError),
                    ),
                    confirmDismiss: (_) => confirm(
                      context,
                      title: 'Supprimer « ${trip.name} » ?',
                      message: 'Ce trajet planifié sera supprimé.',
                    ),
                    onDismissed: (_) => ref.read(dataActionsProvider).deletePlannedTrip(trip.id),
                    child: ListTile(
                      leading: IconBadge(icon: trip.mode.icon),
                      title: Text(trip.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${trip.waypoints.length} points · ${trip.waypoints.first.name} → ${trip.waypoints.last.name}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => pushPage(context, PlannerPage(trip: trip), reduce: _reduce),
                    ),
                  ),
              ],
            );
          },
        ),
        SectionTitle(
          'Historique des trajets',
          trailing: statsOn
              ? TextButton(
                  onPressed: () => pushPage(context, const StatisticsPage(), reduce: _reduce),
                  child: const Text('Statistiques'),
                )
              : null,
        ),
        if (!historyOn)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: InfoBanner(
              icon: Icons.history_toggle_off_rounded,
              message: 'L’historique est désactivé : les nouveaux trajets de navigation ne sont pas enregistrés. Vous pouvez le réactiver dans Réglages > Confidentialité.',
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            controller: _search,
            onChanged: (value) => setState(() => _query = value.trim()),
            decoration: InputDecoration(
              hintText: tr('Rechercher dans l’historique'),
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => setState(() {
                        _search.clear();
                        _query = '';
                      }),
                    ),
            ),
          ),
        ),
        history.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Impossible de charger l’historique : $error'),
                TextButton(
                  onPressed: () => ref.invalidate(historyProvider(_query)),
                  child: const Text('Réessayer'),
                ),
              ],
            ),
          ),
          data: (trips) {
            if (trips.isEmpty) {
              return _SavedEmptyView(
                icon: Icons.history_rounded,
                text: _query.isEmpty ? 'Aucun trajet dans l’historique.' : 'Aucun trajet ne correspond à « $_query ».',
              );
            }
            return Column(
              children: [
                for (final trip in trips)
                  Dismissible(
                    key: ValueKey('history-${trip.id}'),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: context.cs.error,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 24),
                      child: Icon(Icons.delete_rounded, color: context.cs.onError),
                    ),
                    confirmDismiss: (_) => confirm(
                      context,
                      title: 'Supprimer ce trajet ?',
                      message: 'Cette entrée sera supprimée de l’historique.',
                    ),
                    onDismissed: (_) => ref.read(dataActionsProvider).deleteTrip(trip.id),
                    child: ListTile(
                      leading: IconBadge(icon: trip.mode.icon),
                      title: Text(trip.toName, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${formatDate(trip.startedAt)} · ${formatDistance(trip.distanceM, units)} · ${formatDuration(trip.durationS)}${trip.completed ? '' : ' · interrompu'}',
                        maxLines: 2,
                      ),
                      trailing: IconButton(
                        tooltip: tr('Refaire ce trajet'),
                        icon: const Icon(Icons.replay_rounded),
                        onPressed: () => pushPage(
                          context,
                          RoutePreviewPage(
                            destination: Place(
                              id: 'history:${trip.id}',
                              name: trip.toName,
                              point: trip.to,
                              source: 'history',
                            ),
                            mode: trip.mode,
                          ),
                          reduce: _reduce,
                        ),
                      ),
                    ),
                  ),
                if (_query.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: TextButton.icon(
                      onPressed: () async {
                        final confirmed = await confirm(
                          context,
                          title: 'Effacer tout l’historique ?',
                          message: 'Les trajets de navigation enregistrés seront supprimés. Les parcours GPS de la section Enregistrement des trajets restent conservés.',
                          confirmLabel: 'Effacer',
                        );
                        if (confirmed) await ref.read(dataActionsProvider).clearHistory();
                      },
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('Effacer l’historique'),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}


class _SavedEmptyView extends StatelessWidget {
  const _SavedEmptyView({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            Icon(icon, size: 38, color: context.cs.outline),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center),
          ],
        ),
      );
}
