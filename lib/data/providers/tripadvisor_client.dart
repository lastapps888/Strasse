import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/domain/domain.dart';

class TripadvisorReview {
  const TripadvisorReview({
    required this.title,
    required this.text,
    required this.rating,
    this.author,
    this.publishedDate,
    this.travelDate,
    this.url,
    this.ownerResponse,
  });

  final String title;
  final String text;
  final double rating;
  final String? author;
  final String? publishedDate;
  final String? travelDate;
  final String? url;
  final String? ownerResponse;
}

class TripadvisorPlaceReviews {
  const TripadvisorPlaceReviews({
    required this.placeName,
    required this.rating,
    required this.reviewCount,
    required this.reviews,
    this.url,
  });

  final String placeName;
  final double? rating;
  final int reviewCount;
  final List<TripadvisorReview> reviews;
  final String? url;
}

/// Client du relais Tripadvisor Terra. La clé Terra reste exclusivement dans Cloudflare Worker.
class TripadvisorClient {
  TripadvisorClient({Dio? dio, String baseUrl = AppConfig.strasseServerUrl})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: baseUrl.replaceFirst(RegExp(r'/+$'), ''),
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 15),
              headers: const {'Accept': 'application/json'},
            ));

  final Dio _dio;

  static String? categoryFor(Place place) {
    final value = (place.category ?? '').toLowerCase();
    if (RegExp(r'restaurant|restauration|fast food|café|cafe|bar|brasserie|food').hasMatch(value)) {
      return 'RESTAURANT';
    }
    if (RegExp(r'hôtel|hotel|auberge|hébergement|hebergement|chambre d').hasMatch(value)) {
      return 'HOTEL';
    }
    if (RegExp(r'tourisme|touristique|attraction|musée|musee|monument|château|chateau|point de vue|site historique|lieu culturel').hasMatch(value)) {
      return 'ATTRACTION';
    }
    return null;
  }

  /// Terra renvoie les noms, titres et textes sous forme de traductions {language, primary, value}.
  /// On privilégie le français, puis la traduction primaire, puis la première valeur disponible.
  static String? _localizedValue(Object? raw) {
    if (raw is String) return raw;
    if (raw is! List) return null;
    final entries = raw.whereType<Map>().map((entry) => Map<String, dynamic>.from(entry)).toList();
    if (entries.isEmpty) return null;
    for (final entry in entries) {
      if (entry['language'] == 'fr' && entry['value'] is String) return entry['value'] as String;
    }
    for (final entry in entries) {
      if (entry['primary'] == true && entry['value'] is String) return entry['value'] as String;
    }
    for (final entry in entries) {
      if (entry['value'] is String) return entry['value'] as String;
    }
    return null;
  }

  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll('à', 'a')
      .replaceAll('â', 'a')
      .replaceAll('ä', 'a')
      .replaceAll('ç', 'c')
      .replaceAll('é', 'e')
      .replaceAll('è', 'e')
      .replaceAll('ê', 'e')
      .replaceAll('ë', 'e')
      .replaceAll('î', 'i')
      .replaceAll('ï', 'i')
      .replaceAll('ô', 'o')
      .replaceAll('ö', 'o')
      .replaceAll('ù', 'u')
      .replaceAll('û', 'u')
      .replaceAll('ü', 'u')
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool _sameName(String requested, String candidate) {
    final a = _normalize(requested);
    final b = _normalize(candidate);
    if (a.length < 4 || b.length < 4) return false;
    if (a == b) return true;
    if (a.length >= 8 && (a.startsWith('$b ') || b.startsWith('$a '))) return true;
    final wordsA = a.split(' ').where((word) => word.length > 2).toSet();
    final wordsB = b.split(' ').where((word) => word.length > 2).toSet();
    if (wordsA.isEmpty || wordsB.isEmpty) return false;
    final shared = wordsA.intersection(wordsB).length;
    return shared / wordsA.length >= 0.8 && shared / wordsB.length >= 0.8;
  }

  static double _distanceMeters(double lat1, double lon1, double lat2, double lon2) {
    const radius = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLon = (lon2 - lon1) * math.pi / 180;
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1 * math.pi / 180) * math.cos(lat2 * math.pi / 180) * math.pow(math.sin(dLon / 2), 2);
    return 2 * radius * math.asin(math.sqrt(a.clamp(0.0, 1.0)));
  }

  Future<TripadvisorPlaceReviews?> forPlace(Place place) async {
    final category = categoryFor(place);
    if (category == null || place.name.trim().length < 4) return null;

    try {
      final nearby = await _dio.get<Map<String, dynamic>>(
        '/v1/tripadvisor/nearby',
        queryParameters: {
          'lat': place.point.lat,
          'lon': place.point.lon,
          'radius': 0.5,
          'category': category,
          'locale': 'fr-FR',
          'size': 20,
        },
      );
      final rawLocations = nearby.data?['data'];
      if (rawLocations is! List) return null;

      Map<String, dynamic>? best;
      var bestDistance = double.infinity;
      for (final raw in rawLocations) {
        if (raw is! Map) continue;
        final location = Map<String, dynamic>.from(raw);
        final name = _localizedValue(location['names']);
        final id = location['id'] ?? location['location_id'];
        if (name == null || id == null || !_sameName(place.name, name)) continue;

        final distanceKm = (location['distance_kilometers'] as num?)?.toDouble();
        final coordinates = location['coordinates'];
        final latitude = coordinates is Map
            ? (coordinates['latitude'] as num?)?.toDouble()
            : (location['latitude'] as num?)?.toDouble();
        final longitude = coordinates is Map
            ? (coordinates['longitude'] as num?)?.toDouble()
            : (location['longitude'] as num?)?.toDouble();
        final distance = distanceKm != null
            ? distanceKm * 1000
            : (latitude != null && longitude != null
                ? _distanceMeters(place.point.lat, place.point.lon, latitude, longitude)
                : double.infinity);
        if (distance <= 350 && distance < bestDistance) {
          best = location;
          bestDistance = distance;
        }
      }
      if (best == null) return null;

      final locationId = '${best['location_id'] ?? best['id']}';
      final reviewResponse = await _dio.get<Map<String, dynamic>>(
        '/v1/tripadvisor/locations/${Uri.encodeComponent(locationId)}/reviews',
        queryParameters: {'language': 'fr', 'size': 5, 'page': 1},
      );
      final rawReviews = reviewResponse.data?['data'];
      final reviews = <TripadvisorReview>[];
      if (rawReviews is List) {
        for (final raw in rawReviews.take(5)) {
          if (raw is! Map) continue;
          final item = Map<String, dynamic>.from(raw);
          final text = _localizedValue(item['text'])?.trim() ?? '';
          final title = _localizedValue(item['title'])?.trim() ?? '';
          final rating = (item['rating'] as num?)?.toDouble();
          if (text.isEmpty || rating == null) continue;
          final user = item['user'];
          final owner = item['owner_response'];
          reviews.add(TripadvisorReview(
            title: title,
            text: text,
            rating: rating,
            author: user is Map
                ? (user['username'] ?? user['display_name'] ?? user['name']) as String?
                : null,
            publishedDate: item['publish_ts'] as String? ?? item['published_date'] as String?,
            travelDate: item['travel_date'] as String?,
            url: item['url'] as String?,
            ownerResponse: owner is Map ? _localizedValue(owner['text']) : null,
          ));
        }
      }

      final ratings = best['traveler_ratings'];
      final overall = ratings is Map ? ratings['overall'] : null;
      final bestName = _localizedValue(best['names']) ?? place.name;
      final bestRating = overall is Map ? (overall['rating'] as num?)?.toDouble() : null;
      final bestReviewCount = overall is Map ? (overall['count'] as num?)?.toInt() ?? 0 : 0;
      final urls = best['urls'];
      final tripadvisorUrl = urls is Map ? urls['tripadvisor'] : null;

      return TripadvisorPlaceReviews(
        placeName: bestName,
        rating: bestRating,
        reviewCount: bestReviewCount,
        reviews: reviews,
        url: tripadvisorUrl is String ? tripadvisorUrl : null,
      );
    } on DioException {
      return null;
    } catch (_) {
      return null;
    }
  }
}
