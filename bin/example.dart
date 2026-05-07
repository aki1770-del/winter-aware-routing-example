/// Runnable demonstration of the winter-aware composition pattern.
///
/// This example uses a mocked route fetcher and mocked providers so it
/// runs offline with deterministic output. To use against live services:
///
///   - replace [_mockRouteFetcher] with a closure that calls
///     `RoutingManager.getRoute(request: OSRMRequest.route(...))` from
///     `routing_client_dart` (it will hit the public OSRM endpoint).
///   - replace [_MockAdvisoryProvider] with `JmaAdvisoryProvider(
///         userAgent: 'YourApp/1.0 (contact)')` from
///     `condition_aggregator_jma` (it will hit the JMA atom feed).
///   - construct a `CurrentConditionsForecastProvider(weatherCondition)`
///     or your own [ForecastProvider].
///
/// The composition function `composeWinterAwareRoute` is unchanged
/// between mocked and live runs — that is the demonstrated pattern.
library;

import 'package:condition_aggregator/condition_aggregator.dart';
import 'package:driving_weather/driving_weather.dart';
import 'package:latlong2/latlong.dart';
import 'package:route_condition_forecast/route_condition_forecast.dart';
import 'package:routing_client_dart/routing_client_dart.dart' as rcd;
import 'package:winter_aware_routing_example/winter_aware_routing.dart';

Future<void> main() async {
  // Akita station (39.7186, 140.1024) → Kakunodate station
  // (39.5972, 140.5586) — a roughly 50 km route in northern Japan, the
  // kind of corridor where unexpected snow / 大雪注意報 conditions
  // matter to the driver.
  const origin = LatLng(39.7186, 140.1024);
  const destination = LatLng(39.5972, 140.5586);

  // Snowing weather snapshot — exercise the hazard-detection path.
  final snowingNow = WeatherCondition(
    precipType: PrecipitationType.snow,
    intensity: PrecipitationIntensity.moderate,
    temperatureCelsius: -2.0,
    visibilityMeters: 800.0,
    windSpeedKmh: 15.0,
    iceRisk: true,
    timestamp: DateTime.now().toUtc(),
  );

  final report = await composeWinterAwareRoute(
    routeFetcher: _mockRouteFetcher,
    advisoryProvider: _MockAdvisoryProvider.snowAdvisoryAtAkita(),
    forecastProvider: CurrentConditionsForecastProvider(snowingNow),
    origin: origin,
    destination: destination,
  );

  print('=== Winter-aware route report (mocked) ===');
  print('Route: ${report.route}');
  print('Segments: ${report.forecast.segments.length}');
  print('Origin advisories: ${report.originAdvisories.length}');
  print('Destination advisories: ${report.destinationAdvisories.length}');
  print('Has winter hazard: ${report.hasAnyWinterHazard}');
  if (report.driverSummary != null) {
    print('Driver summary: ${report.driverSummary}');
  }
  for (final advisory in report.originAdvisories) {
    print('  - JMA at origin: ${advisory.eventClass} '
        '[${advisory.severity.name}]');
  }
}

/// Mock route fetcher — returns a deterministic short route.
///
/// In a live integration this is a closure invoking
/// `RoutingManager.getRoute(request: OSRMRequest.route(...))`.
Future<rcd.Route> _mockRouteFetcher(LatLng origin, LatLng destination) async {
  final polyline = <rcd.LngLat>[
    rcd.LngLat(lng: origin.longitude, lat: origin.latitude),
    rcd.LngLat(lng: 140.2150, lat: 39.6800),
    rcd.LngLat(lng: 140.3300, lat: 39.6450),
    rcd.LngLat(lng: 140.4400, lat: 39.6200),
    rcd.LngLat(lng: destination.longitude, lat: destination.latitude),
  ];
  return rcd.Route(
    distance: 52.0, // km
    duration: 3600.0, // sec
    polylineEncoded: '',
    polyline: polyline,
  );
}

/// Mock advisory provider — returns one JMA-class snow advisory at the
/// Akita prefecture point.
class _MockAdvisoryProvider implements AdvisoryProvider {
  _MockAdvisoryProvider._(this._advisories);

  factory _MockAdvisoryProvider.snowAdvisoryAtAkita() {
    return _MockAdvisoryProvider._([
      Advisory(
        source: AdvisorySource.jmaJapan,
        eventClass: '大雪注意報',
        severity: AdvisorySeverity.moderate,
        certainty: AdvisoryCertainty.likely,
        urgency: AdvisoryUrgency.expected,
        headline: '大雪注意報 — 秋田県',
        description: 'JMA publisher description text relayed verbatim by '
            'the adapter; integrator HMI should render publisher wording '
            'as-is.',
        areaDescription: '秋田県',
        effective: DateTime.now().toUtc(),
        expires: DateTime.now().toUtc().add(const Duration(hours: 12)),
      ),
    ]);
  }

  final List<Advisory> _advisories;

  @override
  AdvisorySource get source => AdvisorySource.jmaJapan;

  @override
  Future<void> init() async {}

  @override
  Future<List<Advisory>> fetchActiveAdvisoriesAtPoint({
    required double latitude,
    required double longitude,
  }) async {
    // Return advisories only for the origin prefecture (Akita ~39.7N).
    if (latitude > 39.65) return _advisories;
    return const <Advisory>[];
  }
}
