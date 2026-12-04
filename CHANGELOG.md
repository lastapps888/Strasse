# Changelog

## 1.0.3
- Improved map reliability, POI selection and street-level imagery fallback.
- Set Photon as the primary text geocoder with Nominatim as a short-timeout fallback.
- Improved public transport search and map-layer requests.
- Reworked Music into Now Playing, Deezer, Local Files and Custom tabs.
- Added persistent custom music-app selection and a compact navigation player.
- Added the Supabase email-confirmation callback deep link and clearer registration errors.

## 1.0.2
- Removed the unsupported YouTube Music integration and the local assistant feature.
- Removed incomplete music providers that require internal or partner-only API access.
- Fixed update detection between beta and stable releases.
- Improved map selection for named parks and other place areas.
- Expanded public transport line coverage and line details.
- Added reservation search fallbacks when an establishment has no direct booking link.
- Improved the KartaView image proxy and wait for each image to load before showing the viewer as ready.

## 1.0.0 (initial version, uncompiled)
- Full-featured application: map, search, routing (car, walking, cycling, public transport), voice-guided navigation with re-routing, favorites and collections, trip history, statistics, traffic and incident reporting, optional account and synchronization, settings, and privacy controls.
- Offline maps and on-device route calculation (based on the OSM road network).
- Design inspired by the original mockups; supports Material You (Android 12+), with adaptive and monochrome icons.
- Backend built with Fastify, PostgreSQL, and Redis; includes database migrations and Docker support.
- Unit tests (Dart) for geolocation and offline routing; widget tests (logo).
