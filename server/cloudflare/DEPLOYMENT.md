# Déployer le serveur Cloudflare Strasse

Le Worker reçoit les retours envoyés depuis l'écran « Envoyer un retour » et les relaie par Cloudflare Email Service (ou Resend en secours). Il sert aussi de relais limité pour les images de rue KartaView. Le serveur utilise D1 pour les limitations de fréquence et les fonctions de compte, synchronisation et signalements.

## 1. Créer la base D1

Depuis ce dossier :

```bash
npm install
npx wrangler login
npx wrangler d1 create strasse
```

Copiez l'identifiant D1 renvoyé par Wrangler dans `wrangler.toml`, à la place de `REMPLACER_PAR_L_ID_D1`. Conservez exactement le nom de base `strasse` et le binding `DB`.

Initialisez ensuite le schéma distant :

```bash
npm run db:init
```

## 2. Configurer l'envoi d'e-mails Cloudflare (recommandé)

Le dépôt déclare déjà le binding `EMAIL` dans `wrangler.toml`. Dans le tableau de bord Cloudflare, ouvrez **Compute > Email Service > Email Sending**, puis activez un domaine expéditeur qui utilise le DNS Cloudflare. Cloudflare configure les entrées SPF, DKIM et DMARC nécessaires. Ajoutez et vérifiez ensuite l'adresse qui recevra les retours.

Enregistrez les deux adresses comme secrets Worker (ne les écrivez jamais dans Git, dans `config/env.json` ou dans l'application) :

```bash
npx wrangler secret put FEEDBACK_TO
npx wrangler secret put FEEDBACK_FROM
```

- `FEEDBACK_TO` : adresse de réception vérifiée dans Cloudflare Email Service.
- `FEEDBACK_FROM` : expéditeur appartenant au domaine activé, par exemple `Strasse <retours@votre-domaine.fr>`.

Sur le forfait Workers Free, l'envoi est gratuit vers les destinataires vérifiés du compte. Pour envoyer à des destinataires non vérifiés, Cloudflare demande le forfait Workers Paid. La limite quotidienne dépend de l'ancienneté et de la réputation du compte.

### Fournisseur secondaire : Resend

Le Worker conserve Resend comme solution de secours. Pour l'utiliser, vérifiez un domaine expéditeur dans Resend et ajoutez `RESEND_API_KEY` comme secret :

```bash
npx wrangler secret put RESEND_API_KEY
```

## 3. Configurer Tripadvisor Terra (facultatif)

Pour activer les notes et les avis Tripadvisor dans les fiches de lieux, le compte Terra doit autoriser les endpoints Nearby Locations et Location Reviews et inclure les établissements recherchés dans son allowlist. Ajoutez la clé uniquement au Worker :

```bash
npx wrangler secret put TRIPADVISOR_API_KEY
```

La clé n'est pas utilisée dans l'application Flutter. Terra limite les lieux et les quotas selon le forfait ; une fiche publique Tripadvisor peut donc ne pas être renvoyée si le lieu n'est pas autorisé pour le compte. L'absence de clé laisse la fonction désactivée sans bloquer la navigation.

## 4. KartaView

La route de visualisation publique KartaView est intégrée au Worker et ne demande aucune clé API. Elle relaie uniquement les recherches géographiques et les photos d'une séquence, avec une limite de fréquence par adresse IP. L'application utilise KartaView automatiquement lorsque le jeton Mapillary n'est pas renseigné ou qu'aucune image Mapillary n'est disponible.

## 5. Déployer et vérifier

```bash
npm run deploy
curl https://strasse-server.lastapps888.workers.dev/v1/health
```

La réponse attendue de la route de santé est `{"ok":true}`. Faites ensuite un envoi réel depuis Strasse : l'interface ne confirme l'envoi que si Cloudflare Email Service ou Resend accepte le message. Un Worker sans fournisseur d'e-mail configuré renvoie volontairement une erreur explicite et ne prétend pas que le mail est parti.

## 6. Configurer les builds Strasse

L'URL du Worker est déjà définie par défaut dans `AppConfig.strasseServerUrl`. Si vous déployez sur une autre adresse, fournissez `STRASSE_API_URL` dans l'environnement du build.

Les tests automatisés utilisent une base D1 SQLite temporaire et simulent l'acceptation de Resend ; ils ne peuvent ni créer votre base Cloudflare, ni vérifier votre domaine expéditeur, ni envoyer un e-mail réel à votre destinataire.