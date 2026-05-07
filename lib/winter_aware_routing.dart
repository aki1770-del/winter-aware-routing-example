/// Winter-aware-routing-example — composition demo for driver-assisting
/// navigation.
///
/// Composes three independently-published Pure Dart packages:
///
///   - `routing_client_dart` (liodali) — OSRM / Valhalla routing client
///   - `condition_aggregator_jma` — JMA disaster-info advisory adapter
///   - `route_condition_forecast` — per-segment forecasting + hazard zones
///
/// into a single worked example showing how an integrator composes
/// upstream-published primitives for winter-aware navigation.
///
/// Architecture (4-hop trace):
///   JMA disaster-info atom feed
///     → `JmaAdvisoryProvider` (publisher-wording verbatim relay)
///     → composed alongside `RouteConditionForecaster` segment forecast
///     → `routing_client_dart` route geometry
///     → integrator HMI / driver in unexpected snow on a Japanese road.
///
/// Substrate citations:
///   - VSS#892 RoadSurfaceCondition signal — MERGED 2026-05-05
///     (https://github.com/COVESA/vehicle_signal_specification/pull/892)
///   - OSRM#7465 winter_road / ice_road / surface=ice|snow tags in
///     car.lua — MERGED 2026-04-17
///     (https://github.com/Project-OSRM/osrm-backend/pull/7465)
///   - liodali/OSM-Routing-Client-Dart#31 — feature-request open thread
///     (https://github.com/liodali/OSM-Routing-Client-Dart/issues/31)
///
/// Honest disclosure: this example demonstrates composition WITHOUT a
/// custom OSRM winter-aware profile. `routing_client_dart` 1.0.8 routes
/// against the standard OSRM `driving` profile; the condition + advisory
/// layers compose alongside the route geometry to produce driver-facing
/// winter-awareness even before the upstream profile lands. The example
/// will be enhanced once `routing_client_dart` exposes custom-profile
/// extensions (per liodali's response on issue #31:
/// *"i will take look on the new road types and update"*).
///
/// Publisher-wording note: the JMA advisory layer relays publisher
/// description text verbatim. The integrator HMI should present advisory
/// text as the publisher wrote it (with attribution per
/// `AdvisorySourceAttribution.attributionString`). Severity / certainty /
/// urgency are normalized at the adapter boundary; the description text
/// is preserved exactly as published.
library;

import 'package:condition_aggregator/condition_aggregator.dart';
import 'package:fleet_hazard/fleet_hazard.dart';
import 'package:latlong2/latlong.dart';
import 'package:route_condition_forecast/route_condition_forecast.dart';
import 'package:routing_client_dart/routing_client_dart.dart' as rcd;
import 'package:routing_engine/routing_engine.dart';

/// Callable-shape for fetching a `routing_client_dart` route between two
/// WGS84 points.
///
/// Live wiring (against the public OSRM endpoint):
///
/// ```dart
/// final manager = RoutingManager();
/// Future<rcd.Route> fetchRoute(LatLng a, LatLng b) {
///   return manager.getRoute(
///     request: OSRMRequest.route(
///       waypoints: [
///         rcd.LngLat(lng: a.longitude, lat: a.latitude),
///         rcd.LngLat(lng: b.longitude, lat: b.latitude),
///       ],
///       geometries: rcd.Geometries.geojson,
///     ),
///   );
/// }
/// ```
///
/// Mocked wiring (offline / deterministic): supply any
/// `Future<rcd.Route>`-returning callable.
typedef RouteFetcher = Future<rcd.Route> Function(
    LatLng origin, LatLng destination);

/// Composed report — what an integrator HMI surfaces to a driver
/// considering a winter-aware route.
///
/// Holds:
///   - the geometry-bearing route from `routing_client_dart`
///   - the per-segment forecast from `route_condition_forecast`
///   - the JMA advisories active at origin and destination
///
/// All three are presented to the driver alongside one another; the
/// driver always drives.
class WinterAwareRouteReport {
  final RouteResult route;
  final RouteForecast forecast;
  final List<Advisory> originAdvisories;
  final List<Advisory> destinationAdvisories;

  const WinterAwareRouteReport({
    required this.route,
    required this.forecast,
    required this.originAdvisories,
    required this.destinationAdvisories,
  });

  /// True when any segment carries hazard, OR when any active JMA
  /// advisory is severe-or-greater at origin or destination, OR when any
  /// segment forecast is hazardous (ice / heavy precip / very low
  /// visibility).
  ///
  /// Hazard scoring is intentionally permissive — caller decides UI
  /// prominence.
  bool get hasAnyWinterHazard {
    if (forecast.hasAnyHazard) return true;
    if (forecast.segments.any((s) => s.condition.isHazardous)) return true;
    final allAdvisories = [...originAdvisories, ...destinationAdvisories];
    return allAdvisories.any((a) =>
        a.severity == AdvisorySeverity.severe ||
        a.severity == AdvisorySeverity.extreme);
  }

  /// Concise driver-facing summary line. Returns null when no hazard.
  String? get driverSummary {
    if (!hasAnyWinterHazard) return null;
    final pieces = <String>[];
    if (forecast.segments.any((s) => s.condition.isSnowing)) {
      pieces.add('snow forecast on route');
    }
    if (forecast.segments.any((s) => s.condition.iceRisk)) {
      pieces.add('ice risk on route');
    }
    final advisoryCount =
        originAdvisories.length + destinationAdvisories.length;
    if (advisoryCount > 0) {
      pieces.add('$advisoryCount JMA advisory(ies) active');
    }
    return pieces.isEmpty ? null : pieces.join('; ');
  }
}

