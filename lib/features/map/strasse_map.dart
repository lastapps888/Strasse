import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:strasse/app/widgets/vehicle_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import 'package:strasse/core/core.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';
import 'package:strasse/features/map/map_style_builder.dart';
import 'package:strasse/features/map/map_provider_health_check.dart';
import 'package:strasse/features/map/poi_badges.dart';
import 'package:strasse/features/services/provider_models.dart';
import 'package:strasse/features/services/provider_resolver.dart';
import 'package:strasse/features/settings/settings_model.dart';

/// Épingle affichée sur la carte (destination, étape, résultat de recherche…).
class MapPin {
  const MapPin({required this.id, required this.point, required this.color, this.radius = 9, this.onTap, this.iconImage, this.label});
  final String id;
  final GeoPoint point;
  final Color color;
  final double radius;
  final VoidCallback? onTap;

  /// Image de badge MapLibre déjà enregistrée dans le style (par exemple `poi-food`).
  final String? iconImage;

  /// Libellé facultatif (nom d'arrêt ou de gare) affiché au-dessus du repère.
  final String? label;
}

/// Ligne supplémentaire (tronçon de transport en commun, trace…).
class MapPolyline {
  const MapPolyline({required this.points, required this.color, this.width = 5, this.dashed = false, this.tag});

  /// Objet renvoyé à [StrasseMapController.onLineTag] quand la ligne est touchée.
  final Object? tag;
  final List<GeoPoint> points;
  final Color color;
  final double width;
  final bool dashed;
}

ml.LatLng _ll(GeoPoint p) => ml.LatLng(p.lat, p.lon);

/// Pilote la carte : tout ce qui est dessiné dessus (itinéraires, position, épingles, événements) est mémorisé ici
/// et redessiné automatiquement après un changement de style (clair/sombre, personnalisation…).
class _FollowCam {
  const _FollowCam({required this.zoom, required this.tilt, required this.useHeading, this.fallbackBearing});
  final double zoom;
  final double tilt;
  final bool useHeading;
  final double? fallbackBearing;
}

class StrasseMapController {
  ml.MapLibreMapController? _c;
  Future<void> _queue = Future.value();

  List<RouteOption> _routes = const [];
  int _selected = 0;
  Color _routeColor = const Color(0xFF1F7FD1);
  List<MapPin> _pins = const [];
  List<MapEvent> _events = const [];
  List<MapPolyline> _extraLines = const [];
  List<MapPin> _transitStops = const [];
  List<MapPin> _poiPins = const [];
  GeoPoint? _user;
  bool _userStale = false;
  double _userAccuracy = 0;
  Color _userColor = const Color(0xFF1F7FD1);

  ml.Circle? _userHalo;
  ml.Circle? _userDot;
  /// Véhicule : source GeoJSON + couche `symbol` (permet `icon-allow-overlap` et une rotation alignée sur la carte,
  /// que `SymbolOptions` n'expose pas).
  bool _vehicleLayerReady = false;
  bool _vehicleShown = false;
  VehicleIcon _vehicle = VehicleIcon.arrow;
  bool _useVehicle = false;
  Uint8List? _customVehicleImage;
  String? _customVehicleImageKey;
  double _userBearing = 0;
  String? _vehicleImageKey;
  final List<ml.Line> _lines = [];
  final List<ml.Circle> _circles = [];
  final Map<String, int> _lineToRoute = {};
  final Map<String, Object> _lineToTag = {};
  final Map<String, MapEvent> _circleToEvent = {};
  final Map<String, MapPin> _circleToPin = {};
  final Map<String, MapPin> _symbolToPin = {};
  bool _externalSatelliteEnabled = false;

  static const String _satelliteWorldSource = 'strasse-ext-satellite-world-source';
  static const String _satelliteFranceSource = 'strasse-ext-satellite-france-source';
  static const String _satelliteWorldLayer = 'strasse-ext-satellite-world-layer';
  static const String _satelliteFranceLayer = 'strasse-ext-satellite-france-layer';

  void Function(int routeIndex)? onRouteTapped;
  void Function(MapEvent event)? onEventTapped;
  void Function(Object tag)? onLineTag;
  VoidCallback? onUserMoved;
  DateTime _lastProgrammatic = DateTime.fromMillisecondsSinceEpoch(0);
  bool trackUserGestures = false;

  bool get isReady => _c != null;

  /// Capture une image PNG de la carte courante pour l'aperçu du widget d'accueil.
  /// La capture échoue silencieusement si la vue native n'est pas encore prête ou est détruite.
  Future<Uint8List?> takeWidgetSnapshot({int width = 720, int height = 360}) async {
    final c = _c;
    if (c == null) return null;
    try {
      return await c.takeSnapshot(width: width, height: height).timeout(const Duration(seconds: 6));
    } catch (_) {
      return null;
    }
  }

  void attach(ml.MapLibreMapController controller) {
    _c = controller;
    controller.onCircleTapped.add(_circleTapped);
    controller.onLineTapped.add(_lineTapped);
    controller.onSymbolTapped.add(_symbolTapped);
    controller.addListener(_cameraChanged);
  }

  void detach() {
    _stopGlide();
    _c?.removeListener(_cameraChanged);
    _c?.onSymbolTapped.remove(_symbolTapped);
    _c = null;
  }

  void _cameraChanged() {
    if (!trackUserGestures) return;
    if (DateTime.now().difference(_lastProgrammatic).inMilliseconds > 1500) onUserMoved?.call();
  }

  void _circleTapped(ml.Circle c) {
    final e = _circleToEvent[c.id];
    if (e != null) {
      onEventTapped?.call(e);
      return;
    }
    _circleToPin[c.id]?.onTap?.call();
  }

  void _lineTapped(ml.Line l) {
    final i = _lineToRoute[l.id];
    if (i != null) {
      onRouteTapped?.call(i);
      return;
    }
    final tag = _lineToTag[l.id];
    if (tag != null) onLineTag?.call(tag);
  }

  void _symbolTapped(ml.Symbol symbol) {
    _symbolToPin[symbol.id]?.onTap?.call();
  }

  Future<void> _enqueue(Future<void> Function() task) {
    _queue = _queue.then((_) async {
      try {
        await task();
      } catch (_) {
        // Un échec de dessin (carte détruite, style en rechargement) ne doit jamais planter l'application.
      }
    });
    return _queue;
  }

  /// Active l'imagerie satellite au-dessus de n'importe quel style fournisseur distant.
  /// Le style du fournisseur n'est jamais remplacé : seules deux sources raster sont ajoutées.
  Future<void> setExternalSatelliteEnabled(bool enabled) {
    _externalSatelliteEnabled = enabled;
    return _enqueue(_applyExternalSatellite);
  }

