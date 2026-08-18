import 'dart:math';

import '../constants/app_constants.dart';
import '../models/route_info.dart';
import '../models/speed_bump.dart';
import 'speed_bump_database.dart';

/// 안심점수 산출 서비스
///
/// 알고리즘:
///   안심점수 = 100 - Σ(경로 위 방지턱들의 충격점수)
///
/// 15% 시간 필터:
///   최단 경로 대비 timeFilterRatio 배 초과 소요 경로 제외
///
/// 자동차전용도로:
///   isExpressway == true인 경로는 안심점수 산출에서 방지턱 무시
class SafetyScoreService {
  final SpeedBumpDatabase _bumpDb;

  SafetyScoreService(this._bumpDb);

  /// 다중 경로에 대해 안심점수를 계산하고 순위 정렬
  ///
  /// [routes] Kakao SDK에서 반환된 다중 경로
  /// [timeFilterRatio] 시간 필터 비율 (기본 1.15 = 15%)
  /// 반환: 안심점수가 부여된 경로 리스트 (안심 경로가 첫 번째)
  Future<List<RouteInfo>> rankRoutes({
    required List<RouteInfo> routes,
    double timeFilterRatio = AppConstants.defaultTimeFilterRatio,
  }) async {
    if (routes.isEmpty) return [];

    // 1. 최단 경로 찾기
    final shortestRoute = routes.reduce(
      (a, b) => a.durationSeconds <= b.durationSeconds ? a : b,
    );
    final maxDuration =
        (shortestRoute.durationSeconds * timeFilterRatio).ceil();

    // 2. 시간 필터 적용
    final filteredRoutes = routes
        .where((r) => r.durationSeconds <= maxDuration)
        .toList();

    // 필터 후 경로가 없으면 최단 경로만 반환
    if (filteredRoutes.isEmpty) {
      final scored = await _calculateSafetyScore(shortestRoute);
      return [scored.copyWith(isSafeRoute: true)];
    }

    // 3. 각 경로의 안심점수 계산
    final scoredRoutes = <RouteInfo>[];
    for (final route in filteredRoutes) {
      final scored = await _calculateSafetyScore(route);
      scoredRoutes.add(scored);
    }

    // 4. 안심점수 내림차순 정렬
    scoredRoutes.sort((a, b) => b.safetyScore.compareTo(a.safetyScore));

    // 5. 최고 점수 경로를 안심 경로로 마킹
    if (scoredRoutes.isNotEmpty) {
      scoredRoutes[0] = scoredRoutes[0].copyWith(isSafeRoute: true);
    }

    return scoredRoutes;
  }

  /// 단일 경로의 안심점수 계산
  Future<RouteInfo> _calculateSafetyScore(RouteInfo route) async {
    // 자동차전용도로인 경우 방지턱 무시 (설계 원칙 #6)
    if (route.isExpressway) {
      return route.copyWith(
        safetyScore: AppConstants.maxSafetyScore,
        bumpsOnRoute: [],
      );
    }

    // 경로 polyline에서 방지턱 탐색
    final bumpsOnRoute = await _findBumpsAlongRoute(route.polyline);

    // 안심점수 = 100 - Σ(충격점수)
    double totalImpact = 0.0;
    for (final bump in bumpsOnRoute) {
      totalImpact += bump.impactScore;
    }

    final safetyScore =
        (AppConstants.maxSafetyScore - totalImpact).clamp(0.0, 100.0);

    return route.copyWith(
      bumpsOnRoute: bumpsOnRoute,
      safetyScore: safetyScore,
    );
  }

  /// 경로 polyline 위의 방지턱 탐색
  ///
  /// 경로의 각 세그먼트에 대해 방지턱이 matchRadius 내에 있는지 확인.
  /// 바운딩 박스로 1차 필터 → 세그먼트-포인트 거리로 2차 필터
  Future<List<SpeedBump>> _findBumpsAlongRoute(
    List<RoutePoint> polyline,
  ) async {
    if (polyline.isEmpty) return [];

    // 경로 전체 바운딩 박스 계산 (여유 포함)
    double minLat = double.infinity;
    double maxLat = -double.infinity;
    double minLng = double.infinity;
    double maxLng = -double.infinity;

    for (final p in polyline) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }

    // 바운딩 박스를 매칭 반경만큼 확장
    const bufferDeg = 0.0005; // 약 55m
    minLat -= bufferDeg;
    maxLat += bufferDeg;
    minLng -= bufferDeg;
    maxLng += bufferDeg;

    // 1차: 바운딩 박스 내 방지턱 후보 조회
    final candidates = await _bumpDb.findInBoundingBox(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
    );

    if (candidates.isEmpty) return [];

    // 2차: 경로 세그먼트와의 실제 거리 계산
    final matched = <SpeedBump>[];
    final matchedIds = <int?>{};

    for (final bump in candidates) {
      if (matchedIds.contains(bump.id)) continue;

      for (int i = 0; i < polyline.length - 1; i++) {
        final dist = _distanceToSegment(
          bump.latitude,
          bump.longitude,
          polyline[i].latitude,
          polyline[i].longitude,
          polyline[i + 1].latitude,
          polyline[i + 1].longitude,
        );

        if (dist <= AppConstants.bumpMatchRadiusMeters) {
          matched.add(bump);
          matchedIds.add(bump.id);
          break;
        }
      }
    }

    return matched;
  }

  /// 점(px, py)에서 선분(ax,ay)-(bx,by)까지의 거리 (미터)
  double _distanceToSegment(
    double px,
    double py,
    double ax,
    double ay,
    double bx,
    double by,
  ) {
    final dx = bx - ax;
    final dy = by - ay;
    final lenSq = dx * dx + dy * dy;

    double t;
    if (lenSq == 0) {
      t = 0;
    } else {
      t = ((px - ax) * dx + (py - ay) * dy) / lenSq;
      t = t.clamp(0.0, 1.0);
    }

    final nearestLat = ax + t * dx;
    final nearestLng = ay + t * dy;

    return _haversineDistance(px, py, nearestLat, nearestLng);
  }

  /// Haversine 공식으로 두 좌표 간 거리 (미터)
  double _haversineDistance(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const R = 6371000.0; // 지구 반경 (m)
    final dLat = _toRad(lat2 - lat1);
    final dLng = _toRad(lng2 - lng1);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_toRad(lat1)) * cos(_toRad(lat2)) * sin(dLng / 2) * sin(dLng / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return R * c;
  }

  double _toRad(double deg) => deg * pi / 180.0;
}
