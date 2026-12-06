import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:strasse/core/i18n/translator.dart';

/// A native speech engine voice installed on the current device.
class VoiceOption {
  const VoiceOption({
    required this.name,
    required this.locale,
    this.identifier,
    this.quality,
    this.gender,
  });

  final String name;
  final String locale;
  final String? identifier;
  final int? quality;
  final String? gender;

  String get storedValue => jsonEncode({
        'name': name,
        'locale': locale,
        if (identifier != null && identifier!.isNotEmpty) 'identifier': identifier,
      });

  String get label {
    final parts = <String>[name, locale.toUpperCase()];
    if (quality != null) {
      parts.add(switch (quality!) {
        >= 500 => 'Haute qualité',
        >= 300 => 'Qualité améliorée',
        _ => 'Standard',
      });
    }
    if (gender != null && gender!.isNotEmpty) parts.add(gender!);
    return parts.join(' · ');
  }
}

/// Guidage vocal (synthèse vocale native, hors connexion).
class VoiceService {
  VoiceService({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;
  bool _ready = false;
  bool enabled = true;
  String? _voiceName;
  double _volume = 1.0;
  double _rate = 0.5;

  static const List<String> _playfulComments = [
    'Et voilà, la route est de notre côté aujourd’hui.',
    'Virage négocié, votre sens de l’orientation marque un point.',
    'On continue tranquillement, la prochaine étape approche.',
    'Bien joué, vous suivez le bon chemin.',
    'La destination se rapproche, tout roule.',
    'Cap maintenu. La route n’a plus de surprise en réserve.',
    'C’est exactement la bonne direction. Quelle efficacité.',
    'Encore un petit bout de chemin et ce sera dans la poche.',
  ];

  static String playfulInstruction(String instruction, int index) {
    final clean = instruction.trim();
    if (clean.isEmpty) return clean;
    return '${clean} ${_playfulComments[index % _playfulComments.length]}';
  }

  static String storedVoiceLabel(String? stored) {
    if (stored == null || stored.isEmpty) return 'Voix par défaut de l’appareil';
    try {
      final value = jsonDecode(stored);
      if (value is Map) {
        final name = (value['name'] as String?) ?? '';
        final locale = (value['locale'] as String?) ?? '';
        return locale.isEmpty ? name : '${name} · ${locale.toUpperCase()}';
      }
    } catch (_) {}
    return stored;
  }

  Map<String, String> _voiceArguments(String stored) {
    try {
      final decoded = jsonDecode(stored);
      if (decoded is Map) {
        final name = decoded['name']?.toString() ?? '';
        final locale = decoded['locale']?.toString() ?? Translator.language.ttsTag;
        final identifier = decoded['identifier']?.toString();
        return {
          'name': name,
          'locale': locale,
          if (identifier != null && identifier.isNotEmpty) 'identifier': identifier,
        };
      }
    } catch (_) {}
    return {'name': stored, 'locale': Translator.language.ttsTag};
  }

  Future<void> init() async {
    if (_ready) return;
    try {
      await _tts.setLanguage(Translator.language.ttsTag);
      await _tts.awaitSpeakCompletion(true);
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await _tts.setSharedInstance(true);
        await _tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playback,
          [IosTextToSpeechAudioCategoryOptions.duckOthers, IosTextToSpeechAudioCategoryOptions.mixWithOthers],
          IosTextToSpeechAudioMode.voicePrompt,
        );
      }
      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  Future<void> configure({
    required bool enabled,
    String? voiceName,
    required double volume,
    required double rate,
  }) async {
    this.enabled = enabled;
    _volume = volume;
    _rate = rate;
    _voiceName = voiceName;
    if (!_ready) return;
    try {
      await _tts.setVolume(volume);
      await _tts.setSpeechRate(rate);
      if (voiceName != null && voiceName.isNotEmpty) {
        await _tts.setVoice(_voiceArguments(voiceName));
      }
    } catch (_) {}
  }

  /// Voix françaises réellement installées sur l'appareil (France, Belgique, Suisse, Canada, etc.).
  Future<List<VoiceOption>> frenchVoices() async {
    try {
      await init();
      final voices = await _tts.getVoices as List<dynamic>?;
      final out = <String, VoiceOption>{};
      for (final voice in voices ?? const []) {
        if (voice is! Map) continue;
        final locale = voice['locale']?.toString() ?? '';
        if (!locale.toLowerCase().startsWith('fr')) continue;
        final name = voice['name']?.toString() ?? '';
        if (name.isEmpty) continue;
        final option = VoiceOption(
          name: name,
          locale: locale,
          identifier: voice['identifier']?.toString(),
          quality: voice['quality'] is num ? (voice['quality'] as num).toInt() : null,
          gender: voice['gender']?.toString(),
        );
        out[option.storedValue] = option;
      }
      final values = out.values.toList();
      values.sort((a, b) {
        final localeCompare = a.locale.compareTo(b.locale);
        if (localeCompare != 0) return localeCompare;
        final qualityCompare = (b.quality ?? 0).compareTo(a.quality ?? 0);
        return qualityCompare == 0 ? a.name.compareTo(b.name) : qualityCompare;
      });
      return values;
    } catch (_) {
      return const [];
    }
  }

  Future<void> speak(String text, {bool interrupt = false}) async {
    if (!enabled || text.trim().isEmpty) return;
    await init();
    if (!_ready) return;
    try {
      if (interrupt) await _tts.stop();
      await _tts.setVolume(_volume);
      await _tts.setSpeechRate(_rate);
      if (_voiceName != null && _voiceName!.isNotEmpty) {
        await _tts.setVoice(_voiceArguments(_voiceName!));
      }
      await _tts.speak(tr(text));
    } catch (_) {}
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
