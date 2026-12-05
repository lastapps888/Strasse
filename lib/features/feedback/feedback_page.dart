import 'package:flutter/material.dart' hide Text;
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:strasse/app/theme/app_theme.dart';
import 'package:strasse/app/widgets/common.dart';
import 'package:strasse/core/core.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/features/feedback/feedback_service.dart';

/// Écran « Envoyer un retour » : texte libre, envoi automatique par e-mail (titre « Feedback » + date du jour).
class FeedbackPage extends ConsumerStatefulWidget {
  const FeedbackPage({super.key});

  @override
  ConsumerState<FeedbackPage> createState() => _FeedbackPageState();
}

class _FeedbackPageState extends ConsumerState<FeedbackPage> {
  final _text = TextEditingController();
  final _reply = TextEditingController();
  bool _technical = false;
  bool _sending = false;
  bool _sent = false;
  Object? _error;
  DateTime? _lastSend;

  @override
  void dispose() {
    _text.dispose();
    _reply.dispose();
    super.dispose();
  }

  FeedbackService _service() {
    final config = ref.read(appConfigProvider);
    return FeedbackService(userAgent: config.userAgent, supabaseUrl: config.supabaseUrl, supabaseKey: config.supabaseAnonKey);
  }

  Future<void> _send() async {
    final problem = FeedbackService.validate(_text.text);
    if (problem != null) {
      setState(() => _error = Failure(FailureKind.client, problem));
      return;
    }
    final last = _lastSend;
    if (last != null && DateTime.now().difference(last).inSeconds < 30) {
      setState(() => _error = const Failure(FailureKind.client, 'Patientez quelques secondes avant un nouvel envoi.'));
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
      _sent = false;
    });
    try {
      await _service().send(_text.text, technical: _technical ? FeedbackService.technicalInfo() : null, replyTo: _reply.text);
      _lastSend = DateTime.now();
      if (!mounted) return;
      setState(() {
        _sent = true;
        _sending = false;
        _text.clear();
      });
    } catch (e) {
      if (mounted) {
        final failure = toFailure(e);
        final online = ref.read(onlineProvider).valueOrNull ?? true;
        final displayedError = failure.code == 'connection_error'
            ? (online
                ? const Failure(
                    FailureKind.server,
                    'Le serveur de retours est injoignable. Votre connexion Internet fonctionne, mais le message n’a pas été envoyé.',
                    code: 'feedback_server_unreachable',
                  )
                : const Failure(
                    FailureKind.offline,
                    'Vous êtes hors connexion. Reconnectez-vous puis réessayez.',
                    code: 'offline',
                  ))
            : e;
        setState(() {
          _error = displayedError;
          _sending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Envoyer un retour')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Dites-nous ce qui ne va pas, ce qui manque ou ce qui vous plaît. Vous écrivez le message vous-même.', style: context.tt.bodyMedium),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            minLines: 6,
            maxLines: 12,
            maxLength: FeedbackService.maxLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: tr('Votre message'), alignLabelWithHint: true, border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          TextField(
              controller: _reply,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(labelText: tr('Votre e-mail pour une réponse (facultatif)'), border: OutlineInputBorder()),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Joindre la version et le système'),
            subtitle: Text(FeedbackService.technicalInfo()),
            value: _technical,
            onChanged: (v) => setState(() => _technical = v),
          ),
          InfoBanner(
            icon: Icons.privacy_tip_outlined,
            tone: BannerTone.info,
            message: 'Le message, la date et la version de Strasse sont enregistrés dans Supabase. Si Supabase est momentanément indisponible, le serveur Strasse est essayé en secours. Aucune position ni identifiant de compte n’est joint.',
          ),
          if (_sent) const Padding(padding: EdgeInsets.only(top: 12), child: InfoBanner(icon: Icons.check_circle_outline_rounded, tone: BannerTone.info, message: 'Merci, votre retour a été enregistré.')),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: InfoBanner(icon: Icons.error_outline_rounded, tone: BannerTone.error, message: toFailure(_error!).message),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _sending ? null : _send,
            icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded),
            label: const Text('Envoyer'),
          ),
        ],
      ),
    );
  }
}