/// Compose a winter-aware route report.
///
/// Required injections — all upstream-published Pure Dart packages:
///
///   - [routeFetcher] — function that returns a `routing_client_dart`
///     `Route` for a (origin, destination) pair. Typically wraps a
///     `RoutingManager.getRoute(request: OSRMRequest.route(...))` call;
///     a deterministic mock is also acceptable.
///   - [advisoryProvider] — typically a `JmaAdvisoryProvider`, but
///     accepts any `AdvisoryProvider` (the contract is source-neutral
///     by design).
///   - [forecastProvider] — typically a
///     `CurrentConditionsForecastProvider` wrapping a current
///     `WeatherCondition` from a `WeatherProvider`. For a custom
///     time-aware implementation, supply your own.
///
/// Coordinates are WGS84 decimal degrees.
///
/// Throws an adapter-specific exception (subtype of [Exception]) on
/// transport / parse failure from any of the three composed adapters.
/// The integrator decides how to surface the failure to the driver.
Future<WinterAwareRouteReport> composeWinterAwareRoute({
  required RouteFetcher routeFetcher,
  required AdvisoryProvider advisoryProvider,
  required ForecastProvider forecastProvider,
  required LatLng origin,
  required LatLng destination,
  List<HazardZone> hazardZones = const [],
  double speedKmh = 60.0,
}) async {
  // 1. Route geometry — routing_client_dart against OSRM (or Valhalla).
  final route = await routeFetcher(origin, destination);
  final routeResult = osrmRouteToRouteResult(route);

  // 2. Per-segment forecast — route_condition_forecast.
  final forecaster = RouteConditionForecaster(
    forecastProvider: forecastProvider,
    hazardZones: hazardZones,
    speedKmh: speedKmh,
  );
  final forecast = await forecaster.forecast(routeResult);

  // 3. JMA advisories — condition_aggregator_jma. We query at origin and
  // destination (prefecture-class resolution; intermediate-segment sweep
  // is composition-time work for a future enhancement).
  await advisoryProvider.init();
  final originAdvisories =
      await advisoryProvider.fetchActiveAdvisoriesAtPoint(
    latitude: origin.latitude,
    longitude: origin.longitude,
  );
  final destinationAdvisories =
      await advisoryProvider.fetchActiveAdvisoriesAtPoint(
    latitude: destination.latitude,
    longitude: destination.longitude,
  );

  return WinterAwareRouteReport(
    route: routeResult,
    forecast: forecast,
    originAdvisories: originAdvisories,
    destinationAdvisories: destinationAdvisories,
  );
}

/// Adapt a `routing_client_dart` `Route` to an engine-agnostic
/// `RouteResult` consumable by `route_condition_forecast`.
///
/// `routing_client_dart` exposes `polyline` as a `List<LngLat>` when the
/// request is issued with `Geometries.geojson`. We map it into the
/// engine-agnostic `LatLng` shape `route_condition_forecast` consumes.
///
/// `route_condition_forecast`'s segmenter uses maneuvers as the natural
/// segmentation unit. When [route] carries `instructions`, we map each
/// instruction to a [RouteManeuver]. When it does not (e.g. a route
/// fetched without `steps=true`), we synthesize one synthetic
/// end-to-end maneuver covering the whole shape so the forecast layer
/// still produces at least one segment for the route.
RouteResult osrmRouteToRouteResult(rcd.Route route) {
  final shape = (route.polyline ?? const <rcd.LngLat>[])
      .map((p) => LatLng(p.lat, p.lng))
      .toList(growable: false);

  final maneuvers = _maneuversFromRoute(route, shape);

  return RouteResult(
    shape: shape,
    maneuvers: maneuvers,
    totalDistanceKm: route.distance,
    totalTimeSeconds: route.duration,
    summary: 'routing_client_dart osrm route',
    engineInfo: const EngineInfo(
      name: 'osrm',
      version: 'routing_client_dart-1.0.8',
    ),
  );
}

List<RouteManeuver> _maneuversFromRoute(rcd.Route route, List<LatLng> shape) {
  final instructions = route.instructions;
  if (instructions.isNotEmpty) {
    final maneuvers = <RouteManeuver>[];
    for (var i = 0; i < instructions.length; i++) {
      final ins = instructions[i];
      maneuvers.add(RouteManeuver(
        index: i,
        instruction: ins.instruction,
        type: 'step',
        lengthKm: ins.distance,
        timeSeconds: ins.duration,
        position: LatLng(ins.location.lat, ins.location.lng),
      ));
    }
    return maneuvers;
  }
  // No per-step instructions on this route. Synthesize one end-to-end
  // maneuver so the forecast segmenter still emits a segment.
  if (shape.isEmpty) return const <RouteManeuver>[];
  return <RouteManeuver>[
    RouteManeuver(
      index: 0,
      instruction: 'route',
      type: 'depart',
      lengthKm: route.distance,
      timeSeconds: route.duration,
      position: shape.first,
    ),
  ];
}
