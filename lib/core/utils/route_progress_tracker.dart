import 'dart:math';

import '../models/route_info.dart';

/// GPS 좌표를 선택된 경로 폴리라인 위에 투영하고 진행 거리를 계산한다.
class RouteProgressTracker {
  RouteProgressTracker(List<RoutePoint> polyline)
      : polyline = List.unmodifiable(polyline) {
    _cumulativeMeters = List<double>.filled(polyline.length, 0);
    for (var i = 1; i < polyline.length; i++) {
      _cumulativeMeters[i] = _cumulativeMeters[i - 1] +
          _haversineDistance(polyline[i - 1], polyline[i]);
    }
  }

  final List<RoutePoint> polyline;
  late final List<double> _cumulativeMeters;

  double get totalMeters =>
      _cumulativeMeters.isEmpty ? 0 : _cumulativeMeters.last;

  /// [latitude], [longitude]에서 가장 가까운 경로 선분의 투영점을 찾는다.
  ///
  /// 직전 진행 거리가 있으면 짧은 GPS 역행과 비정상적인 앞쪽 점프를 억제한다.
  /// 실제 위치가 경로에서 크게 벗어나면 전역 최단 후보를 사용해 복구한다.
  RouteProgressMatch? match({
    required double latitude,
    required double longitude,
    double? previousProgressMeters,
    double maxBacktrackMeters = 20,
    double maxAdvanceMeters = 500,
  }) {
    if (polyline.length < 2) return null;

    final rawPoint = RoutePoint(latitude: latitude, longitude: longitude);
    RouteProgressMatch? globalBest;
    RouteProgressMatch? progressBest;

    for (var i = 0; i < polyline.length - 1; i++) {
      final candidate = _projectToSegment(rawPoint, i);
      if (globalBest == null ||
          candidate.distanceToRouteMeters < globalBest.distanceToRouteMeters) {
        globalBest = candidate;
      }

      if (previousProgressMeters == null ||
          (candidate.distanceFromStartMeters >=
                  previousProgressMeters - maxBacktrackMeters &&
              candidate.distanceFromStartMeters <=
                  previousProgressMeters + maxAdvanceMeters)) {
        if (progressBest == null ||
            candidate.distanceToRouteMeters <
                progressBest.distanceToRouteMeters) {
          progressBest = candidate;
        }
      }
    }

    if (progressBest == null) return globalBest;
    if (globalBest != null &&
        globalBest.distanceToRouteMeters + 30 <
            progressBest.distanceToRouteMeters) {
      return globalBest;
    }
    return progressBest;
  }

  /// 경로 시작점에서 [distanceMeters] 떨어진 지점의 진행 상태를 반환한다.
  RouteProgressMatch? matchAtDistance(double distanceMeters) {
    if (polyline.length < 2) return null;
    final distance = distanceMeters.clamp(0.0, totalMeters);

    var segmentIndex = polyline.length - 2;
    for (var i = 0; i < polyline.length - 1; i++) {
      if (distance <= _cumulativeMeters[i + 1]) {
        segmentIndex = i;
        break;
      }
    }

    final segmentStart = _cumulativeMeters[segmentIndex];
    final segmentLength = _cumulativeMeters[segmentIndex + 1] - segmentStart;
    final fraction = segmentLength <= 0
        ? 0.0
        : ((distance - segmentStart) / segmentLength).clamp(0.0, 1.0);
    final start = polyline[segmentIndex];
    final end = polyline[segmentIndex + 1];
    final snapped = RoutePoint(
      latitude: start.latitude + (end.latitude - start.latitude) * fraction,
      longitude: start.longitude + (end.longitude - start.longitude) * fraction,
    );

    return RouteProgressMatch(
      snappedPoint: snapped,
      segmentIndex: segmentIndex,
      segmentFraction: fraction,
      distanceFromStartMeters: distance,
      distanceToRouteMeters: 0,
      bearingDegrees: _bearing(start, end),
    );
  }

  /// 현재 진행점부터 [lookAheadMeters] 앞을 바라보는 경로 접선 방향이다.
  double bearingAhead(
    RouteProgressMatch match, {
    double lookAheadMeters = 15,
  }) {
    final ahead = matchAtDistance(
      min(totalMeters, match.distanceFromStartMeters + lookAheadMeters),
    );
    if (ahead == null ||
        _haversineDistance(match.snappedPoint, ahead.snappedPoint) < 0.5) {
      return match.bearingDegrees;
    }
    return _bearing(match.snappedPoint, ahead.snappedPoint);
  }

