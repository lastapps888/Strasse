# Service configuration

No private keys should be included within the application (as a mobile app is considered public). Service addresses can be specified at compile time (`config/env.json`) **or** within the application itself (under Settings > Services, which takes precedence). All addresses must use **HTTPS**.

| Variable | Role | Required |
|---|---|---|
| `STRASSE_ENV` | `dev`, `test`, `prod` | no |
| `STRASSE_TILES_URL` | Custom vector TileJSON or `{z}/{x}/{y}` template | no (OpenFreeMap is used by default) |
| `STRASSE_TILES_ATTRIBUTION` | Custom tile provider credit | no (provider attribution is used by default) |
| `STRASSE_GLYPHS_URL` | Custom map font endpoint: `…/{fontstack}/{range}.pbf` | no (OpenMapTiles fonts are used by default) |
| `STRASSE_MAP_FONT` | Font stack available on this server | no |
| `STRASSE_VALHALLA_URL` | Custom Valhalla server (car, walking, cycling) | no (public FOSSGIS server is selected by default) |
| `STRASSE_GEOCODER_URL` | Custom Nominatim-compatible server | no (Photon and Nominatim are selected by default) |
| `STRASSE_OTP_URL` | Your OpenTripPlanner instance | no (the transit map still shows OpenStreetMap lines and stops) |
| `STRASSE_OVERPASS_URL` | Custom Overpass API endpoint (`…/api/interpreter`) | no (public instances are selected by default) |
| `STRASSE_SPOTIFY_CLIENT_ID` | Public Spotify PKCE Client ID (build-time value; can also be entered in Settings) | no (Spotify remains unavailable until an ID is supplied) |
| `STRASSE_API_URL` | Strasse backend (accounts, synchronization, reports, traffic) | no |

What you need to host or select:
- **Tiles and fonts**: OpenFreeMap and OpenMapTiles fonts are used by default. You can select a compatible provider in Settings → Services or host your own.
- **Routing**: The default public Valhalla service is suitable for occasional use. Host your own Valhalla instance for production workloads.
- **Search**: Photon and Nominatim are used by default with caching and request throttling. Follow each public service's usage policy; host your own instances for high-volume use.
- **Overpass**: Public instances are used for occasional nearby searches and map overlays. Respect their usage policies and deploy your own instance for large-scale use.
- **OpenStreetMap Data**: © OpenStreetMap contributors (ODbL). Attribution is displayed within the application.

## Spotify

The Spotify Client ID is public application configuration and must be supplied by the Strasse publisher at build time through `STRASSE_SPOTIFY_CLIENT_ID`; end users must not be asked to create a developer app or enter this value. Without it, Spotify stays disabled. Development-mode apps are limited to 5 allowlisted Spotify accounts and the app owner must have Premium. Public extended quota is subject to Spotify approval; for new applications Spotify only accepts organizations that meet its eligibility requirements. A Client ID alone does not grant public access.


## Music services and street imagery

These optional services use public client identifiers or API keys. They are never private secrets, but should still be restricted in their provider dashboards.

| Variable | Used for | Required |
|---|---|---|
| `STRASSE_MAPILLARY_ACCESS_TOKEN` | MapillaryJS street-level imagery (public client access token) | no; KartaView is used automatically when no token is supplied |
| `STRASSE_OPENTRIPMAP_KEY` | OpenTripMap tourism information | Optional tourism enrichment |

### Spotify

Register the exact redirect URI `strasse://spotify-callback` in the Spotify developer dashboard. Set `STRASSE_SPOTIFY_CLIENT_ID` in the build environment or enter the public Client ID in **Settings → Services → Spotify → Credentials**. Strasse uses OAuth PKCE; no client secret belongs in the mobile app. Playback commands are sent to Spotify's active app/device and require the account and plan capabilities Spotify applies.

### Apple Music

