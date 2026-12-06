import 'dart:io';
import 'dart:typed_data';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:strasse/app/theme/app_theme.dart';
import 'package:strasse/app/widgets/common.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';
import 'package:strasse/features/map/strasse_map.dart';
import 'package:strasse/features/music/music_controller.dart';
import 'package:strasse/features/navigation/navigation_controller.dart';
import 'package:strasse/features/navigation/speed_limits.dart';
import 'package:strasse/features/navigation/speed_cameras.dart';
import 'package:strasse/features/settings/settings_model.dart';
import 'package:strasse/features/traffic/report_sheet.dart';

/// Écran de guidage actif : bannière de manœuvre, carte qui suit la position, ETA, vitesse, voix, signalement.
const Color _kPanelDark = Color(0xFF1C2125);

class NavigationPage extends ConsumerStatefulWidget {
  const NavigationPage({super.key, required this.route, required this.destination, this.via = const [], required this.prefs, this.originName = 'Ma position', this.args});

  final RouteOption route;
  final Place destination;
  final List<Place> via;
  final RoutePrefs prefs;
  final String originName;
  final NavArgs? args;

  @override
  ConsumerState<NavigationPage> createState() => _NavigationPageState();
}

class _NavigationPageState extends ConsumerState<NavigationPage> with WidgetsBindingObserver {
  late final NavArgs _args = widget.args ?? NavArgs(route: widget.route, destination: widget.destination, via: widget.via, prefs: widget.prefs, originName: widget.originName);
  StrasseMapController? _map;
  bool _free = false; // l'utilisateur a déplacé la carte : on ne la recentre plus automatiquement
  bool _musicExpanded = false;
  Uint8List? _customVehiclePng;
  String? _vehicleAppearanceKey;
  RouteOption? _drawnRoute;
  SpeedLimitMap _limits = SpeedLimitMap.empty;
  RouteOption? _limitsFor;
  final SpeedSmoother _smoother = SpeedSmoother();
  double _speedKmh = 0;
  DateTime _lastBeep = DateTime.fromMillisecondsSinceEpoch(0);
  bool _wasOver = false;
  SpeedCameraTracker? _cameras;
  RouteOption? _camerasFor;
  String? _cameraBeeped;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(navigationMiniArgsProvider.notifier).state = null;
      ref.read(navigationControllerProvider(_args).notifier).start();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _map?.clearFollowCamera();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_free) _recenter();
  }

  bool? _forceDark(AppSettings s) => switch (s.nightMode) {
        NightMode.on => true,
        NightMode.off => false,
        NightMode.auto => null,
      };

  void _onReady(StrasseMapController c) {
    _map = c;
    c.trackUserGestures = true;
    c.onUserMoved = () {
      if (!_free && mounted) {
        c.clearFollowCamera();
        setState(() => _free = true);
      }
    };
    _applyState(ref.read(navigationControllerProvider(_args)), force: true);
  }

  void _ensureVehicleImage(AppSettings settings) {
    final path = settings.vehicleCustomImagePath;
    final key = '${settings.vehicleIcon.name}|${settings.vehicleIconColor}|${path ?? ''}';
    if (_vehicleAppearanceKey == key) return;
    _vehicleAppearanceKey = key;
    if (path == null || path.isEmpty) {
      _customVehiclePng = null;
      _map?.setVehicle(settings.vehicleIcon);
      return;
    }
    File(path).readAsBytes().then((bytes) {
      if (!mounted || _vehicleAppearanceKey != key) return;
      setState(() => _customVehiclePng = bytes);
      _map?.setVehicle(settings.vehicleIcon, customImage: bytes);
    }).catchError((Object error) {
      if (!mounted || _vehicleAppearanceKey != key) return;
      setState(() => _customVehiclePng = null);
      showMessage(context, 'Image de véhicule introuvable. Sélectionnez à nouveau votre PNG dans les réglages.');
    });
  }

  void _applyState(NavState st, {bool force = false}) {
    final c = _map;
    if (c == null) return;
    final s = ref.read(settingsProvider);
    if (force || !identical(_drawnRoute, st.route)) {
      _drawnRoute = st.route;
      c.setRoutes([st.route], 0, Color(s.routeColor));
      c.setPins([MapPin(id: 'dest', point: widget.destination.point, color: Color(s.markerColor), radius: 10)]);
    }
    final fix = st.fix;
    if (!identical(_limitsFor, st.route)) {
      _limitsFor = st.route;
      _limits = SpeedLimitMap.empty;
      _loadLimits(st.route);
    }
    if (!identical(_camerasFor, st.route)) {
      _camerasFor = st.route;
      _cameras = null;
      _loadCameras(st.route);
    }
    if (fix != null) {
      _speedKmh = _smoother.add(fix.speedMps);
      _checkSpeedAlert(st);
      c.setVehicle(s.vehicleIcon, customImage: _customVehiclePng);
      c.setUser(fix.point, accuracy: fix.accuracyM, stale: st.gpsLost, color: Color(s.vehicleIconColor), bearing: fix.hasHeading ? fix.headingDeg : (st.update?.bearing ?? 0));
      if (!_free) {
        final speedKmh = fix.speedMps * 3.6;
        final zoom = st.route.mode == TravelMode.car ? (speedKmh > 90 ? 15.2 : (speedKmh > 50 ? 16.0 : 17.0)) : 17.5;
        // La caméra suit le véhicule image par image (même interpolation que l'icône) : pas de saccades à 1 Hz.
        c.setFollowCamera(zoom: zoom, tilt: s.simpleDrivingMode ? 0 : 45);
      } else {
        c.clearFollowCamera();
      }
    }
  }

  Future<void> _loadLimits(RouteOption route) async {
    try {
      final m = await ref.read(routingServiceProvider).speedLimits(route, widget.prefs);
      if (mounted && identical(_limitsFor, route)) setState(() => _limits = m);
    } catch (_) {
      // Limites indisponibles : la vitesse reste affichée, sans limite.
    }
  }

  Future<void> _loadCameras(RouteOption route) async {
    if (route.mode != TravelMode.car || !ref.read(settingsProvider).speedCameraAlerts) return;
    // Aucune requête si le pays de départ n'autorise aucune alerte (pas de données inutiles envoyées à Overpass).
    if (route.shape.isNotEmpty && CameraPolicies.at(route.shape.first) == CameraPolicy.none && CameraPolicies.at(route.shape.last) == CameraPolicy.none) return;
    try {
      final list = await ref.read(speedCameraClientProvider).along(route.shape);
      if (mounted && identical(_camerasFor, route)) setState(() => _cameras = SpeedCameraTracker(list));
    } catch (_) {
      // Données indisponibles : aucune alerte, la navigation n'est pas affectée.
    }
  }

  CameraWarning? _cameraWarning(NavState st) {
    final t = _cameras;
    if (t == null || st.route.mode != TravelMode.car || !ref.read(settingsProvider).speedCameraAlerts) return null;
    return t.next(st.update?.alongM ?? 0, _speedKmh);
  }

  int? _currentLimit(NavState st) => _limits.at(st.update?.currentSegment ?? 0);

  void _checkSpeedAlert(NavState st) {
    final s = ref.read(settingsProvider);
    if (!s.speedAlertEnabled || st.route.mode != TravelMode.car) {
      _wasOver = false;
      return;
    }
    final level = evaluateSpeed(speedKmh: _speedKmh, limitKmh: _currentLimit(st), marginKmh: s.speedAlertMarginKmh);
    final over = level == SpeedLevel.over;
    // Le signal sonore (facultatif) ne se répète pas : une fois au franchissement, puis au plus toutes les 30 s.
    if (over && s.speedAlertSound && (!_wasOver || DateTime.now().difference(_lastBeep).inSeconds >= 30)) {
      _lastBeep = DateTime.now();
      SystemSound.play(SystemSoundType.alert);
    }
    _wasOver = over;
  }

  Widget _speedBubble(BuildContext context, AppSettings s, NavState st) {
    final limit = _currentLimit(st);
    final level = evaluateSpeed(speedKmh: _speedKmh, limitKmh: limit, marginKmh: s.speedAlertMarginKmh);
    // Le badge devient rouge dès que la limite est dépassée, que l'alerte sonore soit activée ou non.
    final over = level == SpeedLevel.over;
    final units = s.units;
    return Semantics(
      label: tr('Vitesse ${displaySpeed(_speedKmh, units)}${limit == null ? '' : ', limite ${displaySpeed(limit.toDouble(), units)}'}${over ? ', limite dépassée' : ''}'),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeInOut,
            width: 64,
            height: 64,
            decoration: BoxDecoration(shape: BoxShape.circle, color: over ? const Color(0xFFB3261E) : _kPanelDark, border: Border.all(color: Colors.white24, width: 2)),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Le chiffre glisse d'une valeur à l'autre au lieu de sauter.
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: _speedKmh),
                  duration: const Duration(milliseconds: 400),
                  curve: Curves.easeOut,
                  builder: (_, v, __) => Text('${displaySpeed(v, units)}', style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800, height: 1)),
                ),
                Text(units == Units.metric ? 'km/h' : 'mph', style: const TextStyle(color: Colors.white70, fontSize: 10)),
              ],
            ),
          ),
          if (limit != null) ...[
            const SizedBox(width: 8),
            Container(
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white, border: Border.all(color: const Color(0xFFD32F2F), width: 5)),
              child: Text('${displaySpeed(limit.toDouble(), units)}', style: const TextStyle(color: Colors.black, fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          ],
        ],
      ),
    );
  }

  void _recenter() {
    setState(() => _free = false);
    _applyState(ref.read(navigationControllerProvider(_args)));
  }

  Future<void> _overview() async {
    _map?.clearFollowCamera();
    setState(() => _free = true);
    await _map?.fitPoints(widget.route.shape.isEmpty ? [widget.destination.point] : ref.read(navigationControllerProvider(_args)).route.shape, top: 200, bottom: 200);
  }

  Future<void> _confirmStop() async {
    final ok = await confirm(context, title: 'Arrêter le guidage ?', message: 'Le trajet en cours sera interrompu.', confirmLabel: 'Arrêter', destructive: true);
    if (!ok || !mounted) return;
    await ref.read(navigationControllerProvider(_args).notifier).stop();
    ref.read(navigationMiniArgsProvider.notifier).state = null;
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _minimizeNavigation() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final entered = await const MethodChannel('fr.strasse.strasse/pip')
            .invokeMethod<bool>('enterNavigationPiP');
        if (entered == true) return;
      } catch (_) {}
    }
    ref.read(navigationMiniArgsProvider.notifier).state = _args;
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _showNavigationMenu(NavState st) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.list_rounded),
              title: const Text('Liste des étapes'),
              onTap: () {
                Navigator.pop(sheetContext);
                _showSteps(st);
              },
            ),
            ListTile(
              leading: const Icon(Icons.alt_route_rounded),
              title: const Text('Vue d’ensemble de l’itinéraire'),
              onTap: () {
                Navigator.pop(sheetContext);
                _overview();
              },
            ),
            ListTile(
              leading: const Icon(Icons.my_location_rounded),
              title: const Text('Recentrer la carte'),
              onTap: () {
                Navigator.pop(sheetContext);
                _recenter();
              },
            ),
            ListTile(
              leading: Icon(st.muted ? Icons.volume_up_rounded : Icons.volume_off_rounded),
              title: Text(st.muted ? 'Réactiver la voix' : 'Couper la voix'),
              onTap: () {
                Navigator.pop(sheetContext);
                ref.read(navigationControllerProvider(_args).notifier).setMuted(!st.muted);
              },
            ),
            ListTile(
              leading: const Icon(Icons.campaign_rounded),
              title: const Text('Signaler un événement'),
              onTap: () async {
                Navigator.pop(sheetContext);
                final point = st.fix?.point;
                if (point == null) {
                  showMessage(context, 'Position inconnue : signalement impossible.');
                  return;
                }
                await showReportSheet(context, ref, point);
              },
            ),
            ListTile(
              leading: const Icon(Icons.picture_in_picture_alt_rounded),
              title: const Text('Réduire la navigation'),
              onTap: () {
                Navigator.pop(sheetContext);
                _minimizeNavigation();
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showSteps(NavState st) {
    final units = ref.read(settingsProvider).units;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (_, scroll) => ListView.builder(
          controller: scroll,
          itemCount: st.route.maneuvers.length,
          itemBuilder: (_, i) {
            final m = st.route.maneuvers[i];
            final current = i == (st.update?.nextManeuverIndex ?? 0);
            return ListTile(
              selected: current,
              leading: Icon(maneuverIcon(m.type)),
              title: Text(m.instruction),
              subtitle: m.distanceM > 0 ? Text(formatDistance(m.distanceM, units)) : null,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final forceDark = _forceDark(settings);
    final brightness = forceDark == null ? MediaQuery.platformBrightnessOf(context) : (forceDark ? Brightness.dark : Brightness.light);
    final st = ref.watch(navigationControllerProvider(_args));
    _ensureVehicleImage(settings);
    if (_map != null) _applyState(st);
    ref.listen<NavState>(navigationControllerProvider(_args), (_, n) => _applyState(n));

    return DynamicColorBuilder(
      builder: (lightDyn, darkDyn) => Theme(
        data: AppTheme.build(settings, brightness, dynamicScheme: (brightness == Brightness.dark ? darkDyn : lightDyn)?.harmonized()),
        child: Builder(builder: (context) => _scaffold(context, settings, st, forceDark)),
      ),
    );
  }

  Widget _scaffold(BuildContext context, AppSettings settings, NavState st, bool? forceDark) {
    final music = ref.watch(musicProvider);
    final cs = context.cs;
    final units = settings.units;
    final padding = MediaQuery.paddingOf(context);
    final u = st.update;
    final next = st.nextManeuver;
    final simple = settings.simpleDrivingMode;
    final now = DateTime.now();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmStop();
      },
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: StrasseMap(
                onReady: _onReady,
                forceDark: forceDark,
                initialTarget: st.fix?.point ?? widget.route.start,
                initialZoom: 16,
                attributionBottomPadding: 170 + padding.bottom,
              ),
            ),
            // Bannière de manœuvre.
            Positioned(
              left: 10,
              right: 10,
              top: padding.top + 8,
              child: Column(
                children: [
                  Material(
                    color: _kPanelDark,
                    elevation: 8,
                    borderRadius: BorderRadius.circular(22),
                    child: Padding(
                      padding: EdgeInsets.all(simple ? 20 : 14),
                      child: Row(
                        children: [
                          Icon(next == null ? Icons.navigation_rounded : maneuverIcon(next.type), color: Colors.white, size: simple ? 64 : 52),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  u == null ? '—' : 'Dans ${formatDistance(u.distanceToNextM, units)}',
                                  style: TextStyle(color: Colors.white, fontSize: simple ? 36 : 28, fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  next?.instruction ?? 'En attente de la position…',
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.white.withOpacity(0.92), fontSize: simple ? 20 : 17),
                                ),
                                if (!simple && st.thenManeuver != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Row(
                                      children: [
                                        Text('Ensuite ', style: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 13)),
                                        Icon(maneuverIcon(st.thenManeuver!.type), color: Colors.white.withOpacity(0.85), size: 16),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: tr('Réduire la navigation'),
                            color: Colors.white,
                            onPressed: _minimizeNavigation,
                            icon: const Icon(Icons.picture_in_picture_alt_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (st.phase == NavPhase.rerouting) const Padding(padding: EdgeInsets.only(top: 8), child: InfoBanner(icon: Icons.sync_rounded, message: 'Recalcul de l\'itinéraire…')),
                  if (st.gpsLost) const Padding(padding: EdgeInsets.only(top: 8), child: InfoBanner(icon: Icons.gps_off_rounded, tone: BannerTone.error, message: 'Signal GPS perdu : position non mise à jour.')),
                  if (!st.gpsLost && st.message != null && st.phase != NavPhase.rerouting)
                    Padding(padding: const EdgeInsets.only(top: 8), child: InfoBanner(icon: st.imprecise ? Icons.gps_not_fixed_rounded : Icons.info_outline_rounded, tone: BannerTone.warning, message: st.message!)),
                  if (_cameraWarning(st) case final w?)
                    Padding(padding: const EdgeInsets.only(top: 8), child: InfoBanner(icon: Icons.speed_rounded, tone: BannerTone.warning, message: w.message)),
                  if (st.upcomingEvent != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: InfoBanner(icon: Icons.warning_amber_rounded, tone: BannerTone.warning, message: st.upcomingEvent!, action: 'OK', onAction: () => ref.read(navigationControllerProvider(_args).notifier).clearUpcomingEvent()),
                    ),
                ],
              ),
            ),
            if (settings.showSpeed && !simple && st.route.mode == TravelMode.car)
              Positioned(left: 14, bottom: 170 + padding.bottom, child: _speedBubble(context, settings, st)),
            // Boutons latéraux.
            Positioned(
              right: 14,
              bottom: 170 + padding.bottom,
              child: Column(
                children: [
                  if (_free) _side(context, Icons.my_location_rounded, 'Recentrer', _recenter, highlighted: true),
                  if (_free) const SizedBox(height: 10),
                  _side(context, Icons.alt_route_rounded, 'Vue d\'ensemble de l\'itinéraire', _overview),
                  const SizedBox(height: 10),
                  _side(context, st.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, st.muted ? 'Réactiver la voix' : 'Couper la voix', () => ref.read(navigationControllerProvider(_args).notifier).setMuted(!st.muted)),
                  const SizedBox(height: 10),
                  _side(context, Icons.campaign_rounded, 'Signaler un événement', () async {
                    final p = st.fix?.point;
                    if (p == null) {
                      showMessage(context, 'Position inconnue : signalement impossible.');
                      return;
                    }
                    await showReportSheet(context, ref, p);
                  }),
                ],
              ),
            ),
            // Barre d'état en bas.
            Positioned(
              left: 10,
              right: 10,
              bottom: 10 + padding.bottom,
              child: Material(
                color: _kPanelDark,
                elevation: 10,
                borderRadius: BorderRadius.circular(26),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (settings.showSpeed && !simple && st.route.mode != TravelMode.car) ...[
                            Text(st.fix == null ? '—' : formatSpeed(st.fix!.speedMps, units), style: const TextStyle(color: Colors.white70, fontSize: 15, fontWeight: FontWeight.w600)),
                            const SizedBox(width: 16),
                          ],
                          Text(
                            u == null ? 'Recherche du signal GPS…' : '${formatDuration(u.remainingS)} · ${formatDistance(u.remainingM, units)}',
                            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      if (u != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('Arrivée ${formatEta(now, u.remainingS)}', style: const TextStyle(color: Colors.white60, fontSize: 13))),
                      if (_musicExpanded)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Material(
                            color: Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(16),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          music.snapshot.track?.title ?? 'Aucun titre en cours',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                                        ),
                                        if (music.snapshot.track?.artist.isNotEmpty == true)
                                          Text(
                                            music.snapshot.track!.artist,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(color: Colors.white60, fontSize: 11),
                                          ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: tr('Précédent'),
                                    color: Colors.white,
                                    onPressed: music.connected ? ref.read(musicProvider.notifier).previous : null,
                                    icon: const Icon(Icons.skip_previous_rounded),
                                  ),
                                  IconButton(
                                    tooltip: tr('Lecture / Pause'),
                                    color: Colors.white,
                                    onPressed: music.connected ? ref.read(musicProvider.notifier).togglePlay : null,
                                    icon: Icon(music.snapshot.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                                  ),
                                  IconButton(
                                    tooltip: tr('Suivant'),
                                    color: Colors.white,
                                    onPressed: music.connected ? ref.read(musicProvider.notifier).next : null,
                                    icon: const Icon(Icons.skip_next_rounded),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Material(
                            color: Colors.white.withOpacity(0.10),
                            shape: const CircleBorder(),
                            child: IconButton(
                              tooltip: tr('Menu de navigation'),
                              icon: const Icon(Icons.menu_rounded, color: Colors.white),
                              onPressed: () => _showNavigationMenu(st),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SizedBox(
                              height: 52,
                              child: FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: cs.primary, foregroundColor: cs.onPrimary),
                                onPressed: _confirmStop,
                                child: const Text('Terminer'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Material(
                            color: _musicExpanded ? cs.primary : Colors.white.withOpacity(0.10),
                            shape: const CircleBorder(),
                            child: IconButton(
                              tooltip: tr('Contrôles musique'),
                              icon: Icon(Icons.music_note_rounded, color: _musicExpanded ? cs.onPrimary : Colors.white),
                              onPressed: () => setState(() => _musicExpanded = !_musicExpanded),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (st.phase == NavPhase.arrived) _arrivedOverlay(context, st),
          ],
        ),
      ),
    );
  }

  Widget _side(BuildContext context, IconData icon, String tip, VoidCallback onTap, {bool highlighted = false}) => Tooltip(
        message: tr(tip),
        child: Material(
          color: highlighted ? context.cs.primary : _kPanelDark,
          elevation: 6,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 52, height: 52, child: Icon(icon, color: Colors.white)),
          ),
        ),
      );

  Widget _arrivedOverlay(BuildContext context, NavState st) => Positioned.fill(
        child: ColoredBox(
          color: Colors.black54,
          child: Center(
            child: Card(
              margin: const EdgeInsets.all(28),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.flag_circle_rounded, size: 64, color: context.sc.success),
                    const SizedBox(height: 12),
                    Text('Vous êtes arrivé', style: context.tt.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(widget.destination.title, textAlign: TextAlign.center),
                    const SizedBox(height: 18),
                    FilledButton(onPressed: () {
                      ref.read(navigationMiniArgsProvider.notifier).state = null;
                      Navigator.of(context).pop();
                    }, child: const Text('Terminer')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
