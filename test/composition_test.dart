/// Tests for the winter-aware composition pattern.
///
/// All tests use deterministic mocks — no network access. They verify
/// that the three composed packages (routing_client_dart,
/// condition_aggregator_jma, route_condition_forecast) integrate as
/// expected through the [composeWinterAwareRoute] entry point.
library;

import 'package:condition_aggregator/condition_aggregator.dart';
import 'package:driving_weather/driving_weather.dart';
import 'package:latlong2/latlong.dart';
import 'package:route_condition_forecast/route_condition_forecast.dart';
import 'package:routing_client_dart/routing_client_dart.dart' as rcd;
import 'package:test/test.dart';
import 'package:winter_aware_routing_example/winter_aware_routing.dart';

void main() {
  const akita = LatLng(39.7186, 140.1024);
  const kakunodate = LatLng(39.5972, 140.5586);

  group('osrmRouteToRouteResult adapter', () {
    test('preserves polyline order and lat/lng mapping', () {
      final route = rcd.Route(
        distance: 12.5,
        duration: 600.0,
        polylineEncoded: '',
        polyline: <rcd.LngLat>[
          rcd.LngLat(lng: 140.0, lat: 39.0),
          rcd.LngLat(lng: 140.1, lat: 39.1),
          rcd.LngLat(lng: 140.2, lat: 39.2),
        ],
      );
      final result = osrmRouteToRouteResult(route);

      expect(result.shape.length, 3);
      expect(result.shape[0].latitude, 39.0);
      expect(result.shape[0].longitude, 140.0);
      expect(result.shape[2].latitude, 39.2);
      expect(result.totalDistanceKm, 12.5);
      expect(result.totalTimeSeconds, 600.0);
      expect(result.engineInfo.name, 'osrm');
    });

    test('handles null polyline as empty shape', () {
      final route = rcd.Route(
        distance: 0.0,
        duration: 0.0,
        polylineEncoded: '',
        polyline: null,
      );
      final result = osrmRouteToRouteResult(route);
      expect(result.shape, isEmpty);
    });
  });

  group('composeWinterAwareRoute', () {
    test('composes route + forecast + advisories in clear weather', () async {
      final report = await composeWinterAwareRoute(
        routeFetcher: _shortMockRoute,
        advisoryProvider: _StubAdvisoryProvider(const []),
        forecastProvider: CurrentConditionsForecastProvider(
          WeatherCondition.clear(timestamp: DateTime.utc(2026, 1, 1)),
        ),
        origin: akita,
        destination: kakunodate,
      );

      expect(report.route.shape, isNotEmpty);
      expect(report.forecast.segments, isNotEmpty);
      expect(report.originAdvisories, isEmpty);
      expect(report.destinationAdvisories, isEmpty);
      expect(report.hasAnyWinterHazard, isFalse);
      expect(report.driverSummary, isNull);
    });

    test('flags hazard when weather is snowing with ice risk', () async {
      final snowing = WeatherCondition(
        precipType: PrecipitationType.snow,
        intensity: PrecipitationIntensity.heavy,
        temperatureCelsius: -3.0,
        visibilityMeters: 500.0,
        windSpeedKmh: 20.0,
        iceRisk: true,
        timestamp: DateTime.utc(2026, 1, 1),
      );
      final report = await composeWinterAwareRoute(
        routeFetcher: _shortMockRoute,
        advisoryProvider: _StubAdvisoryProvider(const []),
        forecastProvider: CurrentConditionsForecastProvider(snowing),
        origin: akita,
        destination: kakunodate,
      );

      expect(report.hasAnyWinterHazard, isTrue);
      expect(report.driverSummary, isNotNull);
      expect(report.driverSummary, contains('snow'));
      expect(report.driverSummary, contains('ice'));
    });

    test('flags hazard when JMA advisory is severe at origin', () async {
      final severeAdvisory = Advisory(
        source: AdvisorySource.jmaJapan,
        eventClass: '大雪警報',
        severity: AdvisorySeverity.severe,
        certainty: AdvisoryCertainty.observed,
        urgency: AdvisoryUrgency.immediate,
        headline: '大雪警報 — 秋田県',
        description: 'publisher verbatim text',
        areaDescription: '秋田県',
        effective: DateTime.utc(2026, 1, 1),
        expires: DateTime.utc(2026, 1, 2),
      );
      final report = await composeWinterAwareRoute(
        routeFetcher: _shortMockRoute,
        advisoryProvider: _StubAdvisoryProvider([severeAdvisory]),
        forecastProvider: CurrentConditionsForecastProvider(
          WeatherCondition.clear(timestamp: DateTime.utc(2026, 1, 1)),
        ),
        origin: akita,
        destination: kakunodate,
      );

      expect(report.originAdvisories, hasLength(1));
      expect(report.destinationAdvisories, hasLength(1));
      expect(report.hasAnyWinterHazard, isTrue);
      expect(report.driverSummary, contains('JMA advisory'));
    });

    test('moderate JMA advisory alone does not flag hazard', () async {
      final moderateAdvisory = Advisory(
        source: AdvisorySource.jmaJapan,
        eventClass: '大雪注意報',
        severity: AdvisorySeverity.moderate,
        certainty: AdvisoryCertainty.likely,
        urgency: AdvisoryUrgency.expected,
        headline: '大雪注意報 — 秋田県',
        description: 'publisher verbatim text',
        areaDescription: '秋田県',
        effective: DateTime.utc(2026, 1, 1),
        expires: DateTime.utc(2026, 1, 2),
      );
      final report = await composeWinterAwareRoute(
        routeFetcher: _shortMockRoute,
        advisoryProvider: _StubAdvisoryProvider([moderateAdvisory]),
        forecastProvider: CurrentConditionsForecastProvider(
          WeatherCondition.clear(timestamp: DateTime.utc(2026, 1, 1)),
        ),
        origin: akita,
        destination: kakunodate,
      );

      // Moderate-only advisory does not trip the hazard gate; clear
      // weather + no severe advisory + no segment hazard.
      expect(report.hasAnyWinterHazard, isFalse);
      expect(report.driverSummary, isNull);
    });

    test('init is invoked exactly once on advisory provider', () async {
      final tracker = _InitCountingAdvisoryProvider();
      await composeWinterAwareRoute(
        routeFetcher: _shortMockRoute,
        advisoryProvider: tracker,
        forecastProvider: CurrentConditionsForecastProvider(
          WeatherCondition.clear(timestamp: DateTime.utc(2026, 1, 1)),
        ),
        origin: akita,
        destination: kakunodate,
      );
      expect(tracker.initCallCount, 1);
    });

    test('attribution string is publisher-credited per source', () {
      // Sanity-check that the publisher attribution channel is wired
      // from the upstream condition_aggregator package.
      expect(
        AdvisorySource.jmaJapan.attributionString,
        contains('Japan Meteorological Agency'),
      );
    });
  });
}

