import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:panorama_image/panorama_image.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/core/config/app_config.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';

/// Visualiseur de prises de vue Mapillary/KartaView rendu entièrement par Flutter.
class MapillaryViewerPage extends ConsumerStatefulWidget {
  const MapillaryViewerPage({
    super.key,
    required this.place,
    this.embedded = false,
    this.targetPoint,
  });

  final Place place;
  final bool embedded;

  /// Centre réel de la carte. Il évolue lorsque l'utilisateur déplace la carte en mode partagé.
  final GeoPoint? targetPoint;

  @override
  ConsumerState<MapillaryViewerPage> createState() => _MapillaryViewerPageState();
}

class _MapillaryViewerPageState extends ConsumerState<MapillaryViewerPage> {
  late final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 6),
    receiveTimeout: const Duration(seconds: 18),
    sendTimeout: const Duration(seconds: 6),
    headers: {
      'Accept': 'application/json',
      'User-Agent': AppConfig.fromEnvironment.userAgent,
    },
  ));

  late final PanoramaController _panoramaController = PanoramaController(
    initialFOV: 92,
    minFOV: 40,
    maxFOV: 120,
  );
  String? _panoramaSignature;
  CancelToken? _requestToken;
  Timer? _targetDebounce;
  int _generation = 0;
  List<_StreetImage> _images = const [];
  int _imageIndex = 0;
  Uint8List? _imageBytes;
  bool _loading = true;
  bool _imageLoading = false;
  String? _error;
  final Map<int, Offset> _pointerDowns = {};
  DateTime? _lastTapAt;
  Offset? _lastTapPosition;

  GeoPoint get _target => widget.targetPoint ?? widget.place.point;

  @override
  void initState() {
    super.initState();
    _loadStreetView();
  }

  @override
  void didUpdateWidget(covariant MapillaryViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldTarget = oldWidget.targetPoint ?? oldWidget.place.point;
    final newTarget = widget.targetPoint ?? widget.place.point;
    if (_distanceBetween(oldTarget, newTarget) >= 3) {
      _targetDebounce?.cancel();
      _targetDebounce = Timer(const Duration(milliseconds: 450), _loadStreetView);
    }
  }

  @override
  void dispose() {
    _targetDebounce?.cancel();
    _requestToken?.cancel('Street View closed');
    _dio.close(force: true);
    _panoramaController.dispose();
    super.dispose();
  }

  Future<void> _loadStreetView() async {
    if (!mounted) return;
    _targetDebounce?.cancel();
    _requestToken?.cancel('Street View target changed');
    final token = _requestToken = CancelToken();
    final generation = ++_generation;
    final target = _target;
    setState(() {
      _loading = true;
      _imageLoading = false;
      _error = null;
    });

    final mapillaryToken = ref.read(appConfigProvider).mapillaryAccessToken.trim();
    var imageSet = _StreetImageSet.empty;

    if (mapillaryToken.isNotEmpty) {
      try {
        imageSet = await _loadMapillary(target, mapillaryToken, token);
      } catch (_) {
        imageSet = _StreetImageSet.empty;
      }
    }

    if (!mounted || token.isCancelled || generation != _generation) return;
    if (imageSet.images.isNotEmpty) {
      setState(() {
        _images = imageSet.images;
        _imageIndex = imageSet.initialIndex;
        _imageBytes = null;
      });
      if (await _loadCurrentImage(generation)) return;
    }

    if (!mounted || token.isCancelled || generation != _generation) return;
    setState(() {
      _loading = true;
      _imageLoading = false;
      _error = null;
    });
    try {
      imageSet = await _loadKartaView(target, token);
    } catch (_) {
      imageSet = _StreetImageSet.empty;
    }

    if (!mounted || token.isCancelled || generation != _generation) return;
    if (imageSet.images.isEmpty) {
      setState(() {
        _loading = false;
        _imageLoading = false;
        _error = 'Aucune image publique exploitable n’a été trouvée dans un rayon de 50 m.';
        _images = const [];
        _imageBytes = null;
      });
      return;
    }

    setState(() {
      _images = imageSet.images;
      _imageIndex = imageSet.initialIndex;
      _imageBytes = null;
      _error = null;
      _loading = false;
    });
    final loaded = await _loadCurrentImage(generation);
    if (!loaded && mounted && generation == _generation) {
      setState(() {
        _loading = false;
        _error = 'La photo Street View n’a pas pu être téléchargée.';
      });
    }
  }

  Future<_StreetImageSet> _loadMapillary(
    GeoPoint target,
    String accessToken,
    CancelToken cancelToken,
  ) async {
    const fields = 'id,thumb_1024_url,computed_geometry,geometry,compass_angle,computed_compass_angle,captured_at,camera_type,sequence';
    final response = await _dio.get<Object>(
      'https://graph.mapillary.com/images',
      queryParameters: {
        'lat': target.lat,
        'lng': target.lon,
        'radius': 50,
        'limit': 100,
        'fields': fields,
      },
      options: Options(headers: {'Authorization': 'OAuth $accessToken'}),
      cancelToken: cancelToken,
    );
    final payload = response.data;
    final values = payload is Map ? payload['data'] : null;
    if (values is! List) return _StreetImageSet.empty;

    final candidates = <_StreetImage>[];
    for (final value in values) {
      if (value is! Map) continue;
      final image = _mapillaryImage(Map<String, dynamic>.from(value));
      if (image == null) continue;
      if (_distanceBetween(target, GeoPoint(image.latitude, image.longitude)) <= 50.5) {
        candidates.add(image);
      }
    }
    if (candidates.isEmpty) return _StreetImageSet.empty;

    candidates.sort((a, b) => _imageScore(a, target).compareTo(_imageScore(b, target)));
    final nearest = candidates.first;
    final sequenceId = nearest.sequenceId;
    if (sequenceId == null || sequenceId.isEmpty) {
      return _StreetImageSet(candidates.take(20).toList(), 0);
    }

    try {
      final sequenceResponse = await _dio.get<Object>(
        'https://graph.mapillary.com/image_ids',
        queryParameters: {'sequence_id': sequenceId},
        options: Options(headers: {'Authorization': 'OAuth $accessToken'}),
        cancelToken: cancelToken,
      );
      final sequencePayload = sequenceResponse.data;
      final rawIds = sequencePayload is Map ? sequencePayload['data'] : null;
      if (rawIds is List && rawIds.isNotEmpty) {
        final ids = <String>[
          for (final item in rawIds)
            if (item is String && item.isNotEmpty) item
            else if (item is Map && item['id'] != null) item['id'].toString(),
        ];
        final currentIdIndex = ids.indexOf(nearest.id);
        if (ids.isNotEmpty && currentIdIndex >= 0) {
          final start = currentIdIndex > 10 ? currentIdIndex - 10 : 0;
          final end = currentIdIndex + 11 < ids.length ? currentIdIndex + 11 : ids.length;
          final windowIds = ids.sublist(start, end);
          final sequenceImages = await _loadMapillaryImageIds(
            windowIds,
            accessToken,
            target,
            cancelToken,
          );
          if (sequenceImages.isNotEmpty) {
            final index = sequenceImages.indexWhere((image) => image.id == nearest.id);
            if (index >= 0) return _StreetImageSet(sequenceImages, index);
          }
        }
      }
    } catch (_) {
      // La photo la plus proche reste affichable même si la séquence n'est pas accessible.
    }

    return _StreetImageSet(candidates.take(20).toList(), 0);
  }

  Future<List<_StreetImage>> _loadMapillaryImageIds(
    List<String> ids,
    String accessToken,
    GeoPoint target,
    CancelToken cancelToken,
  ) async {
    const fields = 'id,thumb_1024_url,computed_geometry,geometry,compass_angle,computed_compass_angle,captured_at,camera_type,sequence';
    final response = await _dio.get<Object>(
      'https://graph.mapillary.com/images',
      queryParameters: {
        'image_ids': ids.join(','),
        'fields': fields,
        'limit': ids.length,
      },
      options: Options(headers: {'Authorization': 'OAuth $accessToken'}),
      cancelToken: cancelToken,
    );
    final payload = response.data;
    final raw = payload is Map ? payload['data'] : null;
    if (raw is! List) return const [];
    final byId = <String, _StreetImage>{};
    for (final item in raw) {
      if (item is! Map) continue;
      final image = _mapillaryImage(Map<String, dynamic>.from(item));
      if (image != null) byId[image.id] = image;
    }
    final result = <_StreetImage>[];
    for (final id in ids) {
      final image = byId[id];
      if (image != null) result.add(image);
    }
    return result;
  }

  _StreetImage? _mapillaryImage(Map<String, dynamic> item) {
    final id = item['id']?.toString();
    final url = item['thumb_1024_url']?.toString();
    if (id == null || id.isEmpty || url == null || !url.startsWith('https://')) return null;
    final computed = item['computed_geometry'];
    final geometry = item['geometry'];
    final coordinates = computed is Map
        ? computed['coordinates']
        : (geometry is Map ? geometry['coordinates'] : null);
    if (coordinates is! List || coordinates.length < 2 ||
        coordinates[0] is! num || coordinates[1] is! num) return null;
    final longitude = (coordinates[0] as num).toDouble();
    final latitude = (coordinates[1] as num).toDouble();
    if (!_validCoordinates(latitude, longitude)) return null;
    final headingValue = _number(item['computed_compass_angle'] ?? item['compass_angle']);
    final heading = headingValue.isFinite ? headingValue : 0.0;
    final captured = _number(item['captured_at']);
    final sequence = item['sequence'];
    final sequenceId = sequence is Map ? sequence['id']?.toString() : sequence?.toString();
    final cameraType = item['camera_type']?.toString().toLowerCase() ?? '';
    return _StreetImage(
      id: id,
      url: url,
      latitude: latitude,
      longitude: longitude,
      heading: heading,
      date: captured.isFinite
          ? DateTime.fromMillisecondsSinceEpoch(captured.round(), isUtc: true)
          : null,
      sequenceId: sequenceId,
      spherical: cameraType == 'equirectangular' || cameraType == 'spherical',
      provider: StreetImageProvider.mapillary,
    );
  }

  Future<_StreetImageSet> _loadKartaView(GeoPoint target, CancelToken token) async {
    final nearby = _extractKartaPhotos(await _getKartaViewNearby(target, token));
    if (nearby.isEmpty) return _StreetImageSet.empty;
    final nearbyImages = <_StreetImage>[];
    for (final photo in nearby) {
      final image = _kartaImage(photo);
      if (image == null) continue;
      if (_distanceBetween(target, GeoPoint(image.latitude, image.longitude)) <= 50.5) {
        nearbyImages.add(image);
      }
    }
    if (nearbyImages.isEmpty) return _StreetImageSet.empty;
    nearbyImages.sort((a, b) => _imageScore(a, target).compareTo(_imageScore(b, target)));
    final nearest = nearbyImages.first;
    final sequenceId = nearest.sequenceId;
    if (sequenceId == null || sequenceId.isEmpty) {
      return _StreetImageSet(nearbyImages.take(20).toList(), 0);
    }

    try {
      final sequencePayload = await _getKartaViewSequence(sequenceId, token);
      final rawSequence = _extractKartaPhotos(sequencePayload);
      if (rawSequence.isNotEmpty) {
        final sequence = <_StreetImage>[];
        for (final photo in rawSequence) {
          final image = _kartaImage(photo);
          if (image != null) sequence.add(image);
        }
        sequence.sort((a, b) {
          final ai = a.sequenceIndex ?? 0;
          final bi = b.sequenceIndex ?? 0;
          return ai.compareTo(bi);
        });
        if (sequence.isNotEmpty) {
          var nearestIndex = 0;
          var nearestDistance = double.infinity;
          for (var index = 0; index < sequence.length; index++) {
            final image = sequence[index];
            final distance = _distanceBetween(target, GeoPoint(image.latitude, image.longitude));
            if (distance < nearestDistance) {
              nearestDistance = distance;
              nearestIndex = index;
            }
          }
          if (nearestDistance <= 50.5) return _StreetImageSet(sequence, nearestIndex);
        }
      }
    } catch (_) {
      // Les photos trouvées autour du point restent utilisables.
    }
    return _StreetImageSet(nearbyImages.take(20).toList(), 0);
  }

  Future<Object?> _getKartaViewNearby(GeoPoint target, CancelToken token) async {
    final server = AppConfig.strasseServerUrl.replaceAll(RegExp(r'/+$'), '');
    try {
      final response = await _dio.get<Object>(
        '$server/v1/kartaview/nearby',
        queryParameters: {
          'lat': target.lat,
          'lng': target.lon,
          'radius': 50,
          'zoomLevel': 18,
        },
        cancelToken: token,
      );
      return response.data;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || error.response?.statusCode == 429) rethrow;
      final response = await _dio.get<Object>(
        'https://api.kartaview.org/2.0/photo/',
        queryParameters: {
          'lat': target.lat,
          'lng': target.lon,
          'radius': 50,
          'zoomLevel': 18,
          'join': 'sequence',
          'orderBy': 'id',
          'orderDirection': 'desc',
        },
        cancelToken: token,
      );
      return response.data;
    }
  }

  Future<Object?> _getKartaViewSequence(String id, CancelToken token) async {
    final server = AppConfig.strasseServerUrl.replaceAll(RegExp(r'/+$'), '');
    try {
      final response = await _dio.get<Object>(
        '$server/v1/kartaview/sequences/' + Uri.encodeComponent(id) + '/photos',
        queryParameters: {'page': 1},
        cancelToken: token,
      );
      return response.data;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error) || error.response?.statusCode == 429) rethrow;
      final response = await _dio.get<Object>(
        'https://api.kartaview.org/2.0/photo/',
        queryParameters: {'sequenceId': id, 'page': 1, 'itemsPerPage': 150},
        cancelToken: token,
      );
      return response.data;
    }
  }

  List<Map<String, dynamic>> _extractKartaPhotos(Object? payload) {
    if (payload is! Map) return const [];
    final result = payload['result'];
    final data = result is Map ? result['data'] : null;
    if (data is List) {
      return [for (final item in data) if (item is Map) Map<String, dynamic>.from(item)];
    }
    if (data is Map) return [Map<String, dynamic>.from(data)];
    if (result is List) {
      return [for (final item in result) if (item is Map) Map<String, dynamic>.from(item)];
    }
    return const [];
  }

  _StreetImage? _kartaImage(Map<String, dynamic> photo) {
    final url = _kartaImageUrl(photo);
    final latitude = _number(photo['lat'] ?? photo['latitude']);
    final longitude = _number(photo['lng'] ?? photo['longitude']);
    if (url == null || !latitude.isFinite || !longitude.isFinite ||
        !_validCoordinates(latitude, longitude)) return null;
    final projection = photo['projection']?.toString().toUpperCase() ?? '';
    final fieldOfView = _number(photo['fieldOfView']);
    final fov = fieldOfView.isFinite ? fieldOfView : 0.0;
    final sequenceIndexValue = _number(photo['sequenceIndex'] ?? photo['sequence_index']);
    final sequenceIndex = sequenceIndexValue.isFinite ? sequenceIndexValue.round() : null;
    final sequence = photo['sequence'];
    final sequenceDate = sequence is Map ? sequence['dateAdded'] : null;
    final dateText = (photo['shotDate'] ?? photo['dateAdded'] ?? sequenceDate)?.toString();
    final date = dateText == null ? null : DateTime.tryParse(dateText);
    final headingValue = _number(photo['heading'] ?? photo['projectionYaw']);
    final heading = headingValue.isFinite ? headingValue : 0.0;
    return _StreetImage(
      id: photo['id']?.toString() ?? latitude.toStringAsFixed(7) + ':' + longitude.toStringAsFixed(7),
      url: url,
      latitude: latitude,
      longitude: longitude,
      heading: heading,
      date: date,
      sequenceId: _kartaSequenceId(photo),
      sequenceIndex: sequenceIndex,
      spherical: projection == 'SPHERE' || fov >= 300,
      provider: StreetImageProvider.kartaview,
    );
  }

  String? _kartaImageUrl(Map<String, dynamic> photo) {
    for (final key in const [
      'imageProcUrl',
      'imageUrl',
      'fileurlProc',
      'fileurlLTh',
      'fileurlTh',
      'fileurl',
      'fileUrl',
    ]) {
      final value = photo[key];
      if (value is String && value.startsWith('https://')) {
        return value.replaceAll('[[sizeprefix]]', 'lth');
      }
    }
    return null;
  }

  String? _kartaSequenceId(Map<String, dynamic> photo) {
    final sequence = photo['sequence'];
    final value = photo['sequenceId'] ??
        photo['sequence_id'] ??
        (sequence is Map ? sequence['id'] ?? sequence['sequenceId'] : null);
    return value?.toString();
  }

  Future<bool> _loadCurrentImage(int generation) async {
    if (!mounted || _images.isEmpty || generation != _generation) return false;
    final token = _requestToken;
    if (token == null || token.isCancelled) return false;
    final image = _images[_imageIndex];
    setState(() {
      _imageLoading = true;
      _error = null;
    });
    try {
      final headers = <String, String>{};
      if (image.provider == StreetImageProvider.mapillary) {
        final accessToken = ref.read(appConfigProvider).mapillaryAccessToken.trim();
        final imageUri = Uri.tryParse(image.url);
        final isMapillaryHost = imageUri != null &&
            (imageUri.host == 'mapillary.com' || imageUri.host.endsWith('.mapillary.com'));
        if (accessToken.isNotEmpty && isMapillaryHost) {
          headers['Authorization'] = 'OAuth $accessToken';
        }
      }
      final response = await _dio.get<List<int>>(
        image.url,
        options: Options(
          responseType: ResponseType.bytes,
          headers: headers,
          followRedirects: true,
        ),
        cancelToken: token,
      );
      final data = response.data;
      if (data == null || data.isEmpty) throw const FormatException('Image vide');
      if (!mounted || token.isCancelled || generation != _generation) return false;
      setState(() {
        _imageBytes = Uint8List.fromList(data);
        _imageLoading = false;
        _loading = false;
        _error = null;
      });
      return true;
    } catch (error) {
      if (!mounted || token.isCancelled || generation != _generation) return false;
      setState(() {
        _imageLoading = false;
        _loading = false;
        _error = 'Impossible de charger cette photo : $error';
      });
      return false;
    }
  }

  Future<void> _navigateSequence(int direction) async {
    if (_images.isEmpty || _imageLoading) return;
    final next = _imageIndex + direction;
    if (next < 0 || next >= _images.length) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Fin de cette séquence de prises de vue.')),
        );
      }
      return;
    }
    setState(() {
      _imageIndex = next;
      _imageBytes = null;
      _error = null;
    });
    final loaded = await _loadCurrentImage(_generation);
    if (!loaded && mounted) {
      setState(() => _error = 'La photo suivante de cette séquence est indisponible.');
    }
  }

  double _imageScore(_StreetImage image, GeoPoint target) {
    final distance = _distanceBetween(target, GeoPoint(image.latitude, image.longitude));
    final directionToTarget = _bearingBetween(
      GeoPoint(image.latitude, image.longitude),
      target,
    );
    final headingError = _angleDifference(image.heading, directionToTarget);
    return distance + headingError * 0.055;
  }

  static double _number(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? double.nan;
  }

  static bool _validCoordinates(double latitude, double longitude) =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;

  static double _distanceBetween(GeoPoint a, GeoPoint b) {
    const earthRadius = 6371000.0;
    final dLat = (b.lat - a.lat) * math.pi / 180;
    final dLon = (b.lon - a.lon) * math.pi / 180;
    final lat1 = a.lat * math.pi / 180;
    final lat2 = b.lat * math.pi / 180;
    final value = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
    return earthRadius * 2 * math.atan2(math.sqrt(value), math.sqrt(1 - value));
  }

  static double _bearingBetween(GeoPoint from, GeoPoint to) {
    final lat1 = from.lat * math.pi / 180;
    final lat2 = to.lat * math.pi / 180;
    final dLon = (to.lon - from.lon) * math.pi / 180;
    final y = math.sin(dLon) * math.cos(lat2);
    final x = math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
    return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  }

  static double _angleDifference(double a, double b) {
    final difference = ((a - b) % 360).abs();
    return math.min(difference, 360 - difference).toDouble();
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointerDowns[event.pointer] = event.localPosition;
  }

  void _onPointerUp(PointerUpEvent event, double width) {
    final start = _pointerDowns.remove(event.pointer);
    if (start == null || (start - event.localPosition).distance > 18) return;
    final now = DateTime.now();
    final previousAt = _lastTapAt;
    final previousPosition = _lastTapPosition;
    if (previousAt != null &&
        previousPosition != null &&
        now.difference(previousAt) <= const Duration(milliseconds: 320) &&
        (event.localPosition - previousPosition).distance <= 72) {
      _lastTapAt = null;
      _lastTapPosition = null;
      if (!widget.embedded) {
        _navigateSequence(event.localPosition.dx < width / 2 ? -1 : 1);
      }
      return;
    }
    _lastTapAt = now;
    _lastTapPosition = event.localPosition;
  }

  void _expand() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => MapillaryViewerPage(
        place: widget.place,
        targetPoint: _target,
      ),
    ));
  }

  Widget _photoSurface() {
    final bytes = _imageBytes;
    final image = _images.isNotEmpty ? _images[_imageIndex] : null;
    if (bytes == null || image == null) {
      return const ColoredBox(
        color: Color(0xFF101416),
        child: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }
    if (image.spherical) {
      final targetKey = image.id + ':' + _target.lat.toStringAsFixed(5) + ':' + _target.lon.toStringAsFixed(5);
      if (_panoramaSignature != targetKey) {
        _panoramaSignature = targetKey;
        final targetBearing = _bearingBetween(GeoPoint(image.latitude, image.longitude), _target);
        final viewLongitude = ((targetBearing - image.heading) % 360 + 360) % 360;
        _panoramaController.updateView(longitude: viewLongitude, latitude: 0, fov: 92);
      }
      return PanoramaViewer(
        key: ValueKey<String>('panorama-' + image.id),
        controller: _panoramaController,
        image: MemoryImage(bytes),
        initialFOV: 92,
        minFOV: 40,
        maxFOV: 120,
      );
    }
    return InteractiveViewer(
      key: ValueKey<String>('photo-' + image.id),
      minScale: 1,
      maxScale: 3.2,
      boundaryMargin: const EdgeInsets.all(48),
      child: SizedBox.expand(
        child: Image.memory(
          bytes,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => const Center(
            child: Icon(Icons.broken_image_outlined, color: Colors.white70, size: 36),
          ),
        ),
      ),
    );
  }

  Widget _attribution(_StreetImage? image, {required bool compact}) {
    if (image == null) return const SizedBox.shrink();
    final credit = image.provider == StreetImageProvider.mapillary
        ? '© Mapillary contributors · CC BY-SA 4.0'
        : '© KartaView contributors · CC BY-SA 4.0';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.54),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 10, vertical: compact ? 4 : 6),
        child: Text(
          credit,
          style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontSize: compact ? 9 : 11),
        ),
      ),
    );
  }

  Widget _content({required bool embedded}) {
    final image = _images.isNotEmpty ? _images[_imageIndex] : null;
    return LayoutBuilder(
      builder: (context, constraints) => Listener(
        onPointerDown: _onPointerDown,
        onPointerUp: (event) => _onPointerUp(event, constraints.maxWidth),
        onPointerCancel: (event) => _pointerDowns.remove(event.pointer),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF101416)),
            if (_imageBytes != null) _photoSurface(),
            if (_loading && _imageBytes == null)
              const Center(child: CircularProgressIndicator(color: Colors.white)),
            if (_imageLoading)
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (embedded)
              Positioned(
                top: 7,
                right: 7,
                child: Material(
                  color: Colors.black.withValues(alpha: 0.62),
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: IconButton(
                    tooltip: 'Agrandir la vue immersive',
                    onPressed: _expand,
                    color: Colors.white,
                    icon: const Icon(Icons.fullscreen_rounded),
                  ),
                ),
              )
            else ...[
              Positioned(
                top: 8,
                left: 8,
                child: SafeArea(
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.62),
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: IconButton(
                      tooltip: 'Retour',
                      onPressed: () => Navigator.of(context).maybePop(),
                      color: Colors.white,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 12,
                bottom: 18,
                child: SafeArea(
                  child: _RoundPhotoControl(
                    icon: Icons.chevron_left_rounded,
                    tooltip: 'Photo précédente',
                    onPressed: () => _navigateSequence(-1),
                  ),
                ),
              ),
              Positioned(
                right: 12,
                bottom: 18,
                child: SafeArea(
                  child: _RoundPhotoControl(
                    icon: Icons.chevron_right_rounded,
                    tooltip: 'Photo suivante',
                    onPressed: () => _navigateSequence(1),
                  ),
                ),
              ),
            ],
            if (image != null)
              Positioned(
                left: embedded ? 8 : 68,
                right: embedded ? 8 : 68,
                bottom: embedded ? 8 : 24,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.54),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: embedded ? 7 : 10, vertical: embedded ? 4 : 6),
                          child: Text(
                            image.provider.label + ' · ' + (_imageIndex + 1).toString() + '/' + _images.length.toString() +
                                (image.date == null ? '' : ' · ' + _formatDate(image.date!)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white, fontSize: embedded ? 9 : 11),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    _attribution(image, compact: embedded),
                  ],
                ),
              ),
            if (_error != null)
              ColoredBox(
                color: const Color(0xEE101416),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.streetview_rounded, color: Colors.white, size: 36),
                        const SizedBox(height: 10),
                        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _loadStreetView,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Réessayer'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    return day + '/' + month + '/' + local.year.toString();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          height: 292,
          width: double.infinity,
          child: _content(embedded: true),
        ),
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xFF101416),
      body: SafeArea(
        child: SizedBox.expand(
          child: _content(embedded: false),
        ),
      ),
    );
  }
}

enum StreetImageProvider {
  mapillary('Mapillary'),
  kartaview('KartaView');

  const StreetImageProvider(this.label);
  final String label;
}

class _StreetImage {
  const _StreetImage({
    required this.id,
    required this.url,
    required this.latitude,
    required this.longitude,
    required this.heading,
    required this.date,
    required this.sequenceId,
    required this.provider,
    required this.spherical,
    this.sequenceIndex,
  });

  final String id;
  final String url;
  final double latitude;
  final double longitude;
  final double heading;
  final DateTime? date;
  final String? sequenceId;
  final int? sequenceIndex;
  final StreetImageProvider provider;
  final bool spherical;
}

class _StreetImageSet {
  const _StreetImageSet(this.images, this.initialIndex);
  static const empty = _StreetImageSet([], 0);

  final List<_StreetImage> images;
  final int initialIndex;
}

class _RoundPhotoControl extends StatelessWidget {
  const _RoundPhotoControl({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.62),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        color: Colors.white,
        icon: Icon(icon, size: 30),
      ),
    );
  }
}
