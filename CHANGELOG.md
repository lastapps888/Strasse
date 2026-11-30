# Changelog

## 1.0.2
- Added optional TIDAL catalogue search and access to playlists granted to the application. Playback stays in TIDAL.
- Removed the unsupported YouTube Music integration and the local assistant feature.
- Fixed update detection between beta and stable releases.
- Improved map selection for named parks and other place areas.
- Expanded public transport line coverage and line details.
- Added reservation search fallbacks when an establishment has no direct booking link.
- Improved the KartaView proxy so image lookup does not depend on the D1 rate-limit table.

## 1.0.0 (initial version, uncompiled)
- Full-featured application: map, search, routing (car, walking, cycling, public transport), voice-guided navigation with re-routing, favorites and collections, trip history, statistics, traffic and incident reporting, optional account and synchronization, settings, and privacy controls.
- Offline maps and on-device route calculation (based on the OSM road network).
- Design inspired by the original mockups; supports Material You (Android 12+), with adaptive and monochrome icons.
- Backend built with Fastify, PostgreSQL, and Redis; includes database migrations and Docker support.
- Unit tests (Dart) for geolocation and offline routing; widget tests (logo).
