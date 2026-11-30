import 'package:flutter/material.dart' hide Text;
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:strasse/app/theme/app_theme.dart';
import 'package:strasse/core/i18n/translator.dart';
import 'package:strasse/domain/domain.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Adresse à ouvrir pour réserver, selon le fournisseur choisi dans Réglages > Services > Réservations.
/// Retourne null quand rien d'exploitable n'existe (on ne fabrique jamais de lien de réservation direct).
String? bookingUrlFor(Poi poi, String adapter) {
  final location = poi.place.address?.split(',').last.trim();
  final name = [poi.place.name, if (location != null && location.isNotEmpty) location]
      .join(' ');
  final restaurantQuery = Uri.encodeQueryComponent('restaurant $name réservation table');
  final hotelQuery = Uri.encodeQueryComponent('hôtel $name réservation disponibilités');

  switch (adapter) {
    case 'link-booking':
      if (poi.kind == PoiKind.hotel) {
        return 'https://www.booking.com/searchresults.html?ss=$hotelQuery';
      }
      return poi.bookingTarget ??
          'https://www.google.com/search?q=$restaurantQuery';
    case 'link-thefork':
      return poi.bookingTarget ??
          'https://www.google.com/search?q=$restaurantQuery+site%3Athefork.fr';
    case 'link-search':
      if (poi.bookingTarget != null) return poi.bookingTarget;
      return poi.kind == PoiKind.hotel
          ? 'https://www.booking.com/searchresults.html?ss=$hotelQuery'
          : 'https://www.google.com/search?q=$restaurantQuery';
    case 'link-official':
    default:
      return poi.bookingTarget ??
          (poi.kind == PoiKind.hotel
              ? 'https://www.booking.com/searchresults.html?ss=$hotelQuery'
              : 'https://www.google.com/search?q=$restaurantQuery');
  }
}

/// Navigateur intégré pour la réservation. HTTPS uniquement. Strasse ne lit rien de la page et ne confirme
/// aucune disponibilité : la réservation est faite sur le site de l'établissement ou du service.
class BookingPage extends StatefulWidget {
  const BookingPage({super.key, required this.title, required this.url});
  final String title;
  final String url;

  @override
  State<BookingPage> createState() => _BookingPageState();
}

class _BookingPageState extends State<BookingPage> {
  late final WebViewController _controller;
  int _progress = 0;
  String? _blocked;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    final uri = Uri.parse(widget.url);
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) {
          if (mounted) setState(() { _progress = 0; _loadError = null; });
        },
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        onPageFinished: (_) {
          if (mounted) setState(() => _progress = 100);
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && mounted) {
            setState(() => _loadError = error.description);
          }
        },
        onNavigationRequest: (req) {
          if (!req.url.startsWith('https://')) {
            setState(() => _blocked = 'Lien non sécurisé bloqué : ${req.url}');
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ));
    if (uri.scheme == 'https') {
      _controller.loadRequest(uri);
    } else {
      _blocked = 'Seules les adresses HTTPS sont ouvertes dans l\'application.';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: tr('Ouvrir dans le navigateur'), icon: const Icon(Icons.open_in_new_rounded), onPressed: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication)),
        ],
        bottom: _progress < 100 ? PreferredSize(preferredSize: const Size.fromHeight(3), child: LinearProgressIndicator(value: _progress / 100)) : null,
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: context.cs.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(_blocked ?? 'Site externe : Strasse ne vérifie ni la disponibilité ni le prix. La réservation est confirmée par le site.', style: context.tt.bodySmall),
          ),
          if (_loadError != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Le site ne peut pas être affiché dans le navigateur intégré.'),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: const Text('Ouvrir dans le navigateur'),
                  ),
                  TextButton.icon(
                    onPressed: () => _controller.loadRequest(Uri.parse(widget.url)),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Réessayer'),
                  ),
                ],
              ),
            )
          else
            Expanded(child: WebViewWidget(controller: _controller)),
        ],
      ),
    );
  }
}
