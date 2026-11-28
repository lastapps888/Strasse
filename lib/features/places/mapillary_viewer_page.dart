import 'package:flutter/material.dart';
import 'package:strasse/domain/domain.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Visualiseur Mapillary intégré à la fiche du lieu, avec un mode plein écran.
class MapillaryViewerPage extends StatefulWidget {
  const MapillaryViewerPage({super.key, required this.place, this.embedded = false});

  final Place place;
  final bool embedded;

  @override
  State<MapillaryViewerPage> createState() => _MapillaryViewerPageState();
}

class _MapillaryViewerPageState extends State<MapillaryViewerPage> {
  late final Uri _uri;
  late final WebViewController _controller;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _uri = Uri.https('www.mapillary.com', '/app/', {
      'lat': widget.place.point.lat.toStringAsFixed(7),
      'lng': widget.place.point.lon.toStringAsFixed(7),
      'z': '17',
    });
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() {
              _loading = true;
              _error = null;
            });
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true && mounted) {
              setState(() {
                _loading = false;
                _error = error.description;
              });
            }
          },
        ),
      )
      ..loadRequest(_uri);
  }

  Future<void> _openInBrowser() async {
    final opened = await launchUrl(_uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Impossible d’ouvrir Mapillary dans le navigateur.')),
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
                    const SizedBox(height: 12),
                    const Text('Les images de rue ne sont pas disponibles ici pour le moment.'),
                    const SizedBox(height: 6),
                    Text(_error!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () {
                        setState(() {
                          _loading = true;
                          _error = null;
                        });
                        _controller.reload();
                      },
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Réessayer'),
                    ),
                    TextButton(onPressed: _openInBrowser, child: const Text('Ouvrir Mapillary dans le navigateur')),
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
