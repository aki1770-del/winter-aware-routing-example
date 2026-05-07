# winter-aware-routing-example

Composition demo: showing how to wire three independently-published Pure
Dart packages together for winter-aware navigation.

This is **not** a published pub.dev package. It is a worked example —
read the source, copy the patterns, adapt to your app.

## What this demonstrates

How to compose:

- [`routing_client_dart`](https://pub.dev/packages/routing_client_dart)
  (liodali) — OSRM / Valhalla routing client
- [`condition_aggregator_jma`](https://pub.dev/packages/condition_aggregator_jma)
  — JMA disaster-info advisory adapter (Japan Meteorological Agency
  気象警報・注意報 feed)
- [`route_condition_forecast`](https://pub.dev/packages/route_condition_forecast)
  — per-segment weather + hazard projection along a planned route

into a single pipeline that surfaces winter-aware advisories alongside a
planned route.

## Motivation

Filed as a worked example for liodali's
[OSM-Routing-Client-Dart#31](https://github.com/liodali/OSM-Routing-Client-Dart/issues/31)
discussion thread. The maintainer indicated interest in tracking new road
types from upstream OSRM; this example demonstrates how an integrator
composes the routing client with publisher-blessed advisories and a
per-segment forecast layer **today**, before any custom OSRM profile
support lands in the routing client.

## Architecture (4-hop trace)

```
JMA disaster-info atom feed
  → JmaAdvisoryProvider (publisher-wording verbatim relay)
  → composed alongside RouteConditionForecaster segment forecast
  → routing_client_dart route geometry
  → integrator HMI / driver in unexpected snow on a Japanese road
```

Each hop is a single Pure Dart package boundary. The integrator (your
app) owns the final HMI hop and composes the three Dart packages for
the upstream three.

## Substrate citations

The example is grounded in upstream-merged work that reached production
shortly before this repo was authored:

- **VSS#892** — `RoadSurfaceCondition` signal (icy / snowy / wet / dry /
  slushy / slippery) merged into the COVESA Vehicle Signal Specification
  on 2026-05-05.
  [PR](https://github.com/COVESA/vehicle_signal_specification/pull/892)
- **OSRM#7465** — `winter_road` / `ice_road` / `surface=ice|snow` tag
  handling merged into `car.lua` on 2026-04-17. Provides the
  routing-engine-side substrate for winter-aware profiles once exposed
  to the Dart routing client.
  [PR](https://github.com/Project-OSRM/osrm-backend/pull/7465)
- **liodali#31** — feature-request thread on the Dart routing client
  for the new road types.
  [Issue](https://github.com/liodali/OSM-Routing-Client-Dart/issues/31)

## Quick start

```bash
git clone https://github.com/aki1770-del/winter-aware-routing-example.git
cd winter-aware-routing-example
dart pub get
dart analyze
dart test
dart run bin/example.dart
```

The example runs offline with deterministic mocks so it is reproducible
without network access. To adapt to live services:

1. Replace `_mockRouteFetcher` in `bin/example.dart` with a closure that
   calls `RoutingManager.getRoute(request: OSRMRequest.route(...))`
   from `routing_client_dart` (it will hit the public OSRM endpoint).
2. Replace `_MockAdvisoryProvider` with `JmaAdvisoryProvider(userAgent:
   'YourApp/1.0 (contact)')` from `condition_aggregator_jma` (it will
   hit the JMA atom feed).
3. Construct a `CurrentConditionsForecastProvider(weatherCondition)`
   wrapping the current weather snapshot, or supply your own
   `ForecastProvider` for time-aware forecasting.

The `composeWinterAwareRoute` entry point is unchanged between mocked
and live runs — that is the demonstrated pattern.

## Honest disclosure

This example demonstrates composition **without** a custom OSRM
winter-aware profile. `routing_client_dart` 1.0.8 routes against the
standard OSRM `driving` profile; the condition + advisory layers
compose alongside the route geometry to produce driver-facing
winter-awareness even before the upstream profile lands.

The example will be enhanced once `routing_client_dart` exposes
custom-profile extensions, per liodali's response on issue #31:
*"i will take look on the new road types and update."*

## Publisher-wording relay

The JMA advisory layer relays publisher description text verbatim. The
integrator HMI should present advisory text as the publisher wrote it
(with attribution per
`AdvisorySourceAttribution.attributionString`). Severity / certainty /
urgency are normalized at the adapter boundary; the description text is
preserved exactly as published.

This keeps the driver one short hop from the publisher's actual
language — important for legal / regulatory advisories where paraphrase
risks losing meaning.

## License

BSD-3-Clause. See [LICENSE](LICENSE).

## Acknowledgements

- **liodali** — `routing_client_dart` maintainer; thoughtful response on
  issue #31 motivated this worked example.
- **COVESA** — Vehicle Signal Specification community; `VSS#892`
  RoadSurfaceCondition reviewers (Erik Bosch + MoM committee).
- **Project-OSRM** — `osrm-backend` maintainers; `#7465` reviewer Dennis
  Schieferdecker.
- **Japan Meteorological Agency (気象庁)** — for publishing the
  disaster-info XML feed under public-data terms.