  /// 시작점부터 현재 진행점까지 회색 경로로 그릴 좌표 목록이다.
  List<RoutePoint> pointsThrough(RouteProgressMatch match) {
    final points = <RoutePoint>[
      ...polyline.take(match.segmentIndex + 1),
      match.snappedPoint,
    ];
    if (points.length == 1 && polyline.length > 1) {
      points.add(polyline[1]);
    }
    return points;
  }

  RouteProgressMatch _projectToSegment(RoutePoint point, int segmentIndex) {
    final start = polyline[segmentIndex];
    final end = polyline[segmentIndex + 1];
    final referenceLatitude =
        (point.latitude + start.latitude + end.latitude) / 3;
    final metersPerDegreeLongitude =
        111320.0 * cos(_toRadians(referenceLatitude));
    const metersPerDegreeLatitude = 111320.0;

    final pointX =
        (point.longitude - start.longitude) * metersPerDegreeLongitude;
    final pointY = (point.latitude - start.latitude) * metersPerDegreeLatitude;
    final segmentX =
        (end.longitude - start.longitude) * metersPerDegreeLongitude;
    final segmentY = (end.latitude - start.latitude) * metersPerDegreeLatitude;
    final lengthSquared = segmentX * segmentX + segmentY * segmentY;
    final fraction = lengthSquared <= 0
        ? 0.0
        : ((pointX * segmentX + pointY * segmentY) / lengthSquared)
            .clamp(0.0, 1.0);

    final snapped = RoutePoint(
      latitude: start.latitude + (end.latitude - start.latitude) * fraction,
      longitude: start.longitude + (end.longitude - start.longitude) * fraction,
    );
    final segmentMeters =
        _cumulativeMeters[segmentIndex + 1] - _cumulativeMeters[segmentIndex];

    return RouteProgressMatch(
      snappedPoint: snapped,
      segmentIndex: segmentIndex,
      segmentFraction: fraction,
      distanceFromStartMeters:
          _cumulativeMeters[segmentIndex] + segmentMeters * fraction,
      distanceToRouteMeters: _haversineDistance(point, snapped),
      bearingDegrees: _bearing(start, end),
    );
  }

  static double _haversineDistance(RoutePoint first, RoutePoint second) {
    const earthRadiusMeters = 6371000.0;
    final deltaLatitude = _toRadians(second.latitude - first.latitude);
    final deltaLongitude = _toRadians(second.longitude - first.longitude);
    final firstLatitude = _toRadians(first.latitude);
    final secondLatitude = _toRadians(second.latitude);
    final value = sin(deltaLatitude / 2) * sin(deltaLatitude / 2) +
        cos(firstLatitude) *
            cos(secondLatitude) *
            sin(deltaLongitude / 2) *
            sin(deltaLongitude / 2);
    return earthRadiusMeters * 2 * atan2(sqrt(value), sqrt(1 - value));
  }

  static double _bearing(RoutePoint from, RoutePoint to) {
    final latitude1 = _toRadians(from.latitude);
    final latitude2 = _toRadians(to.latitude);
    final deltaLongitude = _toRadians(to.longitude - from.longitude);
    final y = sin(deltaLongitude) * cos(latitude2);
    final x = cos(latitude1) * sin(latitude2) -
        sin(latitude1) * cos(latitude2) * cos(deltaLongitude);
    final degrees = atan2(y, x) * 180 / pi;
    return (degrees % 360 + 360) % 360;
  }

  static double _toRadians(double degrees) => degrees * pi / 180;
}

class RouteProgressMatch {
  const RouteProgressMatch({
    required this.snappedPoint,
    required this.segmentIndex,
    required this.segmentFraction,
    required this.distanceFromStartMeters,
    required this.distanceToRouteMeters,
    required this.bearingDegrees,
  });

  final RoutePoint snappedPoint;
  final int segmentIndex;
  final double segmentFraction;
  final double distanceFromStartMeters;
  final double distanceToRouteMeters;
  final double bearingDegrees;
}
