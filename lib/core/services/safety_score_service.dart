import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

import '../constants/app_constants.dart';
import '../models/route_info.dart';
import '../models/speed_bump.dart';
import 'speed_bump_database.dart';

/// 안심점수 산출 서비스
///
/// 알고리즘:
///   안심점수 = 100 - Σ(일반 방지턱 충격점수) - Σ(밀집지역 주행거리 감점)
///
///   일반 방지턱: impactScore 그대로 감점
///   밀집지역 (impactScore=0, penaltyPerMeter>0):
///     penaltyPerMeter × 주행거리, 최대 clusterCount
///   가상형 (둘 다 0): 감점 없음
///
/// 경로 선택:
///   1. 모든 경로의 안심점수를 계산
///   2. 최단시간 경로 = "최단경로" (무조건 포함)
///   3. 최단시간의 15% 이내 경로 중 안심점수 최고 = "안심경로"
///   4. 항상 [안심경로, 최단경로] 2개를 반환 (동일 경로여도 2개)
///
/// 자동차전용도로:
///   isExpressway == true인 경로는 안심점수 산출에서 방지턱 무시
class SafetyScoreService {
  final SpeedBumpDatabase _bumpDb;

  SafetyScoreService(this._bumpDb);

  /// 다중 경로에 대해 안심점수를 계산하고 안심경로 + 최단경로 2개를 반환
  ///
  /// [routes] Kakao REST API에서 반환된 다중 경로
  /// [timeFilterRatio] 시간 필터 비율 (기본 1.15 = 15%)
  /// 반환: 항상 2개 [안심경로, 최단경로]. 같은 경로여도 2개 반환.
  Future<List<RouteInfo>> rankRoutes({
    required List<RouteInfo> routes,
    double timeFilterRatio = AppConstants.defaultTimeFilterRatio,
  }) async {
    if (routes.isEmpty) return [];

    // 1. 모든 경로의 안심점수 계산
    final scoredRoutes = <RouteInfo>[];
    for (final route in routes) {
      scoredRoutes.add(await _calculateSafetyScore(route));
    }

    // 2. 최단시간 경로 (필터 기준이자 그 자체로 "최단경로")
    final fastestRoute = scoredRoutes.reduce(
      (a, b) => a.durationSeconds <= b.durationSeconds ? a : b,
    );
    final maxDuration = (fastestRoute.durationSeconds * timeFilterRatio).ceil();

    // 3. 15% 시간 필터 — 안심경로 후보군에만 적용한다.
    //    최단경로는 자기 자신이 기준이므로 필터 대상이 아니다.
    final filtered = scoredRoutes
        .where((r) => r.durationSeconds <= maxDuration)
        .toList();

    // 필터 후 경로가 없으면 최단 경로로 채운다 (발생하기 어려운 안전장치)
    if (filtered.isEmpty) {
      return [
        fastestRoute.copyWith(isSafeRoute: true),
        fastestRoute.copyWith(isSafeRoute: false),
      ];
    }

    // 4. 필터 통과 경로 중 안심점수 최고 = 안심경로
    final safestRoute = filtered.reduce(
      (a, b) => a.safetyScore >= b.safetyScore ? a : b,
    );

    if (kDebugMode) {
      debugPrint(
          '안심경로: ${safestRoute.routeId}, ${safestRoute.formattedDuration}, 안심${safestRoute.safetyScore.toStringAsFixed(0)}점');
      debugPrint(
          '최단경로: ${fastestRoute.routeId}, ${fastestRoute.formattedDuration}, 안심${fastestRoute.safetyScore.toStringAsFixed(0)}점');
      debugPrint('동일경로: ${safestRoute.routeId == fastestRoute.routeId}');
    }

    // 5. 항상 2개 반환: [안심경로, 최단경로]
    return [
      safestRoute.copyWith(isSafeRoute: true),
      fastestRoute.copyWith(isSafeRoute: false),
    ];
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
    final bumpMatches = await _findBumpsAlongRoute(route.polyline);

    double totalImpact = 0.0;

    // 1) 일반 방지턱: impactScore 그대로 합산
    for (final match in bumpMatches) {
      if (match.bump.impactScore > 0) {
        totalImpact += match.bump.impactScore;
      }
    }

    // 2) 밀집지역 방지턱: impactScore == 0 && penaltyPerMeter > 0
    //    개별 충격이 아니라 해당 도로를 주행하는 거리에 비례해 감점하되,
    //    그 밀집지역의 방지턱 총 개수(clusterCount)를 넘지 않는다.
    final denseGroups = <String, List<_BumpMatch>>{};
    for (final match in bumpMatches) {
      if (match.bump.impactScore == 0 && match.bump.penaltyPerMeter > 0) {
        // '중앙로' 같은 도로명은 여러 지자체에 존재하므로 시군구를 키에 포함한다.
        final key = '${match.bump.sigungu}|${match.bump.roadName}';
        denseGroups.putIfAbsent(key, () => []).add(match);
      }
    }

    for (final group in denseGroups.values) {
      double driveDistance = 0.0;
      for (final m in group) {
        driveDistance += m.segmentDistance;
      }
      final penaltyPerMeter = group.first.bump.penaltyPerMeter;
      // 같은 도로에서도 clusterCount가 다를 수 있어 그룹 내 최댓값을 상한으로 쓴다.
      final maxCluster = group
          .map((m) => m.bump.clusterCount)
          .reduce((a, b) => a > b ? a : b);
      totalImpact +=
          (penaltyPerMeter * driveDistance).clamp(0.0, maxCluster.toDouble());
    }

    final safetyScore =
        (AppConstants.maxSafetyScore - totalImpact).clamp(0.0, 100.0);

    return route.copyWith(
      bumpsOnRoute: bumpMatches.map((m) => m.bump).toList(),
      safetyScore: safetyScore,
    );
  }

  /// 경로 polyline 위의 방지턱 탐색
  ///
  /// 경로의 각 세그먼트에 대해 방지턱이 matchRadius 내에 있는지 확인.
  /// 바운딩 박스로 1차 필터 → 세그먼트-포인트 거리로 2차 필터
  Future<List<_BumpMatch>> _findBumpsAlongRoute(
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
    final matched = <_BumpMatch>[];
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
          // 밀집지역 감점은 해당 구간 주행거리에 비례하므로 세그먼트 길이를 기록한다.
          final segLen = _haversineDistance(
            polyline[i].latitude,
            polyline[i].longitude,
            polyline[i + 1].latitude,
            polyline[i + 1].longitude,
          );
          matched.add(_BumpMatch(bump: bump, segmentDistance: segLen));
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

/// 매칭된 방지턱과 해당 세그먼트 주행 거리
class _BumpMatch {
  final SpeedBump bump;
  final double segmentDistance; // 방지턱이 매칭된 폴리라인 세그먼트의 길이 (미터)

  _BumpMatch({required this.bump, required this.segmentDistance});
}