  Future<void> _applyExternalSatellite() async {
    final c = _c;
    if (c == null) return;

    final layerIds = (await c.getLayerIds()).whereType<String>().toSet();
    if (!_externalSatelliteEnabled) {
      for (final id in const [_satelliteFranceLayer, _satelliteWorldLayer]) {
        if (layerIds.contains(id)) {
          await c.removeLayer(id);
        }
      }
      final sourceIds = (await c.getSourceIds()).toSet();
      for (final id in const [_satelliteFranceSource, _satelliteWorldSource]) {
        if (sourceIds.contains(id)) {
          await c.removeSource(id);
        }
      }
      return;
    }

    final sourceIds = (await c.getSourceIds()).toSet();
    if (!sourceIds.contains(_satelliteWorldSource)) {
      await c.addSource(
        _satelliteWorldSource,
        const ml.RasterSourceProperties(
          tiles: ['https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless_3857/default/g/{z}/{y}/{x}.jpg'],
          tileSize: 256,
          maxzoom: 13,
          attribution: 'EOxCloudless https://cloudless.eox.at by EOX IT Services GmbH (Contains modified Copernicus Sentinel data 2016 & 2017)',
        ),
      );
    }
    if (!sourceIds.contains(_satelliteFranceSource)) {
      await c.addSource(
        _satelliteFranceSource,
        const ml.RasterSourceProperties(
          tiles: [
            'https://data.geopf.fr/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=ORTHOIMAGERY.ORTHOPHOTOS&STYLE=normal&TILEMATRIXSET=PM&TILEMATRIX={z}&TILEROW={y}&TILECOL={x}&FORMAT=image/jpeg',
          ],
          tileSize: 256,
          minzoom: 6,
          maxzoom: 19,
          bounds: [-5.6, 41.2, 10.0, 51.2],
          attribution: 'Orthophotographies © IGN (Licence Ouverte)',
        ),
      );
    }

    // Place les images au-dessus des aplats de fond et sous les premières routes/étiquettes
    // du style chargé. Les ID des couches sont lus dans le style original du fournisseur.
    String? belowLayerId;
    final rawStyle = await c.getStyle();
    if (rawStyle != null && rawStyle.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawStyle);
        final layers = decoded is Map ? decoded['layers'] : null;
        if (layers is List) {
          for (final layer in layers) {
            // Insérer l'image sous la première couche de routes ou de symboles afin de préserver les libellés.
            if (layer is Map && layer['id'] is String && const {'line', 'symbol'}.contains(layer['type'])) {
              belowLayerId = layer['id'] as String;
              break;
            }
          }
        }
      } on FormatException {
        // Certains styles propriétaires ne sont pas exposés sous forme de JSON exploitable.
      }
    }

    final existingLayers = (await c.getLayerIds()).whereType<String>().toSet();
    if (!existingLayers.contains(_satelliteWorldLayer)) {
      await c.addRasterLayer(
        _satelliteWorldSource,
        _satelliteWorldLayer,
        const ml.RasterLayerProperties(rasterFadeDuration: 150),
        belowLayerId: belowLayerId,
        maxzoom: 13,
      );
    }
    if (!existingLayers.contains(_satelliteFranceLayer)) {
      await c.addRasterLayer(
        _satelliteFranceSource,
        _satelliteFranceLayer,
        const ml.RasterLayerProperties(rasterFadeDuration: 150),
        belowLayerId: belowLayerId,
        minzoom: 6,
        maxzoom: 19,
      );
    }
  }

  // ------------------------------------------------------------ État souhaité

  Future<void> setRoutes(List<RouteOption> routes, int selected, Color color) {
    _routes = routes;
    _selected = selected;
    _routeColor = color;
    return _enqueue(_drawRoutes);
  }

  Future<void> setPins(List<MapPin> pins) {
    _pins = pins;
    return _enqueue(_drawPins);
  }

  Future<void> setEvents(List<MapEvent> events) {
    _events = events;
    return _enqueue(_drawPins);
  }

  /// Arrêts de transport en commun (cercles plus petits que les résultats de recherche, dessinés dessous).
  Future<void> setTransitStops(List<MapPin> stops) {
    _transitStops = stops;
    return _enqueue(_drawPins);
  }

  /// Hôtels, restaurants et sites touristiques de la zone visible.
  Future<void> setPoiPins(List<MapPin> pins) {
    _poiPins = pins;
    return _enqueue(_drawPins);
  }

  Future<void> setExtraLines(List<MapPolyline> lines) {
    _extraLines = lines;
    return _enqueue(_drawRoutes);
  }

  /// Remplace le point bleu par le pictogramme choisi ou par une image PNG importée localement.
  Future<void> setVehicle(VehicleIcon? icon, {Uint8List? customImage}) {
    final use = icon != null;
    final imageKey = customImage == null
        ? null
        : '${customImage.length}-${customImage.first}-${customImage[customImage.length ~/ 2]}-${customImage.last}';
    if (use == _useVehicle &&
        (icon ?? _vehicle) == _vehicle &&
        imageKey == _customVehicleImageKey) {
      return Future.value();
    }
    _useVehicle = use;
    if (icon != null) _vehicle = icon;
    _customVehicleImage = customImage == null ? null : Uint8List.fromList(customImage);
    _customVehicleImageKey = imageKey;
    return _enqueue(() => _drawUserNow(force: true));
  }

  Future<void> setUser(GeoPoint? p, {double accuracy = 0, bool stale = false, Color? color, double? bearing}) {
    _userAccuracy = accuracy;
    _userStale = stale;
    if (color != null) _userColor = color;
    if (p == null) {
      _stopGlide();
      _user = null;
      _shown = null;
      return _enqueue(_drawUser);
    }
    final now = DateTime.now();
    final newBearing = bearing ?? _userBearing;
    final first = _shown == null || _user == null;
    // Saut important (changement de lieu, reprise après une longue pause) : on s'y place sans glisser.
    if (first || distanceM(_shown!, p) > 250) {
      _stopGlide();
      _user = p;
      _shown = p;
      _userBearing = newBearing;
      _shownBearing = newBearing;
      _lastFixAt = now;
      return _enqueue(_drawUser);
    }
    // Glissement de la position affichée vers la nouvelle mesure GPS, sur la durée réellement écoulée entre deux
    // mesures (jamais de téléportation) ; la précision et le cap affichés restent ceux du GPS.
    final gap = _lastFixAt == null ? 1000 : now.difference(_lastFixAt!).inMilliseconds;
    _lastFixAt = now;
    _glideFrom = _shown;
    _glideFromBearing = _shownBearing;
    _user = p;
    _userBearing = newBearing;
    _glideStart = now;
    _glideMs = gap.clamp(350, 1600);
    _startGlide();
    return _queue;
  }

  // ---------------------------------------------------------- Glissement

  GeoPoint? _shown; // position réellement dessinée
  double _shownBearing = 0;
  GeoPoint? _glideFrom;
  double _glideFromBearing = 0;
  DateTime _glideStart = DateTime.fromMillisecondsSinceEpoch(0);
  int _glideMs = 1000;
  DateTime? _lastFixAt;
  Timer? _glideTimer;
  bool _framePending = false;
  _FollowCam? _cam;

  /// Fait suivre la caméra au véhicule à chaque image (au lieu d'une animation par mesure GPS) : carte et véhicule
  /// restent synchronisés. `null` arrête le suivi.
  void setFollowCamera({double zoom = 16.5, double tilt = 0, bool useHeading = true, double? fallbackBearing}) {
    _cam = _FollowCam(zoom: zoom, tilt: tilt, useHeading: useHeading, fallbackBearing: fallbackBearing);
    if (_glideTimer == null && _shown != null) _enqueue(_frame);
  }

  void clearFollowCamera() => _cam = null;

  void _startGlide() {
    _glideTimer ??= Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (_framePending) return;
      _framePending = true;
      _enqueue(_frame);
    });
  }

  void _stopGlide() {
    _glideTimer?.cancel();
    _glideTimer = null;
    _framePending = false;
  }

  static double _lerpAngle(double a, double b, double t) {
    var d = (b - a) % 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    return (a + d * t) % 360;
  }

  Future<void> _frame() async {
    _framePending = false;
    final c = _c;
    final from = _glideFrom;
    final to = _user;
    if (c == null || to == null) {
      _stopGlide();
      return;
    }
    final elapsed = DateTime.now().difference(_glideStart).inMilliseconds;
    final t = from == null ? 1.0 : (elapsed / _glideMs).clamp(0.0, 1.0);
    if (from != null) {
      _shown = GeoPoint(from.lat + (to.lat - from.lat) * t, from.lon + (to.lon - from.lon) * t);
      _shownBearing = _lerpAngle(_glideFromBearing, _userBearing, math.min(1.0, t * 1.5));
    } else {
      _shown = to;
      _shownBearing = _userBearing;
    }
    await _drawUserNow();
    final cam = _cam;
    final shown = _shown;
    if (cam != null && shown != null) {
      _lastProgrammatic = DateTime.now();
      try {
        await c.moveCamera(ml.CameraUpdate.newCameraPosition(ml.CameraPosition(
          target: _ll(shown),
          zoom: cam.zoom,
          bearing: cam.useHeading ? _shownBearing : (cam.fallbackBearing ?? 0),
          tilt: cam.tilt,
        )));
      } catch (_) {}
    }
    // Fin du glissement : on arrête la minuterie (elle repart à la mesure suivante).
    if (t >= 1.0) _stopGlide();
  }

  /// Redessine tout après un (re)chargement de style.
  Future<void> reapply() => _enqueue(() async {
        final c = _c;
        if (c == null) return;
        await _applyExternalSatellite();
        await c.clearLines();
        await c.clearCircles();
        await c.clearSymbols();
        _symbolsUnavailable.clear();
        _symbolToPin.clear();
        _lines.clear();
        _circles.clear();
        _lineToRoute.clear();
        _lineToTag.clear();
        _circleToEvent.clear();
        _circleToPin.clear();
        _userDot = null;
        _userHalo = null;
        _vehicleLayerReady = false;
        _vehicleShown = false;
        _vehicleImageKey = null;
        await _registerPoiBadges(c);
        await _drawRoutesNow();
        await _drawPinsNow();
        await _drawUserNow();
      });

  Future<void> _registerPoiBadges(ml.MapLibreMapController c) async {
    for (final b in [...PoiBadges.all, PoiBadges.other]) {
      try {
        await c.addImage(b.image, await PoiBadges.render(b));
      } catch (_) {
        // Une image déjà présente n'empêche pas l'enregistrement des badges suivants.
      }
    }
  }

  /// Certains styles tiers n'acceptent pas les images d'annotation. Ces POI gardent alors
  /// un cercle cliquable au lieu de disparaître.
  final Set<String> _symbolsUnavailable = {};

  /// Convertit la feature réellement touchée en fiche lieu, quel que soit son schéma OSM.
  /// Les surfaces et les lignes utilisent le point du toucher ; les points conservent leur position réelle.
  static Place? placeFromRenderedFeature(Object? feature, {GeoPoint? tappedPoint}) {
    if (feature is! Map) return null;
    final rawProperties = feature['properties'];
    if (rawProperties is! Map) return null;
    final properties = Map<String, dynamic>.from(rawProperties);
    final rawGeometry = feature['geometry'];
    final geometry = rawGeometry is Map ? rawGeometry : const <String, dynamic>{};
    final rawLayer = feature['layer'];
    final layerId = rawLayer is Map ? rawLayer['id']?.toString() ?? '' : '';
    final sourceLayer = (feature['sourceLayer'] ?? feature['source-layer'] ?? '').toString().toLowerCase();
    final layerName = layerId.toLowerCase();
    final descriptor = '$sourceLayer $layerName';
    String? valueFor(List<String> keys) {
      for (final key in keys) {
        final value = properties[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return null;
    }

    final name = valueFor(const [
      'name:fr', 'name_fr', 'name', 'name:en', 'name_en', 'name:latin',
      'official_name', 'brand', 'housename',
    ]);
    const tagKeys = [
      'amenity', 'shop', 'tourism', 'leisure', 'healthcare', 'office', 'craft',
      'club', 'sport', 'railway', 'public_transport', 'aeroway', 'natural',
      'man_made', 'emergency', 'historic', 'place', 'building', 'landuse',
      'landcover', 'waterway', 'barrier', 'military', 'highway', 'route', 'wetland',
    ];
    String? tagKey;
    String? tagValue;
    for (final key in tagKeys) {
      final value = properties[key];
      if (value is String && value.trim().isNotEmpty) {
        tagKey = key;
        tagValue = value.trim();
        break;
      }
    }
    final kind = valueFor(const ['subclass', 'kind', 'class', 'type']);
    if (tagValue == null && kind != null) {
      if (sourceLayer == 'sites') {
        tagKey = 'amenity';
        tagValue = kind;
      } else if (sourceLayer == 'land' || sourceLayer == 'park' || sourceLayer == 'landcover' || sourceLayer == 'landuse' || sourceLayer == 'natural') {
        tagKey = const ['forest', 'wood', 'grass', 'meadow', 'scrub', 'wetland', 'heath', 'bare_rock'].contains(kind) ? 'landcover' : 'leisure';
        tagValue = kind;
      } else if (sourceLayer == 'streets' || sourceLayer == 'street_labels' || sourceLayer == 'transportation' || sourceLayer == 'transportation_name') {
        tagKey = 'highway';
        tagValue = kind;
      } else if (sourceLayer == 'pois' || sourceLayer == 'public_transport') {
        tagKey = 'amenity';
        tagValue = kind;
      } else {
        tagKey = properties['class'] is String ? 'amenity' : 'feature';
        tagValue = kind;
      }
    }

    String? kindLabel() {
      if (tagValue != null) return Place.categoryLabel(tagKey ?? '', tagValue);
      if (sourceLayer == 'buildings' || sourceLayer == 'building' || descriptor.contains('building')) return 'Bâtiment';
      if (sourceLayer == 'sites') return 'Établissement';
      if (sourceLayer == 'land' || sourceLayer == 'park' || sourceLayer == 'landcover' || sourceLayer == 'landuse' || descriptor.contains('park')) return 'Espace naturel';
      if (sourceLayer == 'pois' || sourceLayer == 'poi' || descriptor.contains('poi')) return 'Lieu';
      if (sourceLayer == 'public_transport' || descriptor.contains('transit')) return 'Arrêt de transport';
      if (sourceLayer == 'streets' || sourceLayer == 'street_labels' || sourceLayer == 'transportation' || sourceLayer == 'transportation_name') return 'Voie';
      if (sourceLayer == 'place_labels' || sourceLayer == 'place') return 'Lieu habité';
      if (sourceLayer.contains('water')) return 'Élément hydrographique';
      if (sourceLayer.contains('aeroway') || sourceLayer == 'airport') return 'Infrastructure aéronautique';
      if (sourceLayer.contains('boundary') || sourceLayer == 'administrative') return 'Limite administrative';
      return null;
    }

    final category = kindLabel();
    const knownLayers = {
      'poi', 'pois', 'park', 'land', 'sites', 'buildings', 'building',
      'streets', 'street_labels', 'street_polygons', 'street_polygons_labels',
      'transportation', 'transportation_name', 'place', 'place_labels',
      'public_transport', 'water', 'water_polygons', 'water_lines', 'waterway', 'addresses',
      'landcover', 'landuse', 'natural', 'aeroway', 'boundaries', 'boundary',
      'administrative', 'housenumbers',
    };
    final hasProperties = sourceLayer.isNotEmpty &&
        properties.values.any((value) => value != null && value.toString().trim().isNotEmpty);
    final recognized = name != null || tagValue != null || hasProperties ||
        knownLayers.contains(sourceLayer) || knownLayers.any((layer) => layerName.contains(layer));
    if (!recognized) return null;

    final geometryType = geometry['type']?.toString();
    GeoPoint? point;
    if (geometryType == 'Point') {
      final coordinates = geometry['coordinates'];
      if (coordinates is List && coordinates.length >= 2 && coordinates[0] is num && coordinates[1] is num) {
        point = GeoPoint((coordinates[1] as num).toDouble(), (coordinates[0] as num).toDouble());
      }
    }
    point ??= tappedPoint;
    if (point == null || !point.lat.isFinite || !point.lon.isFinite ||
        point.lat < -90 || point.lat > 90 || point.lon < -180 || point.lon > 180) return null;

    final title = name ?? category ?? 'Élément cartographique';
    final featureId = feature['id']?.toString() ?? properties['osm_id']?.toString();
    final stableId = featureId == null || featureId.isEmpty
        ? '$sourceLayer:${title.toLowerCase()}:${point.lat.toStringAsFixed(6)},${point.lon.toStringAsFixed(6)}'
        : featureId;
    final street = valueFor(const ['addr:street', 'street']);
    final houseNumber = valueFor(const ['addr:housenumber', 'housenumber']);
    final address = [if (street != null) street, if (houseNumber != null) houseNumber].join(' ');
    return Place(
      id: 'map:$stableId',
      name: title,
      point: point,
      address: address.isEmpty ? null : address,
      category: category,
      phone: valueFor(const ['phone', 'contact:phone']),
      website: valueFor(const ['website', 'contact:website']),
      openingHours: valueFor(const ['opening_hours']),
      description: valueFor(const ['description']),
      source: 'map',
    );
  }

  /// Lieu déjà repéré dans la zone touchée. Interroge le style chargé plutôt que des identifiants
  /// de couches propriétaires qui n'existent pas chez tous les fournisseurs MapLibre.
  Future<Place?> placeAt(math.Point<double> screen, {GeoPoint? tappedPoint}) async {
    final c = _c;
    if (c == null) return null;
    try {
      final rect = Rect.fromCenter(center: Offset(screen.x, screen.y), width: 72, height: 72);
      final layerIds = (await c.getLayerIds()).whereType<String>().toList(growable: false);
      if (layerIds.isEmpty) return null;
      final found = await c.queryRenderedFeaturesInRect(rect, layerIds, null);
      final ordered = found.toList();
      ordered.sort((a, b) {
        int priority(Object? feature) {
          if (feature is! Map) return 9;
          final layer = feature['layer'];
          final id = (layer is Map ? layer['id'] : null)?.toString().toLowerCase() ?? '';
          final sourceLayer = (feature['sourceLayer'] ?? feature['source-layer'] ?? '').toString().toLowerCase();
          if (id.contains('poi-badge') || id.contains('poi-dot') || id.contains('poi-label') || sourceLayer == 'poi' || sourceLayer == 'pois') return 0;
          if (id.contains('site') || id.contains('transit') || sourceLayer == 'sites' || sourceLayer == 'public_transport') return 1;
          if (sourceLayer == 'park' || sourceLayer == 'land') return 2;
          if (sourceLayer == 'building' || sourceLayer == 'buildings') return 3;
          if (sourceLayer.contains('transportation') || sourceLayer.contains('street')) return 4;
          return 5;
        }
        return priority(a).compareTo(priority(b));
      });
      for (final feature in ordered) {
        final place = placeFromRenderedFeature(feature, tappedPoint: tappedPoint);
        if (place != null) return place;
      }
    } catch (_) {
      // Les styles sans requête de features disponible conservent le geste de carte normal.
    }
    return null;
  }

  // ----------------------------------------------------------------- Dessin

  Future<void> _drawRoutes() async {
    if (_c == null) return;
    await _drawRoutesNow();
    // La position doit rester au-dessus des lignes.
    await _drawUserNow(force: true);
  }

  Future<void> _drawRoutesNow() async {
    final c = _c;
    if (c == null) return;
    if (_lines.isNotEmpty) await c.removeLines(List.of(_lines));
    _lines.clear();
    _lineToRoute.clear();
    _lineToTag.clear();

    // Alternatives d'abord (dessous), puis l'itinéraire sélectionné avec son contour.
    for (var i = 0; i < _routes.length; i++) {
      if (i == _selected) continue;
      final line = await c.addLine(ml.LineOptions(
        geometry: _routes[i].shape.map(_ll).toList(),
        lineColor: hex(const Color(0xFF7C8796)),
        lineWidth: 6,
        lineOpacity: 0.85,
        lineJoin: 'round',
      ));
      _lines.add(line);
      _lineToRoute[line.id] = i;
    }
    if (_routes.isNotEmpty && _selected < _routes.length) {
      final pts = _routes[_selected].shape.map(_ll).toList();
      _lines.add(await c.addLine(ml.LineOptions(geometry: pts, lineColor: '#FFFFFF', lineWidth: 11, lineOpacity: 0.95, lineJoin: 'round')));
      final main = await c.addLine(ml.LineOptions(geometry: pts, lineColor: hex(_routeColor), lineWidth: 7, lineOpacity: 1, lineJoin: 'round'));
      _lines.add(main);
      _lineToRoute[main.id] = _selected;
    }
    for (final l in _extraLines) {
      final line = await c.addLine(ml.LineOptions(
        geometry: l.points.map(_ll).toList(),
        lineColor: hex(l.color),
        lineWidth: l.width,
        lineOpacity: 0.95,
        lineJoin: 'round',
        linePattern: null,
      ));
      _lines.add(line);
      if (l.tag != null) _lineToTag[line.id] = l.tag!;
    }
  }

  Future<void> _drawPins() async {
    if (_c == null) return;
    await _drawPinsNow();
    await _drawUserNow(force: true);
  }

  Future<void> _drawPinsNow() async {
    final c = _c;
    if (c == null) return;
    if (_circles.isNotEmpty) await c.removeCircles(List.of(_circles));
    _circles.clear();
    _circleToEvent.clear();
    _circleToPin.clear();
    _symbolToPin.clear();
    if (_symbolToPin.isEmpty) {
      try {
        await c.clearSymbols();
      } catch (_) {
        // Aucun symbole d'annotation sur ce style ou après une reconstruction native.
      }
    }

    for (final e in _events) {
      final circle = await c.addCircle(ml.CircleOptions(
        geometry: _ll(e.point),
        circleRadius: 10,
        circleColor: hex(e.type.color),
        circleStrokeColor: '#FFFFFF',
        circleStrokeWidth: 2.5,
        circleOpacity: 0.95,
      ));
      _circles.add(circle);
      _circleToEvent[circle.id] = e;
    }
    for (final p in _transitStops) {
      final circle = await c.addCircle(ml.CircleOptions(
        geometry: _ll(p.point),
        circleRadius: p.radius,
        circleColor: hex(p.color),
        circleStrokeColor: '#FFFFFF',
        circleStrokeWidth: 2,
      ));
      _circles.add(circle);
      _circleToPin[circle.id] = p;
      final label = p.label?.trim() ?? '';
      if (label.isNotEmpty) {
        try {
          final symbol = await c.addSymbol(ml.SymbolOptions(
            geometry: _ll(p.point),
            textField: label,
            textSize: 10,
            textColor: hex(p.color),
            textHaloColor: '#FFFFFF',
            textHaloWidth: 1.5,
            textOffset: const Offset(0, 1.1),
            textAnchor: 'top',
          ));
          _symbolToPin[symbol.id] = p;
        } catch (_) {
          // La pastille reste affichée si le fournisseur de style ne publie pas les glyphes.
        }
      }
    }

    for (final p in _poiPins) {
      final image = p.iconImage;
      if (image != null && !_symbolsUnavailable.contains(image)) {
        try {
          final symbol = await c.addSymbol(ml.SymbolOptions(
            geometry: _ll(p.point),
            iconImage: image,
            iconSize: 0.9,
            iconAnchor: 'bottom',
          ));
          _symbolToPin[symbol.id] = p;
          continue;
        } catch (_) {
          _symbolsUnavailable.add(image);
        }
      }
      final circle = await c.addCircle(ml.CircleOptions(
        geometry: _ll(p.point),
        circleRadius: p.radius,
        circleColor: hex(p.color),
        circleStrokeColor: '#FFFFFF',
        circleStrokeWidth: 2,
      ));
      _circles.add(circle);
      _circleToPin[circle.id] = p;
    }
    for (final p in _pins) {
      final circle = await c.addCircle(ml.CircleOptions(
        geometry: _ll(p.point),
        circleRadius: p.radius,
        circleColor: hex(p.color),
        circleStrokeColor: '#FFFFFF',
        circleStrokeWidth: 3,
      ));
      _circles.add(circle);
      _circleToPin[circle.id] = p;
    }
  }

  Future<void> _drawUser() async {
    if (_c == null) return;
    await _drawUserNow();
  }

  Future<void> _removeUser(ml.MapLibreMapController c) async {
    if (_userHalo != null) await c.removeCircle(_userHalo!);
    if (_userDot != null) await c.removeCircle(_userDot!);
    await _hideVehicle(c);
    _userHalo = null;
    _userDot = null;
  }

  static const _vehicleSource = 'strasse-vehicle-src';
  static const _vehicleLayer = 'strasse-vehicle-layer';

  Map<String, dynamic> _vehicleGeoJson(GeoPoint p, String image) => {
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'geometry': {'type': 'Point', 'coordinates': [p.lon, p.lat]},
            'properties': {'img': image, 'bearing': _shownBearing},
          },
        ],
      };

  Future<void> _showVehicle(ml.MapLibreMapController c, GeoPoint p, String image) async {
    final data = _vehicleGeoJson(p, image);
    if (!_vehicleLayerReady) {
      try {
        await c.addSource(_vehicleSource, ml.GeojsonSourceProperties(data: data));
        await c.addSymbolLayer(
          _vehicleSource,
          _vehicleLayer,
          ml.SymbolLayerProperties(
            iconImage: ['get', 'img'],
            iconSize: 0.42,
            iconRotate: ['get', 'bearing'],
            iconAllowOverlap: true,
            iconIgnorePlacement: true,
            iconRotationAlignment: 'map',
            iconPitchAlignment: 'map',
          ),
        );
        _vehicleLayerReady = true;
      } catch (_) {
        // La source existe déjà (style rechargé) : on la met simplement à jour ci-dessous.
        _vehicleLayerReady = true;
      }
    } else {
      await c.setGeoJsonSource(_vehicleSource, data);
    }
    _vehicleShown = true;
  }

  Future<void> _hideVehicle(ml.MapLibreMapController c) async {
    if (!_vehicleLayerReady || !_vehicleShown) return;
    try {
      await c.setGeoJsonSource(_vehicleSource, {'type': 'FeatureCollection', 'features': <dynamic>[]});
    } catch (_) {}
    _vehicleShown = false;
  }

  Future<void> _drawUserNow({bool force = false}) async {
    final c = _c;
    if (c == null) return;
    final p = _shown ?? _user;
    if (force || p == null) await _removeUser(c);
    if (p == null) return;
    final color = _userStale ? const Color(0xFF8A93A0) : _userColor;
    final vehicle = _useVehicle && (_customVehicleImage != null || _vehicle != VehicleIcon.arrow);
    // Halo = précision approximative (borné pour rester lisible).
    final haloPx = (_userAccuracy.clamp(10, 120) / 3).toDouble() + 12;
    if (_userHalo == null) {
      _userHalo = await c.addCircle(ml.CircleOptions(geometry: _ll(p), circleRadius: haloPx, circleColor: hex(color), circleOpacity: 0.18));
    } else {
      await c.updateCircle(_userHalo!, ml.CircleOptions(geometry: _ll(p), circleRadius: haloPx, circleColor: hex(color)));
    }
    if (vehicle) {
      final key = '${_vehicle.name}-${color.value}-${_customVehicleImageKey ?? 'builtin'}';
      if (_vehicleImageKey != key) {
        final image = _customVehicleImage ?? await renderVehiclePng(_vehicle, color);
        await c.addImage('vehicle-$key', image);
        _vehicleImageKey = key;
      }
      await _showVehicle(c, p, 'vehicle-$key');
      if (_userDot != null) {
        await c.removeCircle(_userDot!);
        _userDot = null;
      }
    } else {
      await _hideVehicle(c);
      if (_userDot == null) {
        _userDot = await c.addCircle(ml.CircleOptions(geometry: _ll(p), circleRadius: 8, circleColor: hex(color), circleStrokeColor: '#FFFFFF', circleStrokeWidth: 3));
      } else {
        await c.updateCircle(_userDot!, ml.CircleOptions(geometry: _ll(p), circleColor: hex(color)));
      }
    }
  }

  // ----------------------------------------------------------------- Caméra

  Future<void> flyTo(GeoPoint p, {double? zoom, double bearing = 0, double tilt = 0, int ms = 700}) async {
    final c = _c;
    if (c == null) return;
    _lastProgrammatic = DateTime.now();
    try {
      await c.animateCamera(
        ml.CameraUpdate.newCameraPosition(ml.CameraPosition(
          target: _ll(p),
          zoom: zoom ?? (c.cameraPosition?.zoom ?? 14),
          bearing: bearing,
          tilt: tilt,
        )),
        duration: Duration(milliseconds: ms),
      );
    } catch (_) {}
  }

  Future<void> fitPoints(List<GeoPoint> pts, {double left = 48, double top = 48, double right = 48, double bottom = 48}) async {
    final c = _c;
    if (c == null || pts.isEmpty) return;
    _lastProgrammatic = DateTime.now();
    final b = GeoBounds.fromPoints(pts);
    try {
      if (b.latSpan < 1e-5 && b.lonSpan < 1e-5) {
        await flyTo(pts.first, zoom: 15);
        return;
      }
      await c.animateCamera(
        ml.CameraUpdate.newLatLngBounds(
          ml.LatLngBounds(southwest: ml.LatLng(b.south, b.west), northeast: ml.LatLng(b.north, b.east)),
          left: left,
          top: top,
          right: right,
          bottom: bottom,
        ),
        duration: const Duration(milliseconds: 700),
      );
    } catch (_) {}
  }

  Future<void> zoomBy(double delta) async {
    final c = _c;
    if (c == null) return;
    _lastProgrammatic = DateTime.now();
    try {
      await c.animateCamera(ml.CameraUpdate.zoomBy(delta));
    } catch (_) {}
  }

  Future<void> resetNorth() async {
    final c = _c;
    final cam = c?.cameraPosition;
    if (c == null || cam == null) return;
    _lastProgrammatic = DateTime.now();
    try {
      await c.animateCamera(ml.CameraUpdate.newCameraPosition(ml.CameraPosition(target: cam.target, zoom: cam.zoom, bearing: 0, tilt: 0)));
    } catch (_) {}
  }

  double get bearing => _c?.cameraPosition?.bearing ?? 0;
  double get zoom => _c?.cameraPosition?.zoom ?? 0;
  GeoPoint? get center {
    final t = _c?.cameraPosition?.target;
    return t == null ? null : GeoPoint(t.latitude, t.longitude);
  }

  Future<GeoBounds?> visibleBounds() async {
    final c = _c;
    if (c == null) return null;
    try {
      final b = await c.getVisibleRegion();
      return GeoBounds(south: b.southwest.latitude, west: b.southwest.longitude, north: b.northeast.latitude, east: b.northeast.longitude);
    } catch (_) {
      return null;
    }
  }
}

