import 'dart:io';

import 'package:flutter/services.dart';
import 'package:strasse/features/music/music_backend.dart';
import 'package:strasse/features/music/music_models.dart';

/// Détection et contrôle du lecteur système : MediaSession/Notification Listener sur Android,
/// MPMusicPlayerController.systemMusicPlayer sur iOS.
class SystemMediaBackend implements MusicBackend {
  static const MethodChannel _channel = MethodChannel('fr.strasse.strasse/system_media');
  bool _connected = false;

  @override
  MusicSource get source => MusicSource.system;

  @override
  MusicCapabilities get capabilities => const MusicCapabilities(
        playPause: true,
        skip: true,
        seek: false,
        volume: false,
        shuffle: false,
        repeat: false,
      );

  @override
  Future<bool> isAvailable() async => Platform.isAndroid || Platform.isIOS;

  @override
  Future<String?> unavailableReason() async =>
      await isAvailable() ? null : 'Le lecteur système est disponible uniquement sur Android et iOS.';

  Future<T> _call<T>(String method) async {
    try {
      return (await _channel.invokeMethod<T>(method)) as T;
    } on PlatformException catch (error) {
      throw MusicException(error.message ?? 'Accès au lecteur système impossible.');
    } on MissingPluginException {
      throw const MusicException('Le lecteur système n’est pas disponible dans cette compilation.');
    }
  }

  Future<bool> restore() async {
    if (!await isAvailable()) return false;
    try {
      _connected = await _call<bool>('permission');
      return _connected;
    } on MusicException {
      return false;
    }
  }

  @override
  Future<bool> connect() async {
    if (!await isAvailable()) throw MusicException((await unavailableReason())!);
    final grantedOrOpened = await _call<bool>('requestPermission');
    if (!grantedOrOpened) {
      throw const MusicException('Autorisation du lecteur système refusée. Activez-la dans les réglages de l’appareil.');
    }
    // Android ouvre la page Accès aux notifications : l'autorisation est accordée manuellement.
    // Les relevés suivants contrôlent l'état réel après le retour dans Strasse.
    _connected = true;
    return true;
  }

  @override
  bool get connected => _connected;

  @override
  Future<void> disconnect() async {
    _connected = false;
  }

  @override
  Future<PlaybackSnapshot> snapshot() async {
    final raw = await _channel.invokeMapMethod<Object?, Object?>('state') ?? const {};
    if (raw['permission'] != true) {
      throw const MusicException('Autorisez Strasse à accéder au lecteur système dans les réglages de l’appareil.');
    }
    final title = raw['title'] is String ? (raw['title'] as String).trim() : '';
    final artist = raw['artist'] is String ? (raw['artist'] as String).trim() : '';
    final active = raw['playing'] == true || raw['musicActive'] == true;
    final packageName = raw['packageName'] as String?;
    final track = title.isNotEmpty
        ? MusicTrack(
            id: 'system:${packageName ?? 'player'}:$title',
            title: title,
            artist: artist,
            album: raw['album']?.toString() ?? '',
            artUrl: raw['artworkUri'] as String?,
            durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
          )
        : active
            ? MusicTrack(id: 'system:active', title: 'Lecture audio active', artist: packageName ?? 'Lecteur externe')
            : null;
    return PlaybackSnapshot(
      track: track,
      playing: raw['playing'] == true,
      positionMs: (raw['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
      deviceName: packageName,
    );
  }

  @override
  Future<void> togglePlayPause() => _call<bool>('playPause');

  @override
  Future<void> play() => _call<bool>('play');

  @override
  Future<void> pause() => _call<bool>('pause');

  @override
  Future<void> next() => _call<bool>('next');

  @override
  Future<void> previous() => _call<bool>('previous');

  @override
  Future<void> seek(int positionMs) async => throw const MusicException('La recherche temporelle n’est pas disponible pour ce lecteur.');

  @override
  Future<void> setVolume(double volume) async => throw const MusicException('Le volume se règle avec les commandes de l’appareil.');

  @override
  Future<void> setShuffle(bool on) async => throw const MusicException('Le mode aléatoire se règle dans le lecteur musical.');

  @override
  Future<void> setRepeat(PlayerRepeatMode mode) async => throw const MusicException('La répétition se règle dans le lecteur musical.');

  @override
  Future<MusicResults> search(String query) async => const MusicResults();

  @override
  Future<List<MusicCollection>> library(CollectionKind kind) async => const [];

  @override
  Future<List<MusicTrack>> tracksOf(MusicCollection collection) async => const [];

  @override
  Future<void> playTrack(MusicTrack track, {List<MusicTrack> queue = const []}) =>
      throw const MusicException('Le lecteur système ne permet pas de lancer un titre depuis Strasse.');

  @override
  Future<void> playCollection(MusicCollection collection) =>
      throw const MusicException('Le lecteur système ne permet pas de lancer une sélection depuis Strasse.');

  @override
  void dispose() {}
}
