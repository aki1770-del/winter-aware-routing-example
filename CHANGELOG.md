# Changelog

All notable changes to `winter_aware_routing_example` are documented here.
This project follows semantic versioning, but it is **not** a published
pub.dev package — version bumps are for internal coherence and example
clarity only.

## 0.1.0 — 2026-05-07

Initial worked-example release.

### Added

- `composeWinterAwareRoute` — composition function wiring
  `routing_client_dart` (route geometry), `condition_aggregator_jma`
  (publisher advisories), and `route_condition_forecast` (per-segment
  weather + hazard projection).
- `WinterAwareRouteReport` — composed report type carrying the route,
  the per-segment forecast, and the JMA advisories at origin and
  destination, with `hasAnyWinterHazard` and `driverSummary` getters
  for HMI consumption.
- `osrmRouteToRouteResult` — adapter from `routing_client_dart`'s
  `Route` to the engine-agnostic `RouteResult` shape consumed by
  `route_condition_forecast`.
- `bin/example.dart` — runnable offline demonstration with deterministic
  mocks (Akita station → Kakunodate station; snowing weather; one
  moderate JMA advisory).
- `test/composition_test.dart` — seven tests covering the adapter and
  the composition function across clear / snowing / severe-advisory /
  moderate-advisory paths plus the `init`-once contract.

### Substrate

- VSS#892 RoadSurfaceCondition signal — MERGED 2026-05-05.
- OSRM#7465 winter_road / ice_road / surface=ice|snow tags — MERGED
  2026-04-17.
- liodali/OSM-Routing-Client-Dart#31 — open thread; this example
  authored as a worked artifact for that discussion.

### Honest disclosure

- No custom OSRM winter-aware profile yet — `routing_client_dart` 1.0.8
  routes against the standard OSRM `driving` profile. Profile-class
  enhancement deferred until upstream support lands.
- JMA advisory query is prefecture-class at origin and destination only;
  intermediate-segment sweep is not yet implemented.
