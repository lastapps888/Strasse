import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:strasse/core/config/app_config.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// KartaView et Mapillary : recherche des images et séquences côté Flutter (Dio).
/// La WebView n'effectue plus de requêtes vers les API géographiques.
class MapillaryViewerPage extends ConsumerStatefulWidget {
  const MapillaryViewerPage({super.key, required this.place, this.embedded = false});

  final Place place;
  final bool embedded;

  @override
  ConsumerState<MapillaryViewerPage> createState() => _MapillaryViewerPageState();
}

class _MapillaryViewerPageState extends ConsumerState<MapillaryViewerPage> {
  late final WebViewController _controller;
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 12),
    sendTimeout: const Duration(seconds: 5),
    headers: {'Accept': 'application/json', 'User-Agent': AppConfig.fromEnvironment.userAgent},
  ));
  bool _loading = true;
  bool _usingKartaView = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _usingKartaView = ref.read(appConfigProvider).mapillaryAccessToken.trim().isEmpty;

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('StreetViewerStatus', onMessageReceived: (message) {
        if (!mounted) return;
        final status = message.message;
        if (status == 'ready') {
          setState(() {
            _loading = false;
            _error = null;
          });
        } else if (status == 'no_images' || status.startsWith('error:')) {
          if (!_usingKartaView) {
            _loadKartaView();
          } else {
            setState(() {
              _loading = false;
              _error = status == 'no_images'
                  ? 'Aucune image publique KartaView n’a été trouvée près de ce point.'
                  : status.substring(6).trim().isEmpty
                      ? 'Le visualiseur KartaView n’a pas pu charger les images.'
                      : status.substring(6).trim();
            });
          }
        }
      })
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) {
          if (mounted) {
            setState(() {
              _loading = true;
              _error = null;
            });
          }
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) {
            if (!_usingKartaView) {
              _loadKartaView();
            } else {
              setState(() {
                _loading = false;
                _error = error.description;
              });
            }
          }
        },
      ));
    _loadStreetView();
  }

  Uri get _browserUri {
    final lat = widget.place.point.lat.toStringAsFixed(7);
    final lon = widget.place.point.lon.toStringAsFixed(7);
    if (_usingKartaView) {
      return Uri.parse('https://kartaview.org/map/@' + lat + ',' + lon + ',15z');
    }
    return Uri.parse('https://www.mapillary.com/app/?lat=' + lat + '&lng=' + lon + '&z=17');
  }

  @override
  void dispose() {
    _dio.close(force: true);
    super.dispose();
  }

  Future<void> _loadStreetView() async {
    final token = ref.read(appConfigProvider).mapillaryAccessToken.trim();
    if (token.isNotEmpty) {
      try {
        final lat = widget.place.point.lat;
        final lon = widget.place.point.lon;
        final response = await _dio.get<Object>(
          'https://graph.mapillary.com/images',
          queryParameters: {
            'lat': lat,
            'lng': lon,
            'radius': 50,
            'limit': 20,
            'fields': 'id',
          },
          options: Options(headers: {'Authorization': 'OAuth $token'}),
        );
        final payload = response.data;
        final values = payload is Map ? payload['data'] : null;
        final imageId = values is List && values.isNotEmpty && values.first is Map ? (values.first as Map)['id']?.toString() : null;
        if (imageId != null && imageId.isNotEmpty && mounted) {
          _usingKartaView = false;
          await _controller.loadHtmlString(_mapillaryHtml(token, imageId), baseUrl: 'https://www.mapillary.com/');
          return;
        }
      } catch (_) {
        // Le fournisseur KartaView prend le relais sans interrompre l'affichage.
      }
    }
    await _loadKartaView();
  }

  List<Map<String, dynamic>> _extractPhotos(Object? payload) {
    if (payload is! Map) return const [];
    final result = payload['result'];
    final data = result is Map ? result['data'] : null;
    if (data is List) return [for (final item in data) if (item is Map) Map<String, dynamic>.from(item)];
    if (data is Map) return [Map<String, dynamic>.from(data)];
    // Certaines réponses directes de l'API KartaView exposent directement result comme liste.
    if (result is List) return [for (final item in result) if (item is Map) Map<String, dynamic>.from(item)];
    return const [];
  }

  String? _imageUrl(Map<String, dynamic> photo) {
    for (final key in const ['imageProcUrl', 'imageUrl', 'fileurlProc', 'fileurlLTh', 'fileurlTh', 'fileurl', 'fileUrl']) {
      final value = photo[key];
      if (value is String && value.startsWith('https://')) return value.replaceAll('[[sizeprefix]]', 'lth');
    }
    return null;
  }

  String? _sequenceId(Map<String, dynamic> photo) {
    final sequence = photo['sequence'];
    final value = photo['sequenceId'] ?? photo['sequence_id'] ??
        (sequence is Map ? (sequence['id'] ?? sequence['sequenceId']) : null);
    return value?.toString();
  }

  double _distance(Map<String, dynamic> photo) {
    final lat = double.tryParse('${photo['lat'] ?? photo['latitude']}');
    final lon = double.tryParse('${photo['lng'] ?? photo['longitude']}');
    if (lat == null || lon == null) return double.infinity;
    const radius = 6371000.0;
    final dLat = (lat - widget.place.point.lat) * math.pi / 180;
    final dLon = (lon - widget.place.point.lon) * math.pi / 180;
    final lat1 = widget.place.point.lat * math.pi / 180;
    final lat2 = lat * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
    return radius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  Future<Object?> _getNearby(double lat, double lon) async {
    final server = AppConfig.strasseServerUrl.replaceAll(RegExp(r'/+$'), '');
    try {
      final response = await _dio.get<Object>(
        '$server/v1/kartaview/nearby',
        queryParameters: {'lat': lat, 'lng': lon, 'radius': 500, 'zoomLevel': 18},
      );
      return response.data;
    } on DioException {
      // Appel natif direct en secours : Dio n'est pas soumis au CORS des WebView.
      final response = await _dio.get<Object>(
        'https://api.kartaview.org/2.0/photo/',
        queryParameters: {
          'lat': lat, 'lng': lon, 'radius': 500, 'zoomLevel': 18,
          'join': 'sequence', 'orderBy': 'id', 'orderDirection': 'desc',
        },
      );
      return response.data;
    }
  }

  Future<Object?> _getSequence(String id) async {
    final server = AppConfig.strasseServerUrl.replaceAll(RegExp(r'/+$'), '');
    try {
      final response = await _dio.get<Object>(
        '$server/v1/kartaview/sequences/${Uri.encodeComponent(id)}/photos',
        queryParameters: {'page': 1},
      );
      return response.data;
    } on DioException {
      final response = await _dio.get<Object>(
        'https://api.kartaview.org/2.0/photo/',
        queryParameters: {'sequenceId': id, 'page': 1, 'itemsPerPage': 150},
      );
      return response.data;
    }
  }

  Future<void> _loadKartaView() async {
    if (!mounted) return;
    setState(() {
      _usingKartaView = true;
      _loading = true;
      _error = null;
    });
    try {
      final lat = widget.place.point.lat;
      final lon = widget.place.point.lon;
      var photos = _extractPhotos(await _getNearby(lat, lon));
      photos.sort((a, b) => _distance(a).compareTo(_distance(b)));
      final sequences = <String>[];
      for (final photo in photos) {
        final id = _sequenceId(photo);
        if (id != null && id.isNotEmpty && !sequences.contains(id)) sequences.add(id);
      }
      if (sequences.isNotEmpty) {
        try {
          final sequencePhotos = _extractPhotos(await _getSequence(sequences.first));
          if (sequencePhotos.isNotEmpty) photos = sequencePhotos;
        } on DioException {
          // Les images proches restent affichables lorsque la requête de séquence échoue.
        }
      }
      photos = photos.where((photo) => _imageUrl(photo) != null).toList();
      if (photos.isEmpty) throw Exception('Aucune photo KartaView exploitable à proximité de ce point.');
      photos.sort((a, b) {
        final ai = num.tryParse('${a['sequenceIndex'] ?? a['sequence_index']}');
        final bi = num.tryParse('${b['sequenceIndex'] ?? b['sequence_index']}');
        if (ai != null && bi != null) return ai.compareTo(bi);
        return _distance(a).compareTo(_distance(b));
      });
      var nearest = 0;
      var nearestDistance = double.infinity;
      for (var i = 0; i < photos.length; i++) {
        final distance = _distance(photos[i]);
        if (distance < nearestDistance) {
          nearestDistance = distance;
          nearest = i;
        }
      }
      if (mounted) await _controller.loadHtmlString(_kartaViewHtml(photos, nearest), baseUrl: AppConfig.strasseServerUrl);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Impossible de charger KartaView : $error';
      });
    }
  }

  String _mapillaryHtml(String token, String imageId) {
    final tokenJson = jsonEncode(token);
    final idJson = jsonEncode(imageId);
    return '''
<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
<link rel="stylesheet" href="https://unpkg.com/mapillary-js@4.1.2/dist/mapillary.css">
<script src="https://unpkg.com/mapillary-js@4.1.2/dist/mapillary.js"></script>
<style>html,body,#mly{margin:0;width:100%;height:100%;overflow:hidden;background:#111;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}#status{position:absolute;z-index:5;top:12px;left:12px;right:12px;max-width:320px;margin:auto;padding:9px 14px;text-align:center;color:#fff;background:rgba(24,30,34,.78);border:1px solid rgba(255,255,255,.16);border-radius:18px;backdrop-filter:blur(18px);font-size:12px;box-shadow:0 3px 14px rgba(0,0,0,.2)}#controls{position:absolute;z-index:6;left:14px;bottom:16px;display:flex;gap:10px}#controls button{width:48px;height:48px;padding:0;border:1px solid rgba(255,255,255,.24);border-radius:50%;background:rgba(28,36,40,.78);color:#fff;font-size:26px;line-height:48px;box-shadow:0 3px 14px rgba(0,0,0,.28);backdrop-filter:blur(16px)}#credit{position:absolute;right:10px;bottom:9px;color:#fff;background:rgba(20,25,28,.58);padding:4px 8px;border-radius:10px;font:10px -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}</style>
</head><body><div id="mly"></div><div id="status">Chargement de l’image Mapillary…</div><div id="controls"><button onclick="move('Previous')" aria-label="Image précédente">‹</button><button onclick="move('Next')" aria-label="Image suivante">›</button></div>
<script>
(async function(){
 const token=$tokenJson,imageId=$idJson;
 const post=v=>{if(window.StreetViewerStatus)StreetViewerStatus.postMessage(v);};
 try{
  if(!window.mapillary||!mapillary.Viewer)throw new Error('MapillaryJS indisponible');
  const viewer=new mapillary.Viewer({accessToken:token,container:'mly',component:{sequence:{visible:true}}});
  await viewer.moveTo(imageId);
  document.getElementById('status').textContent='© Mapillary';post('ready');
  window.move=function(direction){viewer.moveDir(mapillary.NavigationDirection[direction]).catch(()=>{document.getElementById('status').textContent='Pas d’image supplémentaire dans cette direction.';});};
 }catch(e){post('error:'+(e.message||String(e)));}
})();
</script><div id="credit">© Mapillary contributors</div>
</body></html>
''';
  }

  String _kartaViewHtml(List<Map<String, dynamic>> photos, int initialIndex) {
    final data = jsonEncode([
      for (final photo in photos)
        {
          'url': _imageUrl(photo),
          'projection': photo['projection'] ?? '',
          'fieldOfView': photo['fieldOfView'] ?? 0,
          'date': photo['shotDate'] ?? photo['dateAdded'] ?? '',
          'heading': photo['heading'] ?? '',
        },
    ]);
    final index = initialIndex.clamp(0, photos.length - 1);
    return '''
<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
<link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/pannellum@2.5.6/build/pannellum.css">
<script src="https://cdn.jsdelivr.net/npm/pannellum@2.5.6/build/pannellum.js"></script>
<style>
html,body,#viewer{margin:0;width:100%;height:100%;overflow:hidden;background:#101416;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
#viewer{position:absolute;inset:0}#status{position:absolute;z-index:20;top:12px;left:12px;right:12px;width:max-content;max-width:calc(100% - 48px);margin:0 auto;text-align:center;color:#fff;background:rgba(24,30,34,.78);border:1px solid rgba(255,255,255,.16);border-radius:18px;padding:9px 14px;font-size:12px;backdrop-filter:blur(18px);box-shadow:0 3px 14px rgba(0,0,0,.22)}
#controls{position:absolute;z-index:30;left:14px;right:14px;bottom:16px;display:flex;justify-content:space-between;pointer-events:none}
#controls button{pointer-events:auto;width:48px;height:48px;padding:0;border:1px solid rgba(255,255,255,.24);border-radius:50%;background:rgba(28,36,40,.82);color:#fff;font-size:27px;line-height:48px;box-shadow:0 3px 14px rgba(0,0,0,.28);backdrop-filter:blur(16px)}
#credit{position:absolute;z-index:30;right:10px;bottom:10px;padding:4px 8px;background:rgba(20,25,28,.58);border-radius:10px;color:#fff;font:10px -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
</style></head><body>
<div id="viewer"></div><div id="status">Images KartaView</div>
<div id="controls"><button onclick="move(-1)" aria-label="Image précédente">‹</button><button onclick="move(1)" aria-label="Image suivante">›</button></div>
<div id="credit">© KartaView contributors · CC BY-SA 4.0</div>
<script>
(function(){
 const images=$data;let current=$index;let panorama=null;
 const post=v=>{if(window.StreetViewerStatus)StreetViewerStatus.postMessage(v);};
 function render(){
  const item=images[current];if(!item||!item.url){post('error:URL de photo KartaView manquante');return;}
  if(panorama){try{panorama.destroy();}catch(e){}panorama=null;}
  const spherical=String(item.projection).toUpperCase()==='SPHERE'||Number(item.fieldOfView)>=300;
  const root=document.getElementById('viewer');
  if(spherical&&window.pannellum){
   root.innerHTML='<div id="pano" style="position:absolute;inset:0"></div>';
   panorama=window.pannellum.viewer('pano',{type:'equirectangular',panorama:item.url,autoLoad:true,compass:true,showControls:false,showZoomCtrl:false,hfov:100});
   panorama.on('load',()=>post('ready'));panorama.on('error',()=>post('error:Photo panoramique KartaView indisponible'));
  }else{
   root.innerHTML='<img id="photo" alt="Photo de rue KartaView" style="width:100%;height:100%;object-fit:contain">';
   const photo=document.getElementById('photo');photo.onload=()=>post('ready');photo.onerror=()=>post('error:Photo KartaView indisponible');photo.src=item.url;
  }
  const heading=Number(item.heading);
  document.getElementById('status').textContent='KartaView · image '+(current+1)+'/'+images.length+' · '+(item.date||'date inconnue')+(Number.isFinite(heading)?' · cap '+Math.round(heading)+'°':'');
 }
 window.move=function(delta){current=(current+delta+images.length)%images.length;render();};render();
})();
</script></body></html>
''';
  }

  Future<void> _openInBrowser() async {
    final opened = await launchUrl(_browserUri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Impossible d’ouvrir la vue de rue dans le navigateur.')));
    }
  }

  void _expand() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MapillaryViewerPage(place: widget.place)));
  }

  Widget _content({required bool embedded}) => Stack(
        fit: StackFit.expand,
        children: [
          WebViewWidget(controller: _controller),
          if (_loading) const Align(alignment: Alignment.topCenter, child: LinearProgressIndicator()),
          if (embedded)
            Positioned(
              top: 8,
              right: 8,
              child: Material(
                color: Colors.black.withValues(alpha: 0.65),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: IconButton(
                  tooltip: 'Agrandir la vue immersive',
                  onPressed: _expand,
                  color: Colors.white,
                  icon: const Icon(Icons.fullscreen_rounded),
                ),
              ),
            ),
          if (_error != null)
            ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.streetview_rounded, size: 36),
                      Text(_error!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 12),
                      FilledButton.icon(onPressed: _loadStreetView, icon: const Icon(Icons.refresh_rounded), label: const Text('Réessayer')),
                      TextButton(onPressed: _openInBrowser, child: Text('Ouvrir ' + (_usingKartaView ? 'KartaView' : 'Mapillary') + ' dans le navigateur')),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(height: 280, width: double.infinity, child: _content(embedded: true)),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Images de rue'),
        actions: [IconButton(tooltip: 'Ouvrir dans le navigateur', onPressed: _openInBrowser, icon: const Icon(Icons.open_in_new_rounded))],
      ),
      body: _content(embedded: false),
    );
  }
}
