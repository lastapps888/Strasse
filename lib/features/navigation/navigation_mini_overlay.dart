import 'package:flutter/material.dart' hide Text;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:strasse/app/theme/app_theme.dart';
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:strasse/app/widgets/common.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';
import 'package:strasse/features/navigation/navigation_controller.dart';
import 'package:strasse/features/navigation/navigation_page.dart';

/// Persistent in-app miniature navigation window, used when system PiP is unavailable.
class NavigationMiniOverlay extends ConsumerWidget {
  const NavigationMiniOverlay({super.key, required this.navigatorKey});

  final GlobalKey<NavigatorState> navigatorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final args = ref.watch(navigationMiniArgsProvider);
    if (args == null) return const SizedBox.shrink();

    final navigation = ref.watch(navigationControllerProvider(args));
    if (navigation.phase == NavPhase.stopped) return const SizedBox.shrink();

    final maneuver = navigation.nextManeuver;
    final update = navigation.update;
    final arrived = navigation.phase == NavPhase.arrived;
    final icon = maneuver == null ? Icons.navigation_rounded : maneuverIcon(maneuver.type);
    final instruction = arrived
        ? 'Vous êtes arrivé à ${args.destination.title}'
        : (maneuver?.instruction ?? 'Guidage en cours');

    void reopen() {
      navigatorKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => NavigationPage(
            route: args.route,
            destination: args.destination,
            via: args.via,
            prefs: args.prefs,
            originName: args.originName,
            args: args,
          ),
        ),
      );
    }

    Future<void> stop() async {
      if (!arrived) {
        final confirmed = await confirm(
          context,
          title: 'Terminer le guidage ?',
          message: 'La navigation sera arrêtée.',
          confirmLabel: 'Terminer',
          destructive: true,
        );
        if (!confirmed) return;
        await ref.read(navigationControllerProvider(args).notifier).stop();
      }
      ref.read(navigationMiniArgsProvider.notifier).state = null;
    }

    return Positioned(
      left: 12,
      right: 12,
      bottom: 12,
      child: SafeArea(
        top: false,
        child: Material(
          color: const Color(0xFF1C2125),
          elevation: 18,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: reopen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: context.cs.primary,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(icon, color: context.cs.onPrimary, size: 25),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          arrived ? 'Arrivée' : 'Guidage · ${args.destination.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          instruction,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                        if (update != null && !arrived)
                          Text(
                            '${formatDuration(update.remainingS)} · ${formatDistance(update.remainingM, ref.watch(settingsProvider.select((s) => s.units)))}',
                            style: const TextStyle(color: Colors.white70, fontSize: 11),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Revenir au guidage',
                    onPressed: reopen,
                    color: Colors.white,
                    icon: const Icon(Icons.open_in_full_rounded),
                  ),
                  IconButton(
                    tooltip: arrived ? 'Fermer' : 'Terminer le guidage',
                    onPressed: stop,
                    color: Colors.white,
                    icon: Icon(arrived ? Icons.close_rounded : Icons.stop_circle_outlined),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