/// Carte Strasse : style généré selon les réglages, crédits OpenStreetMap, état « serveur de cartes absent ».
class StrasseMap extends ConsumerStatefulWidget {
  const StrasseMap({
    super.key,
    required this.onReady,
    this.initialTarget,
    this.initialZoom = 14,
    this.forceDark,
    this.onTap,
    this.onLongPress,
    this.onPlaceTap,
    this.onCameraIdle,
    this.interactive = true,
    this.lockNorth = false,
    this.attributionBottomPadding = 8,
  });

  final void Function(StrasseMapController controller) onReady;
  final GeoPoint? initialTarget;
  final double initialZoom;

  /// Force le mode sombre ou clair (navigation de nuit) ; null suit les réglages.
  final bool? forceDark;
  final void Function(GeoPoint point)? onTap;
  final void Function(GeoPoint point)? onLongPress;

  /// Appelé quand on touche un lieu déjà marqué sur la carte (badge ou nom) : un seul toucher suffit.
  final void Function(Place place)? onPlaceTap;
  final VoidCallback? onCameraIdle;
  final bool interactive;

  /// Bloque rotation et inclinaison : la carte reste orientée nord (sélection de zone).
  final bool lockNorth;
  final double attributionBottomPadding;

  @override
  ConsumerState<StrasseMap> createState() => _StrasseMapState();
}

