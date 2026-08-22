import 'package:dolbom_navigation/core/models/route_info.dart';
import 'package:dolbom_navigation/core/utils/route_progress_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const route = [
    RoutePoint(latitude: 37.0, longitude: 127.0),
    RoutePoint(latitude: 37.0, longitude: 127.001),
    RoutePoint(latitude: 37.001, longitude: 127.001),
  ];

  test('GPS 좌표를 가장 가까운 경로 선분에 투영한다', () {
    final tracker = RouteProgressTracker(route);
    final match = tracker.match(
      latitude: 37.00002,
      longitude: 127.0005,
    );

    expect(match, isNotNull);
    expect(match!.segmentIndex, 0);
    expect(match.snappedPoint.latitude, closeTo(37.0, 1e-8));
    expect(match.snappedPoint.longitude, closeTo(127.0005, 1e-6));
    expect(match.distanceToRouteMeters, closeTo(2.22, 0.15));
    expect(match.bearingDegrees, closeTo(90, 0.1));
  });

  test('진행 거리는 단조롭게 조회하고 지나간 경로 좌표를 만든다', () {
    final tracker = RouteProgressTracker(route);
    final halfway = tracker.matchAtDistance(tracker.totalMeters * 0.75)!;
    final passed = tracker.pointsThrough(halfway);

    expect(halfway.segmentIndex, 1);
    expect(passed.first, route.first);
    expect(passed.last, halfway.snappedPoint);
    expect(passed.length, 3);
  });

  test('선회 직전에는 앞쪽 경로를 바라보는 방위각을 계산한다', () {
    final tracker = RouteProgressTracker(route);
    final beforeTurn = tracker.matchAtDistance(
      tracker.totalMeters * 0.42,
    )!;
    final bearing = tracker.bearingAhead(beforeTurn, lookAheadMeters: 30);

    expect(bearing, greaterThan(0));
    expect(bearing, lessThan(90));
  });
}