Future<rcd.Route> _shortMockRoute(LatLng a, LatLng b) async {
  return rcd.Route(
    distance: 50.0,
    duration: 3600.0,
    polylineEncoded: '',
    polyline: <rcd.LngLat>[
      rcd.LngLat(lng: a.longitude, lat: a.latitude),
      rcd.LngLat(lng: (a.longitude + b.longitude) / 2,
          lat: (a.latitude + b.latitude) / 2),
      rcd.LngLat(lng: b.longitude, lat: b.latitude),
    ],
  );
}

class _StubAdvisoryProvider implements AdvisoryProvider {
  _StubAdvisoryProvider(this._advisories);
  final List<Advisory> _advisories;

  @override
  AdvisorySource get source => AdvisorySource.jmaJapan;

  @override
  Future<void> init() async {}

  @override
  Future<List<Advisory>> fetchActiveAdvisoriesAtPoint({
    required double latitude,
    required double longitude,
  }) async =>
      _advisories;
}

class _InitCountingAdvisoryProvider implements AdvisoryProvider {
  int initCallCount = 0;

  @override
  AdvisorySource get source => AdvisorySource.jmaJapan;

  @override
  Future<void> init() async {
    initCallCount++;
  }

  @override
  Future<List<Advisory>> fetchActiveAdvisoriesAtPoint({
    required double latitude,
    required double longitude,
  }) async =>
      const <Advisory>[];
}
