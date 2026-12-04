import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:strasse/core/config/app_config.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// MapillaryJS lorsque son jeton est configuré, KartaView public dans le cas contraire
/// ou lorsque Mapillary ne possède pas d'image pour le point demandé.
class MapillaryViewerPage extends ConsumerStatefulWidget {
  const MapillaryViewerPage({super.key, required this.place, this.embedded = false});

  final Place place;
  final bool embedded;

  @override
  ConsumerState<MapillaryViewerPage> createState() => _MapillaryViewerPageState();
}

class _MapillaryViewerPageState extends ConsumerState<MapillaryViewerPage> {
  late final Uri _browserUri;
  late final WebViewController _controller;
  bool _loading = true;
  bool _usingKartaView = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final lat = widget.place.point.lat.toStringAsFixed(7);
    final lon = widget.place.point.lon.toStringAsFixed(7);
    _browserUri = Uri.parse('https://kartaview.org/map/@' + lat + ',' + lon + ',15z');

    final token = ref.read(appConfigProvider).mapillaryAccessToken.trim();
    _usingKartaView = token.isEmpty;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'StreetViewerStatus',
        onMessageReceived: (message) {
          if (!mounted) return;
          final value = message.message;
          if (value == 'ready') {
            setState(() {
              _loading = false;
              _error = null;
            });
          } else if (value == 'no_images') {
            if (!_usingKartaView) {
              _loadKartaView();
            } else {
              setState(() {
                _loading = false;
                _error = 'Aucune image publique KartaView n’a été trouvée près de ce point.';
              });
            }
          } else if (value.startsWith('error:')) {
            if (!_usingKartaView) {
              _loadKartaView();
            } else {
              setState(() {
                _loading = false;
                _error = value.substring(6).trim().isEmpty
                    ? 'Le visualiseur KartaView n’a pas pu charger les images.'
                    : value.substring(6).trim();
              });
            }
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) {
              setState(() {
                _loading = true;
                _error = null;
              });
            }
          },
          onPageFinished: (_) {
            // Le chargement des images est asynchrone : le canal JS signale le vrai résultat.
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
        ),
      );

    if (_usingKartaView) {
      _controller.loadHtmlString(_kartaViewHtml(), baseUrl: AppConfig.strasseServerUrl);
    } else {
      _controller.loadHtmlString(_mapillaryHtml(token), baseUrl: 'https://www.mapillary.com/');
    }
  }

  void _loadKartaView() {
    if (!mounted) return;
    setState(() {
      _usingKartaView = true;
      _loading = true;
      _error = null;
    });
    _controller.loadHtmlString(_kartaViewHtml(), baseUrl: AppConfig.strasseServerUrl);
  }

  String _mapillaryHtml(String token) {
    final tokenJson = jsonEncode(token);
    final lat = widget.place.point.lat.toStringAsFixed(7);
    final lon = widget.place.point.lon.toStringAsFixed(7);
    return '''
<!doctype html>
<html lang="fr">
<head>
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
<meta charset="utf-8">
<link rel="stylesheet" href="https://unpkg.com/mapillary-js@4.1.2/dist/mapillary.css">
<style>
html,body,#mly{margin:0;width:100%;height:100%;overflow:hidden;background:#111;font-family:Arial,sans-serif}
#mly{position:absolute;inset:0}
#status{position:absolute;z-index:20;top:10px;left:10px;right:10px;text-align:center;color:#fff;background:#202124d9;border-radius:8px;padding:8px;font-size:13px}
#controls{position:absolute;z-index:30;left:10px;bottom:14px;display:flex;gap:8px}
#controls button{border:0;border-radius:24px;padding:10px 15px;background:#ffffffed;color:#151515;font-size:18px;font-weight:bold}
#credit{position:absolute;z-index:30;right:8px;bottom:10px;padding:4px 7px;background:#111b;color:#fff;font-size:11px}
#credit a{color:#fff}
</style>
<script src="https://unpkg.com/mapillary-js@4.1.2/dist/mapillary.js"></script>
</head>
<body>
<div id="mly"></div>
<div id="status">Recherche d’images Mapillary…</div>
<div id="controls"><button onclick="move('Previous')" aria-label="Image précédente">‹</button><button onclick="move('Next')" aria-label="Image suivante">›</button></div>
<div id="credit"><a href="https://www.mapillary.com/" target="_blank" rel="noopener">© Mapillary</a></div>
<script>
(function(){
  const token = $tokenJson;
  const lat = $lat;
  const lng = $lon;
  let viewer = null;
  const post = (value) => { if (window.StreetViewerStatus) StreetViewerStatus.postMessage(value); };
  window.onerror = function(message){ post('error:' + String(message || 'Erreur JavaScript Mapillary')); };
  window.move = function(direction){
    if (!viewer || !viewer.isNavigable) return;
    const nav = mapillary.NavigationDirection[direction];
    viewer.moveDir(nav).catch(function(){
      document.getElementById('status').textContent = 'Pas d’image supplémentaire dans cette direction.';
    });
  };
  async function start(){
    if (!window.mapillary || !mapillary.Viewer) throw new Error('La bibliothèque MapillaryJS ne s’est pas chargée.');
    const url = new URL('https://graph.mapillary.com/images');
    const padLat = 0.00055;
    const padLng = padLat / Math.max(0.2, Math.cos(lat * Math.PI / 180));
    url.searchParams.set('bbox', [lng - padLng, lat - padLat, lng + padLng, lat + padLat].join(','));
    url.searchParams.set('limit', '20');
    url.searchParams.set('fields', 'id');
    const response = await fetch(url.toString(), {headers:{Authorization:'OAuth ' + token}});
    if (!response.ok) throw new Error('Mapillary API : HTTP ' + response.status);
    const payload = await response.json();
    const image = Array.isArray(payload.data) ? payload.data[0] : null;
    if (!image || !image.id) {
      document.getElementById('status').textContent = 'Aucune image Mapillary : recherche sur KartaView…';
      post('no_images');
      return;
    }
    viewer = new mapillary.Viewer({
      accessToken:token,
      container:'mly',
      component:{sequence:{visible:true}},
    });
    await viewer.moveTo(String(image.id));
    document.getElementById('status').textContent = '© Mapillary';
    post('ready');
  }
  start().catch(function(error){
    document.getElementById('status').textContent = 'Mapillary indisponible : recherche sur KartaView…';
    post('error:' + (error && error.message ? error.message : String(error)));
  });
})();
</script>
</body>
</html>
''';
  }

  String _kartaViewHtml() {
    final apiBaseJson = jsonEncode(AppConfig.strasseServerUrl);
    final lat = widget.place.point.lat.toStringAsFixed(7);
    final lon = widget.place.point.lon.toStringAsFixed(7);
    return '''
<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
<link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/pannellum@2.5.6/build/pannellum.css">
<script src="https://cdn.jsdelivr.net/npm/pannellum@2.5.6/build/pannellum.js"></script>
<style>
html,body,#viewer{margin:0;width:100%;height:100%;overflow:hidden;background:#111;font-family:Arial,sans-serif}
#viewer{position:absolute;inset:0}
#status{position:absolute;z-index:20;top:10px;left:10px;right:10px;text-align:center;color:#fff;background:#202124d9;border-radius:8px;padding:8px;font-size:12px}
#controls{position:absolute;z-index:30;left:10px;right:10px;bottom:14px;display:flex;justify-content:space-between;align-items:center;gap:8px;pointer-events:none}
#controls button{pointer-events:auto;border:0;border-radius:24px;padding:10px 18px;background:#ffffffed;color:#151515;font-size:18px;font-weight:bold}
#credit{position:absolute;z-index:30;right:8px;bottom:10px;padding:4px 7px;background:#111b;color:#fff;font-size:10px}
#credit a{color:#fff}
#flat{width:100%;height:100%;object-fit:contain;display:none}
</style>
</head>
<body>
<div id="viewer"><img id="flat" alt="Photo de rue KartaView"></div>
<div id="status">Recherche d’images de rue KartaView…</div>
<div id="controls">
  <button onclick="move(-1)" aria-label="Image précédente">‹</button>
  <button onclick="move(1)" aria-label="Image suivante">›</button>
</div>
<div id="credit"><a href="https://kartaview.org/terms" target="_blank" rel="noopener">© Grab and KartaView contributors · CC BY-SA 4.0</a></div>
<script>
(function(){
  const apiBase = $apiBaseJson;
  const lat = $lat;
  const lng = $lon;
  let images = [];
  let index = 0;
  let sphere = null;
  let photoLoadId = 0;
  const failedImages = new Set();
  const post = (value) => { if (window.StreetViewerStatus) StreetViewerStatus.postMessage(value); };
  const status = (message) => { document.getElementById('status').textContent = message; };

  async function getJson(path) {
    const proxyController = new AbortController();
    const proxyTimeout = setTimeout(() => proxyController.abort(), 9000);
    try {
      const response = await fetch(apiBase + path, {headers:{Accept:'application/json'}, signal:proxyController.signal});
      const payload = await response.json();
      if (response.ok && !payload.error) return payload;
    } catch (_) {
      // Si le relais Strasse ne répond pas, le même client essaie le point d'accès public KartaView.
    } finally {
      clearTimeout(proxyTimeout);
    }

    const direct = new URL('https://api.kartaview.org/2.0/photo/');
    const requested = new URL(path, 'https://strasse.invalid');
    if (requested.pathname === '/v1/kartaview/nearby') {
      direct.searchParams.set('lat', requested.searchParams.get('lat') || String(lat));
      direct.searchParams.set('lng', requested.searchParams.get('lng') || String(lng));
      direct.searchParams.set('radius', requested.searchParams.get('radius') || '500');
      direct.searchParams.set('zoomLevel', requested.searchParams.get('zoomLevel') || '18');
      direct.searchParams.set('join', 'sequence');
      direct.searchParams.set('orderBy', 'id');
      direct.searchParams.set('orderDirection', 'desc');
    } else {
      const parts = requested.pathname.split('/');
      const sequenceIndex = parts.indexOf('sequences');
      if (sequenceIndex < 0 || !parts[sequenceIndex + 1]) throw new Error('Requête KartaView non reconnue.');
      direct.searchParams.set('sequenceId', decodeURIComponent(parts[sequenceIndex + 1]));
      direct.searchParams.set('page', requested.searchParams.get('page') || '1');
      direct.searchParams.set('itemsPerPage', '150');
    }

    const directController = new AbortController();
    const directTimeout = setTimeout(() => directController.abort(), 12000);
    try {
      const response = await fetch(direct.toString(), {headers:{Accept:'application/json'}, signal:directController.signal});
      const payload = await response.json();
      if (!response.ok || payload.error) throw new Error(payload.error && payload.error.message ? payload.error.message : 'HTTP ' + response.status);
      return payload;
    } finally {
      clearTimeout(directTimeout);
    }
  }

  function asArray(value) {
    if (Array.isArray(value)) return value;
    if (value && typeof value === 'object') return [value];
    return [];
  }

  function distanceMeters(photo) {
    const photoLat = Number(photo && (photo.lat ?? photo.latitude));
    const photoLng = Number(photo && (photo.lng ?? photo.longitude));
    if (!Number.isFinite(photoLat) || !Number.isFinite(photoLng)) return Number.POSITIVE_INFINITY;
    const rad = value => value * Math.PI / 180;
    const dLat = rad(photoLat - lat);
    const dLng = rad(photoLng - lng);
    const value = Math.sin(dLat / 2) ** 2 +
      Math.cos(rad(lat)) * Math.cos(rad(photoLat)) * Math.sin(dLng / 2) ** 2;
    return 6371000 * 2 * Math.atan2(Math.sqrt(value), Math.sqrt(1 - value));
  }

  function sequenceIdOf(photo) {
    const sequence = photo && photo.sequence;
    const value = photo && (photo.sequenceId || photo.sequence_id ||
      (sequence && (sequence.id || sequence.sequenceId)));
    return value == null ? null : String(value);
  }

  function imageUrl(photo) {
    const candidates = [
      photo.imageProcUrl,
      photo.imageUrl,
      photo.fileurlProc,
      photo.fileurlLTh,
      photo.fileurlTh,
      photo.fileurl,
      photo.fileUrl,
    ];
    for (const candidate of candidates) {
      if (typeof candidate === 'string' && candidate.startsWith('https://')) {
        return candidate.replace('[[sizeprefix]]', 'lth');
      }
    }
    return null;
  }

  function setPhoto(next) {
    if (!images.length) return;
    index = (next + images.length) % images.length;
    const currentIndex = index;
    if (failedImages.has(currentIndex)) {
      const replacement = nextAvailablePhoto(currentIndex);
      if (replacement < 0) {
        post('error:Aucune image KartaView ne peut être chargée.');
        return;
      }
      index = replacement;
      return setPhoto(index);
    }

    const photo = images[index];
    const url = imageUrl(photo);
    if (!url) {
      failedImages.add(currentIndex);
      const replacement = nextAvailablePhoto(currentIndex);
      if (replacement >= 0) return setPhoto(replacement);
      post('error:Aucune image KartaView ne possède de lien exploitable.');
      return;
    }

    const loadId = ++photoLoadId;
    const ready = () => {
      if (loadId === photoLoadId) post('ready');
    };
    const failed = () => {
      if (loadId !== photoLoadId) return;
      failedImages.add(currentIndex);
      const replacement = nextAvailablePhoto(currentIndex);
      if (replacement >= 0) {
        status('Image indisponible, chargement de la suivante…');
        setPhoto(replacement);
      } else {
        status('Aucune image de cette séquence ne peut être chargée.');
        post('error:Aucune image de cette séquence ne peut être chargée.');
      }
    };

    const date = photo.shotDate || photo.dateAdded || 'date inconnue';
    const heading = Number(photo.heading);
    const suffix = Number.isFinite(heading) ? ' · cap ' + Math.round(heading) + '°' : '';
    status('KartaView · image ' + (index + 1) + '/' + images.length + ' · ' + date + suffix);

    const isSphere = String(photo.projection || '').toUpperCase() === 'SPHERE' ||
      Number(photo.fieldOfView) >= 300;
    if (isSphere && window.pannellum) {
      if (sphere) {
        try { sphere.destroy(); } catch (_) {}
        sphere = null;
      }
      document.getElementById('viewer').innerHTML = '<div id="pano" style="position:absolute;inset:0"></div><img id="flat" alt="Photo de rue KartaView" style="display:none">';
      sphere = window.pannellum.viewer('pano', {
        type:'equirectangular',
        panorama:url,
        autoLoad:true,
        compass:true,
        showZoomCtrl:true,
        hfov:100,
      });
      sphere.on('load', ready);
      sphere.on('error', failed);
    } else {
      if (sphere) {
        try { sphere.destroy(); } catch (_) {}
        sphere = null;
      }
      document.getElementById('viewer').innerHTML = '<img id="flat" alt="Photo de rue KartaView" style="width:100%;height:100%;object-fit:contain">';
      const image = document.getElementById('flat');
      image.onload = ready;
      image.onerror = failed;
      image.src = url;
    }
  }

  function nextAvailablePhoto(from) {
    for (let offset = 1; offset <= images.length; offset++) {
      const candidate = (from + offset) % images.length;
      if (!failedImages.has(candidate)) return candidate;
    }
    return -1;
  }

  window.move = function(delta) { setPhoto(index + delta); };

  async function start() {
    const nearbyPath = '/v1/kartaview/nearby?lat=' + encodeURIComponent(lat) +
      '&lng=' + encodeURIComponent(lng) + '&radius=500&zoomLevel=18';
    const nearby = await getJson(nearbyPath);
    const nearbyItems = asArray(nearby.result && nearby.result.data);
    nearbyItems.sort((a, b) => distanceMeters(a) - distanceMeters(b));
    const sequences = [];
    for (const item of nearbyItems) {
      const sequenceId = sequenceIdOf(item);
      if (sequenceId && !sequences.includes(sequenceId)) sequences.push(sequenceId);
    }
    if (!sequences.length && nearbyItems.some(imageUrl)) {
      images = nearbyItems.filter((photo) => imageUrl(photo));
    } else {
      if (!sequences.length) {
        post('no_images');
        status('Aucune image KartaView disponible à proximité.');
        return;
      }
      const sequencePath = '/v1/kartaview/sequences/' + encodeURIComponent(sequences[0]) + '/photos?page=1';
      const sequence = await getJson(sequencePath);
      images = asArray(sequence.result && sequence.result.data).filter((photo) => imageUrl(photo));
    }
    if (!images.length) {
      post('no_images');
      status('Aucune photo exploitable pour cette séquence.');
      return;
    }
    images.sort((a, b) => {
      const aIndex = Number(a.sequenceIndex ?? a.sequence_index);
      const bIndex = Number(b.sequenceIndex ?? b.sequence_index);
      if (Number.isFinite(aIndex) && Number.isFinite(bIndex)) return aIndex - bIndex;
      return distanceMeters(a) - distanceMeters(b);
    });
    let nearestIndex = 0;
    let nearestDistance = Number.POSITIVE_INFINITY;
    for (let i = 0; i < images.length; i++) {
      const distance = distanceMeters(images[i]);
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearestIndex = i;
      }
    }
    setPhoto(nearestIndex);
  }

  start().catch(function(error) {
    status('Impossible de charger KartaView : ' + (error && error.message ? error.message : String(error)));
    post('error:' + (error && error.message ? error.message : String(error)));
  });
})();
</script>
</body>
</html>
''';
  }

  Future<void> _openInBrowser() async {
    final opened = await launchUrl(_browserUri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Impossible d’ouvrir la vue de rue dans le navigateur.')),
      );
    }
  }

  void _expand() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MapillaryViewerPage(place: widget.place),
      ),
    );
  }

  Widget _content({required bool embedded}) {
    return Stack(
      fit: StackFit.expand,
      children: [
        WebViewWidget(controller: _controller),
        if (_loading)
          const Align(
            alignment: Alignment.topCenter,
            child: LinearProgressIndicator(),
          ),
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
                    FilledButton.icon(
                      onPressed: () {
                        if (_usingKartaView) {
                          _loadKartaView();
                        } else {
                          final token = ref.read(appConfigProvider).mapillaryAccessToken.trim();
                          setState(() {
                            _loading = true;
                            _error = null;
                          });
                          _controller.loadHtmlString(_mapillaryHtml(token), baseUrl: 'https://www.mapillary.com/');
                        }
                      },
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Réessayer'),
                    ),
                    TextButton(onPressed: _openInBrowser, child: const Text('Ouvrir KartaView dans le navigateur')),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          height: 260,
          width: double.infinity,
          child: _content(embedded: true),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Images de rue'),
        actions: [
          IconButton(
            tooltip: 'Ouvrir dans le navigateur',
            onPressed: _openInBrowser,
            icon: const Icon(Icons.open_in_new_rounded),
          ),
        ],
      ),
      body: _content(embedded: false),
    );
  }
}
