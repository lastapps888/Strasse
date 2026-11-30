import 'package:dio/dio.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:strasse/core/storage/secure_store.dart';
import 'package:strasse/features/music/music_backend.dart';
import 'package:strasse/features/music/music_models.dart';
import 'package:strasse/features/music/spotify_backend.dart';
import 'package:url_launcher/url_launcher.dart';

class TidalBackend implements MusicBackend {
  TidalBackend({required this.clientId, required this.secure, Dio? dio, Dio? authDio})
      : _api = dio ??
            Dio(BaseOptions(
              baseUrl: 'https://openapi.tidal.com/v2',
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              headers: const {
                'Accept': 'application/vnd.api+json, application/vnd.tidal.v1+json',
              },
            )),
        _auth = authDio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              contentType: Headers.formUrlEncodedContentType,
            ));

  final String clientId;
  final SecureStore secure;
  final Dio _api;
  final Dio _auth;

  static const String redirectUri = 'strasse://tidal-callback';
  static const String scopes = 'user.read playlists.read search.read collection.read';
  static const String _accessKey = 'tidal.access';
  static const String _refreshKey = 'tidal.refresh';
  static const String _expiryKey = 'tidal.expiry';

  String? _access;
  String? _refresh;
  DateTime _expiry = DateTime.fromMillisecondsSinceEpoch(0);
  bool _loaded = false;

  @override
  MusicSource get source => MusicSource.tidal;

  @override
  MusicCapabilities get capabilities => const MusicCapabilities(
        playPause: false,
        skip: false,
        seek: false,
        volume: false,
        shuffle: false,
        repeat: false,
        search: true,
        browse: {CollectionKind.playlist},
      );

  @override
  bool get connected => _access != null || _refresh != null;

  @override
  Future<bool> isAvailable() async => clientId.trim().isNotEmpty;

  @override
  Future<String?> unavailableReason() async => clientId.trim().isEmpty
      ? 'Ajoutez le Client ID de votre application TIDAL dans Réglages > Services > TIDAL > Identifiants.'
      : null;

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    _access = await secure.readRaw(_accessKey);
    _refresh = await secure.readRaw(_refreshKey);
    final expiresAt = int.tryParse(await secure.readRaw(_expiryKey) ?? '');
    if (expiresAt != null) _expiry = DateTime.fromMillisecondsSinceEpoch(expiresAt);
  }

  Future<void> restore() async {
    await _load();
    if (_access != null && DateTime.now().isAfter(_expiry) && _refresh == null) {
      await disconnect();
    }
  }

  Future<void> _store(Map<String, dynamic> data) async {
    final access = data['access_token'];
    if (access is! String || access.isEmpty) {
      throw const MusicException('TIDAL n’a pas renvoyé de jeton d’accès.');
    }
    _access = access;
    final refresh = data['refresh_token'];
    if (refresh is String && refresh.isNotEmpty) _refresh = refresh;
    final seconds = (data['expires_in'] as num?)?.toInt() ?? 86400;
    _expiry = DateTime.now().add(Duration(seconds: seconds > 60 ? seconds - 30 : seconds));
    await secure.writeRaw(_accessKey, _access);
    await secure.writeRaw(_refreshKey, _refresh);
    await secure.writeRaw(_expiryKey, _expiry.millisecondsSinceEpoch.toString());
  }

  @override
  Future<bool> connect() async {
    if (clientId.trim().isEmpty) {
      throw MusicException((await unavailableReason())!);
    }
    final pkce = Pkce.generate();
    final state = Pkce.generate(length: 24).verifier;
    final authorizationUrl = Uri.https('login.tidal.com', '/authorize', {
      'response_type': 'code',
      'client_id': clientId.trim(),
      'redirect_uri': redirectUri,
      'scope': scopes,
      'code_challenge_method': 'S256',
      'code_challenge': pkce.challenge,
      'state': state,
    });

    String callback;
    try {
      callback = await FlutterWebAuth2.authenticate(
        url: authorizationUrl.toString(),
        callbackUrlScheme: 'strasse',
      );
    } catch (_) {
      throw const MusicException('Connexion TIDAL annulée ou impossible.');
    }

    final query = Uri.parse(callback).queryParameters;
    if (query['error'] != null) {
      throw MusicException(query['error_description']?.toString() ?? 'TIDAL a refusé la connexion.');
    }
    if (query['state'] != state || query['code'] == null) {
      throw const MusicException('Réponse de connexion TIDAL invalide.');
    }

    try {
      final response = await _auth.post<Map<String, dynamic>>(
        'https://auth.tidal.com/v1/oauth2/token',
        data: {
          'grant_type': 'authorization_code',
          'client_id': clientId.trim(),
          'code': query['code'],
          'redirect_uri': redirectUri,
          'code_verifier': pkce.verifier,
        },
      );
      await _store(response.data ?? const <String, dynamic>{});
    } on DioException catch (error) {
      throw MusicException(_authMessage(error));
    }
    return true;
  }

  String _authMessage(DioException error) {
    final body = error.response?.data;
    if (body is Map) {
      final description = body['error_description'] ?? body['message'];
      if (description is String && description.isNotEmpty) return 'TIDAL : $description';
    }
    return 'TIDAL n’a pas accepté la connexion. Vérifiez le Client ID et l’adresse de retour configurée.';
  }

  Future<String> _token() async {
    await _load();
    if (_access != null && DateTime.now().isBefore(_expiry)) return _access!;
    final refresh = _refresh;
    if (refresh == null) {
      throw const MusicException('Connectez-vous à TIDAL.', needsLogin: true);
    }
    try {
      final response = await _auth.post<Map<String, dynamic>>(
        'https://auth.tidal.com/v1/oauth2/token',
        data: {
          'grant_type': 'refresh_token',
          'refresh_token': refresh,
        },
      );
      await _store(response.data ?? const <String, dynamic>{});
      return _access!;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 400 || status == 401) {
        await disconnect();
        throw const MusicException('Session TIDAL expirée : reconnectez-vous.', needsLogin: true);
      }
      throw MusicException(_authMessage(error));
    }
  }

  @override
  Future<void> disconnect() async {
    _access = null;
    _refresh = null;
    _expiry = DateTime.fromMillisecondsSinceEpoch(0);
    await secure.writeRaw(_accessKey, null);
    await secure.writeRaw(_refreshKey, null);
    await secure.writeRaw(_expiryKey, null);
  }

  Future<Map<String, dynamic>> _get(String path, {Map<String, dynamic>? query}) async {
    try {
      final response = await _api.get<Object>(
        path,
        queryParameters: {'countryCode': 'FR', ...?query},
        options: Options(headers: {'Authorization': 'Bearer ${await _token()}'}),
      );
      final data = response.data;
      if (data is Map) return Map<String, dynamic>.from(data);
      throw const MusicException('Réponse TIDAL invalide.');
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 401) {
        await disconnect();
        throw const MusicException('Session TIDAL expirée : reconnectez-vous.', needsLogin: true);
      }
      if (status == 403) {
        throw const MusicException('TIDAL refuse cet accès. Vérifiez les autorisations accordées à l’application.');
      }
      if (status == 429) {
        throw const MusicException('TIDAL limite temporairement les requêtes. Réessayez plus tard.');
      }
      if (error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        throw const MusicException('TIDAL est injoignable. Vérifiez votre connexion.');
      }
      throw MusicException('Erreur TIDAL (${status ?? 'réseau'}).');
    }
  }

  static Map<String, dynamic>? _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : null;

  static List<Map<String, dynamic>> _maps(Object? value) => value is List
      ? [for (final item in value) if (item is Map) Map<String, dynamic>.from(item)]
      : const [];

  static Map<String, dynamic> _attributes(Map<String, dynamic> resource) =>
      _map(resource['attributes']) ?? const <String, dynamic>{};

  static List<Map<String, dynamic>> _relationship(Map<String, dynamic> resource, String name) {
    final relationships = _map(resource['relationships']);
    final relation = relationships == null ? null : _map(relationships[name]);
    final data = relation == null ? null : relation['data'];
    return data is List
        ? _maps(data)
        : data is Map
            ? [Map<String, dynamic>.from(data)]
            : const [];
  }

  static String _resourceName(Map<String, dynamic> resource) {
    final attributes = _attributes(resource);
    return (attributes['title'] ?? attributes['name'] ?? '').toString();
  }

  static int _durationMs(Object? raw) {
    if (raw is num) {
      final value = raw.toInt();
      return value > 10000 ? value : value * 1000;
    }
    if (raw is! String) return 0;
    final match = RegExp(r'^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?$').firstMatch(raw);
    if (match == null) return 0;
    final hours = int.tryParse(match.group(1) ?? '0') ?? 0;
    final minutes = int.tryParse(match.group(2) ?? '0') ?? 0;
    final seconds = double.tryParse(match.group(3) ?? '0') ?? 0;
    return ((hours * 3600 + minutes * 60 + seconds) * 1000).round();
  }

  static String? _artworkUrl(Map<String, dynamic>? resource) {
    if (resource == null) return null;
    final attributes = _attributes(resource);
    final files = _maps(attributes['files']);
    for (final file in files) {
      final url = file['href'] ?? file['url'];
      if (url is String && url.startsWith('https://')) {
        return url.replaceAll('{width}', '640').replaceAll('{height}', '640');
      }
    }
    for (final value in [attributes['url'], attributes['href'], attributes['imageUrl']]) {
      if (value is String && value.startsWith('https://')) return value;
    }
    return null;
  }

  static String? _includedArtwork(
    Map<String, dynamic> resource,
    Map<String, Map<String, dynamic>> included,
    String relationshipName,
  ) {
    for (final ref in _relationship(resource, relationshipName)) {
      final id = ref['id']?.toString();
      final type = ref['type']?.toString();
      if (id == null || type == null) continue;
      final artwork = included['$type/$id'];
      final url = _artworkUrl(artwork);
      if (url != null) return url;
    }
    return null;
  }

  static String _artistsFor(
    Map<String, dynamic> resource,
    Map<String, Map<String, dynamic>> included,
  ) {
    final names = <String>[];
    for (final ref in _relationship(resource, 'artists')) {
      final id = ref['id']?.toString();
      final type = ref['type']?.toString() ?? 'artists';
      if (id == null) continue;
      final artist = included['$type/$id'];
      if (artist != null) {
        final name = _resourceName(artist);
        if (name.isNotEmpty) names.add(name);
      }
    }
    return names.join(', ');
  }

  static MusicTrack? _trackFromResource(
    Map<String, dynamic> resource,
    Map<String, Map<String, dynamic>> included,
  ) {
    if (resource['type'] != 'tracks' || resource['id'] == null) return null;
    final attributes = _attributes(resource);
    final id = resource['id'].toString();
    final title = _resourceName(resource);
    if (title.isEmpty) return null;
    var album = '';
    String? art;
    for (final ref in _relationship(resource, 'albums')) {
      final refId = ref['id']?.toString();
      final refType = ref['type']?.toString() ?? 'albums';
      final albumResource = refId == null ? null : included['$refType/$refId'];
      if (albumResource != null) {
        album = _resourceName(albumResource);
        art = _includedArtwork(albumResource, included, 'coverArt');
        break;
      }
    }
    art ??= _includedArtwork(resource, included, 'coverArt');
    return MusicTrack(
      id: id,
      title: title,
      artist: _artistsFor(resource, included),
      album: album,
      artUrl: art,
      durationMs: _durationMs(attributes['duration']),
      uri: 'https://tidal.com/browse/track/$id',
    );
  }

  static MusicCollection? _collectionFromResource(
    Map<String, dynamic> resource,
    Map<String, Map<String, dynamic>> included,
  ) {
    final id = resource['id']?.toString();
    if (id == null) return null;
    final type = resource['type']?.toString();
    final kind = switch (type) {
      'playlists' => CollectionKind.playlist,
      'albums' => CollectionKind.album,
      'artists' => CollectionKind.artist,
      _ => null,
    };
    if (kind == null) return null;
    final attributes = _attributes(resource);
    final title = _resourceName(resource);
    if (title.isEmpty) return null;
    final art = _includedArtwork(resource, included, 'coverArt') ??
        _includedArtwork(resource, included, 'profileArt');
    return MusicCollection(
      id: id,
      kind: kind,
      title: title,
      subtitle: (attributes['description'] ?? '').toString(),
      artUrl: art,
      uri: 'https://tidal.com/browse/${kind == CollectionKind.playlist ? 'playlist' : kind == CollectionKind.album ? 'album' : 'artist'}/$id',
    );
  }

  static Map<String, Map<String, dynamic>> _indexIncluded(Map<String, dynamic> response) {
    final result = <String, Map<String, dynamic>>{};
    for (final resource in _maps(response['included'])) {
      final type = resource['type']?.toString();
      final id = resource['id']?.toString();
      if (type != null && id != null) result['$type/$id'] = resource;
    }
    return result;
  }

  @override
  Future<MusicResults> search(String query) async {
    final value = query.trim();
    if (value.isEmpty) return const MusicResults();
    final response = await _get('/searchResults', query: {'filter[query]': value, 'include': 'tracks.artists,tracks.albums,albums.artists,artists.profileArt,playlists.coverArt'});
    final included = _indexIncluded(response);
    final tracks = <MusicTrack>[];
    final collections = <MusicCollection>[];
    final seenTracks = <String>{};
    final seenCollections = <String>{};

    void addRelationship(Map<String, dynamic> root, String name) {
      for (final ref in _relationship(root, name)) {
        final id = ref['id']?.toString();
        final type = ref['type']?.toString();
        if (id == null || type == null) continue;
        final resource = included['$type/$id'];
        if (resource == null) continue;
        if (type == 'tracks') {
          final track = _trackFromResource(resource, included);
          if (track != null && seenTracks.add(track.id)) tracks.add(track);
        } else {
          final collection = _collectionFromResource(resource, included);
          if (collection != null && seenCollections.add('${collection.kind.name}:${collection.id}')) {
            collections.add(collection);
          }
        }
      }
    }

    for (final root in _maps(response['data'])) {
      addRelationship(root, 'tracks');
      addRelationship(root, 'albums');
      addRelationship(root, 'artists');
      addRelationship(root, 'playlists');
      addRelationship(root, 'topHits');
    }
    for (final resource in included.values) {
      if (resource['type'] == 'tracks') {
        final track = _trackFromResource(resource, included);
        if (track != null && seenTracks.add(track.id)) tracks.add(track);
      } else {
        final collection = _collectionFromResource(resource, included);
        if (collection != null && seenCollections.add('${collection.kind.name}:${collection.id}')) {
          collections.add(collection);
        }
      }
    }
    return MusicResults(tracks: tracks.take(30).toList(), collections: collections.take(30).toList());
  }

  @override
  Future<List<MusicCollection>> library(CollectionKind kind) async {
    if (kind != CollectionKind.playlist) return const [];
    final response = await _get('/playlists', query: {'filter[owners.id]': 'me', 'include': 'coverArt'});
    final included = _indexIncluded(response);
    return [
      for (final resource in _maps(response['data']))
        if (_collectionFromResource(resource, included) case final collection?)
          collection,
    ];
  }

  @override
  Future<List<MusicTrack>> tracksOf(MusicCollection collection) async {
    if (collection.kind != CollectionKind.playlist) return const [];
    final response = await _get(
      '/playlists/${Uri.encodeComponent(collection.id)}',
      query: {'include': 'items.tracks:artists,items.tracks:albums,items.tracks:albums.coverArt'},
    );
    final included = _indexIncluded(response);
    final tracks = <MusicTrack>[];
    final seen = <String>{};
    for (final resource in included.values) {
      final track = _trackFromResource(resource, included);
      if (track != null && seen.add(track.id)) tracks.add(track);
    }
    return tracks;
  }

  @override
  Future<void> playTrack(MusicTrack track, {List<MusicTrack> queue = const []}) async {
    final url = track.uri ?? 'https://tidal.com/browse/track/${Uri.encodeComponent(track.id)}';
    final opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!opened) throw const MusicException('Impossible d’ouvrir TIDAL sur cet appareil.');
  }

  @override
  Future<void> playCollection(MusicCollection collection) async {
    final uri = collection.uri ??
        'https://tidal.com/browse/${collection.kind == CollectionKind.playlist ? 'playlist' : collection.kind == CollectionKind.album ? 'album' : 'artist'}/${Uri.encodeComponent(collection.id)}';
    final opened = await launchUrl(Uri.parse(uri), mode: LaunchMode.externalApplication);
    if (!opened) throw const MusicException('Impossible d’ouvrir TIDAL sur cet appareil.');
  }

  @override
  Future<PlaybackSnapshot> snapshot() async => PlaybackSnapshot.idle;

  @override
  Future<void> play() => _externalPlaybackOnly();
  @override
  Future<void> pause() => _externalPlaybackOnly();
  @override
  Future<void> next() => _externalPlaybackOnly();
  @override
  Future<void> previous() => _externalPlaybackOnly();
  @override
  Future<void> seek(int positionMs) => _externalPlaybackOnly();
  @override
  Future<void> setVolume(double volume) => _externalPlaybackOnly();
  @override
  Future<void> setShuffle(bool on) => _externalPlaybackOnly();
  @override
  Future<void> setRepeat(PlayerRepeatMode mode) => _externalPlaybackOnly();

  Future<void> _externalPlaybackOnly() async {
    throw const MusicException('La lecture et ses commandes se font dans l’application TIDAL.');
  }

  @override
  void dispose() {}
}