class _StrasseMapState extends ConsumerState<StrasseMap> {
  final StrasseMapController _controller = StrasseMapController();
  late final MapProviderHealthCheck _mapHealthCheck = MapProviderHealthCheck(
    userAgent: ref.read(appConfigProvider).userAgent,
  );
  Timer? _mapHealthTimer;
  Timer? _styleRetryTimer;
  int _styleRetryCount = 0;
  int _mapWidgetKey = 0;
  ServiceProvider? _activeTilesProvider;
  bool _checkingMapProvider = false;
  bool _mapProviderUnavailable = false;
  String _style = '';
  String _styleKey = '';
  String? _providerDescriptorRequestedUrl;
  Map<String, dynamic>? _providerDescriptorDocument;
  bool _providerDescriptorLoading = false;
  String? _providerDescriptorFailedUrl;
  bool _providerDescriptorIsStyle = false;
  late final Dio _styleDio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 4),
    receiveTimeout: const Duration(seconds: 6),
    sendTimeout: const Duration(seconds: 3),
    headers: {
      'Accept': 'application/json',
      'User-Agent': ref.read(appConfigProvider).userAgent,
    },
  ));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _resolveMapProvider();
    });
    _mapHealthTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      _resolveMapProvider();
    });
  }

  @override
  void dispose() {
    _mapHealthTimer?.cancel();
    _styleRetryTimer?.cancel();
    _mapHealthCheck.close();
    _styleDio.close(force: true);
    _controller.detach();
    super.dispose();
  }

  String _mapProviderConfigurationKey(ProviderResolver resolver) => [
        resolver.settings.autoFallback,
        for (final provider in resolver.mapCandidates())
          '${provider.id}|${provider.adapter}|${ProviderResolver.normalize(resolver.urlOf(provider))}',
      ].join('|');

  Future<void> _resolveMapProvider() async {
    if (_checkingMapProvider || !mounted) return;
    _checkingMapProvider = true;
    try {
      final resolver = ref.read(providerResolverProvider);
      final candidates = resolver.mapCandidates();
      final selected = resolver.selected(ServiceCategory.tiles);
      if (candidates.isEmpty) {
        if (mounted) {
          setState(() {
            _activeTilesProvider = selected;
            _mapProviderUnavailable = true;
          });
        }
        return;
      }

      final ordered = <ServiceProvider>[candidates.first];
      if (resolver.settings.autoFallback && _activeTilesProvider != null) {
        ordered.add(_activeTilesProvider!);
      }
      ordered.addAll(candidates.skip(1));
      final seen = <String>{};
      ServiceProvider? healthy;
      for (final provider in ordered) {
        final key = '${provider.id}|${ProviderResolver.normalize(resolver.urlOf(provider))}';
        if (!seen.add(key)) continue;
        if (await _mapHealthCheck.isHealthy(provider, resolver)) {
          healthy = provider;
          break;
        }
      }

      if (!mounted) return;
      final next = healthy ?? selected;
      final changed = _activeTilesProvider?.id != next.id ||
          ProviderResolver.normalize(resolver.urlOf(_activeTilesProvider ?? selected)) != ProviderResolver.normalize(resolver.urlOf(next)) ||
          _mapProviderUnavailable != (healthy == null);
      if (changed) {
        setState(() {
          _activeTilesProvider = next;
          _mapProviderUnavailable = healthy == null;
        });
      }
    } finally {
      _checkingMapProvider = false;
    }
  }

  void _scheduleStyleRetry() {
    _styleRetryTimer?.cancel();
    _styleRetryTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) _retryStyleProvider();
    });
  }

  void _scheduleLoadedStyleCheck() {
    _styleRetryTimer?.cancel();
    _styleRetryTimer = Timer(const Duration(seconds: 3), () async {
      if (!mounted || _checkingMapProvider) return;
      final resolver = ref.read(providerResolverProvider);
      final provider = _activeTilesProvider ?? resolver.selected(ServiceCategory.tiles);
      final healthy = await _mapHealthCheck.isHealthy(provider, resolver);
      if (mounted && !healthy) _retryStyleProvider();
    });
  }

  void _retryStyleProvider() {
    if (!mounted) return;
    final resolver = ref.read(providerResolverProvider);
    final candidates = resolver.mapCandidates();
    if (candidates.isEmpty) return;
    final current = _activeTilesProvider ?? resolver.selected(ServiceCategory.tiles);
    final currentIndex = candidates.indexWhere((provider) => provider.id == current.id);
    final nextIndex = candidates.length > 1
        ? (currentIndex < 0 ? 0 : (currentIndex + 1) % candidates.length)
        : 0;
    setState(() {
      _activeTilesProvider = candidates[nextIndex];
      _mapProviderUnavailable = _styleRetryCount + 1 >= candidates.length;
      _styleRetryCount++;
      _style = '';
      _styleKey = '';
      _mapWidgetKey++;
    });
    _scheduleStyleRetry();
  }

  void _loadProviderDescriptor(String url, {required bool styleDocument}) {
    if (_providerDescriptorRequestedUrl == url &&
        _providerDescriptorIsStyle == styleDocument &&
        (_providerDescriptorDocument != null || _providerDescriptorLoading || _providerDescriptorFailedUrl == url)) return;
    _providerDescriptorRequestedUrl = url;
    _providerDescriptorDocument = null;
    _providerDescriptorLoading = true;
    _providerDescriptorFailedUrl = null;
    _providerDescriptorIsStyle = styleDocument;
    _styleDio.get<Object>(url, options: Options(responseType: ResponseType.json)).then((response) {
      Object? payload = response.data;
      if (payload is String) payload = jsonDecode(payload);
      if (payload is! Map) throw const FormatException('Descripteur cartographique invalide.');
      final document = Map<String, dynamic>.from(payload);
      if (styleDocument) {
        final version = document['version'];
        if (!(version == 8 || version == '8') || document['sources'] is! Map || document['layers'] is! List) {
          throw const FormatException('Le fournisseur ne renvoie pas un style MapLibre v8 valide.');
        }
      } else if (document['tiles'] is! List || (document['tiles'] as List).isEmpty) {
        throw const FormatException('Le fournisseur ne renvoie pas un document TileJSON valide.');
      }
      if (!mounted || _providerDescriptorRequestedUrl != url || _providerDescriptorIsStyle != styleDocument) return;
      setState(() {
        _providerDescriptorDocument = document;
        _providerDescriptorLoading = false;
        _styleKey = '';
      });
    }).catchError((Object error) {
      if (!mounted || _providerDescriptorRequestedUrl != url || _providerDescriptorIsStyle != styleDocument) return;
      setState(() {
        _providerDescriptorLoading = false;
        _providerDescriptorFailedUrl = url;
        _styleKey = '';
      });
    });
  }

  String _fallbackVectorTilesUrl(ProviderResolver resolver) {
    final providers = resolver.all(ServiceCategory.tiles);
    final preferred = providers.where((provider) => provider.id == 'openfreemap').toList();
    return ProviderResolver.normalize(resolver.urlOf(preferred.isNotEmpty ? preferred.first : providers.first));
  }

  String _buildStyle(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final config = ref.watch(appConfigProvider);
    final platform = MediaQuery.platformBrightnessOf(context);
    final brightness = widget.forceDark == null ? platform : (widget.forceDark! ? Brightness.dark : Brightness.light);
    final resolver = ref.watch(providerResolverProvider);
    final src = resolver.mapSource(provider: _activeTilesProvider ?? resolver.selected(ServiceCategory.tiles));
    var palette = MapPalette.forSettings(settings, brightness);
    if (widget.forceDark == true && settings.mapStyle == MapStyleChoice.contrast) palette = MapPalette.contrast;
    final key = [
      settings.mapStyle.name,
      settings.customRoadColor,
      settings.customBuildingColor,
      settings.customWaterColor,
      settings.customGreenColor,
      settings.showBuildings,
      settings.showPoi,
      settings.showTransit,
      settings.showCycleways,
      settings.showSatellite,
      settings.mapDensity,
      brightness.name,
      src.tilesUrl,
      src.glyphsUrl,
      src.styleUrl,
      src.schema,
      config.mapFont,
      config.tilesAttribution,
      widget.forceDark,
    ].join('|');
    if (key == _styleKey) return _style;
    if (src.styleUrl != null) {
      _loadProviderDescriptor(src.styleUrl!, styleDocument: true);
      final providerStyle = _providerDescriptorDocument;
      _style = providerStyle == null
          ? MapStyleBuilder.build(
              palette: palette,
              settings: settings,
              tilesUrl: _fallbackVectorTilesUrl(resolver),
              glyphsUrl: config.glyphsUrl,
              font: config.mapFont,
              attribution: config.tilesAttribution,
            )
          : MapStyleBuilder.buildFromProviderStyle(
              sourceStyle: providerStyle,
              baseUri: Uri.parse(src.styleUrl!),
              palette: palette,
              settings: settings,
              glyphsUrl: config.glyphsUrl,
              font: config.mapFont,
              attribution: config.tilesAttribution,
              fallbackTilesUrl: _fallbackVectorTilesUrl(resolver),
            );
      _styleKey = key;
      return _style;
    }

    var schema = src.schema == 'shortbread' ? MapVectorSchema.shortbread : MapVectorSchema.openMapTiles;
    if (src.schema == null && src.tilesUrl.isNotEmpty && !src.tilesUrl.contains('{z}')) {
      _loadProviderDescriptor(src.tilesUrl, styleDocument: false);
      final tileJson = _providerDescriptorDocument;
      if (tileJson != null) schema = MapStyleBuilder.schemaFromTileJson(tileJson);
    }
    _style = MapStyleBuilder.build(
      palette: palette,
      settings: settings,
      tilesUrl: src.tilesUrl,
      glyphsUrl: src.glyphsUrl.isEmpty ? config.glyphsUrl : src.glyphsUrl,
      font: config.mapFont,
      attribution: config.tilesAttribution,
      schema: schema,
    );
    _styleKey = key;
    return _style;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ProviderResolver>(providerResolverProvider, (previous, next) {
      if (previous == null || _mapProviderConfigurationKey(previous) == _mapProviderConfigurationKey(next)) return;
      _activeTilesProvider = null;
      _mapProviderUnavailable = false;
      _resolveMapProvider();
    });
    final resolver = ref.watch(providerResolverProvider);
    final effectiveSource = resolver.mapSource(provider: _activeTilesProvider ?? resolver.selected(ServiceCategory.tiles));
    final style = _buildStyle(context);
    final hasTiles = effectiveSource.available;
    final usingFallback = _activeTilesProvider != null &&
        _activeTilesProvider!.id != resolver.selected(ServiceCategory.tiles).id &&
        !_mapProviderUnavailable;
    final fix = ref.read(locationFixOnceProvider);
    final target = widget.initialTarget ?? fix ?? const GeoPoint(46.6, 2.4);
    final zoom = widget.initialTarget != null || fix != null ? widget.initialZoom : 5.2;
    final cs = Theme.of(context).colorScheme;

    return Stack(
      children: [
        ml.MapLibreMap(
          key: ValueKey<int>(_mapWidgetKey),
          styleString: style,
          initialCameraPosition: ml.CameraPosition(target: _ll(target), zoom: zoom),
          onMapCreated: (c) {
            _controller.attach(c);
            widget.onReady(_controller);
            _scheduleStyleRetry();
          },
          onStyleLoadedCallback: () {
            _styleRetryTimer?.cancel();
            _styleRetryCount = 0;
            _mapProviderUnavailable = false;
            _controller.setExternalSatelliteEnabled(false);
            _controller.reapply();
            _scheduleLoadedStyleCheck();
          },
          onMapClick: (math.Point<double> pt, ml.LatLng ll) async {
            if (widget.onPlaceTap != null) {
              final place = await _controller.placeAt(pt, tappedPoint: GeoPoint(ll.latitude, ll.longitude));
              if (place != null) {
                widget.onPlaceTap!(place);
                return;
              }
            }
            widget.onTap?.call(GeoPoint(ll.latitude, ll.longitude));
          },
          onMapLongClick: (math.Point<double> screenPoint, ml.LatLng ll) async {
            final tappedPoint = GeoPoint(ll.latitude, ll.longitude);
            if (widget.onPlaceTap != null) {
              final place = await _controller.placeAt(screenPoint, tappedPoint: tappedPoint);
              if (place != null) return;
            }
            widget.onLongPress?.call(tappedPoint);
          },
          onCameraIdle: widget.onCameraIdle,
          trackCameraPosition: true,
          compassEnabled: false,
          myLocationEnabled: false,
          rotateGesturesEnabled: widget.interactive && !widget.lockNorth,
          scrollGesturesEnabled: widget.interactive,
          zoomGesturesEnabled: widget.interactive,
          tiltGesturesEnabled: widget.interactive && !widget.lockNorth,
          minMaxZoomPreference: const ml.MinMaxZoomPreference(2, 20),
        ),
        if (_mapProviderUnavailable && hasTiles)
          Positioned(
            left: 16,
            right: 16,
            top: MediaQuery.paddingOf(context).top + 72,
            child: Material(
              color: cs.errorContainer,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.wifi_off_rounded, color: cs.onErrorContainer),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Aucun fournisseur cartographique ne répond. Vérifiez la connexion ou choisissez un autre service dans Réglages > Services.',
                        style: TextStyle(color: cs.onErrorContainer, fontSize: 12),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Réessayer',
                      onPressed: _resolveMapProvider,
                      icon: Icon(Icons.refresh_rounded, color: cs.onErrorContainer),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (usingFallback)
          Positioned(
            left: 16,
            right: 16,
            top: MediaQuery.paddingOf(context).top + 72,
            child: Material(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    Icon(Icons.swap_horiz_rounded, color: cs.onSurface),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Le fournisseur principal est indisponible. Strasse utilise temporairement ${_activeTilesProvider!.name}.',
                        style: TextStyle(color: cs.onSurface, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (!hasTiles)
          Positioned(
            left: 16,
            right: 16,
            top: MediaQuery.paddingOf(context).top + 72,
            child: Material(
              color: cs.errorContainer,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(Icons.map_outlined, color: cs.onErrorContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Aucun serveur de cartes n\'est configuré : la carte reste vide. Renseignez l\'adresse des tuiles dans Réglages > Services.',
                        style: TextStyle(color: cs.onErrorContainer, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