Apple Music uses the native MusicKit bridge on iOS; it is not available on Android. Register an explicit App ID that exactly matches the iOS bundle identifier and enable the **MusicKit** App Service for that App ID in the Apple Developer account. The application already includes `NSAppleMusicUsageDescription` and requests the user's permission at runtime. Personal library browsing requires iOS 16 or newer in this implementation; catalog playback requires a subscription that permits playback. The unsigned CI build only checks compilation: distribution still needs a correctly configured App ID, provisioning and signing.

### Other music services

TIDAL's current account search and playlist endpoints require the `r_usr` scope, which the API reference classifies as internal. Catalogue-only access through client credentials requires a client secret and a server-side integration; Strasse does not embed that secret or operate a configured TIDAL proxy. Amazon Music's Web API remains in closed beta. Qobuz issues API credentials through its partner program rather than a self-service public developer portal. These services are therefore not exposed as working integrations in Strasse.

### MapillaryJS

Register a Mapillary application and supply its **client access token** through `STRASSE_MAPILLARY_ACCESS_TOKEN` at build time. This is a public client token used by the embedded WebView; do not put a user password or a private server credential in the mobile app. The viewer searches for a nearby image and provides sequence navigation. Without a token, Strasse searches KartaView automatically through the Strasse Worker. KartaView does not require an API key for public imagery; images are licensed CC BY-SA 4.0 and are attributed in the viewer. Coverage depends on community contributions and is not uniform.

### Public transport

`STRASSE_OTP_URL` must point to the base URL of an OpenTripPlanner 2 server built with a valid GTFS feed and OpenStreetMap street data. Strasse sends requests to its GraphQL GTFS endpoint at `/otp/gtfs/v1` using `planConnection`. An old REST `/otp/routers/default/plan` endpoint is attempted only when the GraphQL endpoint is missing and the legacy API is still enabled. There is no universal public OpenTripPlanner server. French open GTFS and GTFS-Realtime feeds are indexed on [transport.data.gouv.fr](https://transport.data.gouv.fr/). Real-time information is available only when the operator publishes it. The map's public transport lines and stops are read directly from OpenStreetMap.

## Supabase email confirmation

The app registers with the redirect URI `fr.strasse.strasse://auth-callback`. Add this exact URI to **Supabase Dashboard → Authentication → URL Configuration → Redirect URLs**. Keep the standard confirmation e-mail link as `{{ .ConfirmationURL }}`. If you use a custom template that constructs its own redirect link, use `{{ .RedirectTo }}` for the supplied deep-link target (not `{{ .SiteURL }}`). GoTrue validates the token before returning to Strasse. For the reset-password e-mail template, use the same confirmation callback only if your recovery flow is configured for in-app token recovery.

The iOS URL scheme and Android intent filter are included in the native platform templates. When changing the application bundle ID or URI scheme, update the Supabase allow-list and both platform declarations together.

## Feedback e-mail delivery

The feedback screen sends to the Strasse Cloudflare Worker. The Worker returns success only after Cloudflare Email Service or Resend accepts the message. Configure these Worker secrets in the Cloudflare account (never in Git):
```sh
npx wrangler secret put FEEDBACK_TO
npx wrangler secret put FEEDBACK_FROM
```
`FEEDBACK_FROM` must use a sender domain authorized by Cloudflare Email Sending. Alternatively, configure `RESEND_API_KEY` and an authorized sender. Deploy the Worker after changing its configuration. If these secrets or the provider authorization are missing, the endpoint deliberately returns an error rather than showing a false success.

## Backend
Variables in `backend/.env.example` (secrets to be generated, `DATABASE_URL`, `REDIS_URL`, `ADMIN_TOKEN`, `TRAFFIC_PROVIDER`, `TOMTOM_API_KEY`, `SYNC_ENCRYPTION_KEY`, CORS). If no traffic provider is configured, no traffic data will be displayed (no data is fabricated).

## Android Signing
Copier `android/key.properties.example` en `android/key.properties` et renseigner votre keystore ([GUIDE_APK_IPA.md](GUIDE_APK_IPA.md)).
