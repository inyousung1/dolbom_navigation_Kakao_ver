import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import '../models/route_info.dart';
import '../models/speed_bump.dart';

/// T-map 백엔드 API 클라이언트
///
/// Railway에 배포된 FastAPI 백엔드를 호출하여 T-map 기반 다중 경로 + 방지턱 매칭
/// 결과를 받아온다. 기존 KakaoDirectionsService + SafetyScoreService를 대체한다.
///
/// 백엔드가 여러 searchOption으로 다양한 경로를 탐색하고, 방지턱 DB 매칭 및
/// 안심점수 산출까지 처리하므로 클라이언트에서는 결과만 RouteInfo로 변환하면 된다.
class BackendRouteService {
  BackendRouteService({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  /// 백엔드 base URL. .env의 API_BASE_URL을 우선 사용하고, 없으면 개발용 fallback.
  String get _baseUrl =>
      dotenv.env['API_BASE_URL'] ??
      'https://api-production-f538.up.railway.app';

  /// 다중 경로 탐색 (백엔드 POST /api/routes/recommend)
  ///
  /// 백엔드가 T-map API로 여러 경로를 탐색하고, 방지턱 매칭 및 점수 산출 후
  /// 추천경로·최단경로를 지정하여 반환한다.
  ///
  /// 반환: 항상 [안심경로, 최단경로] 2개. 동일 경로여도 2개 반환.
  Future<List<RouteInfo>> searchRoutes({
    required double startLat,
    required double startLng,
    required double endLat,
    required double endLng,
  }) async {
    final url = '$_baseUrl/api/routes/recommend';

    if (kDebugMode) {
      debugPrint('[Backend] 경로 요청: ($startLat,$startLng) → ($endLat,$endLng)');
    }

    try {
      final response = await _dio.post(
        url,
        data: {
          'origin': {'lat': startLat, 'lon': startLng},
          'destination': {'lat': endLat, 'lon': endLng},
        },
        options: Options(
          headers: {'Content-Type': 'application/json'},
          receiveTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(seconds: 10),
        ),
      );

      final data = response.data;
      if (data is! Map<String, dynamic>) {
        debugPrint('[Backend] 예상과 다른 응답 형식');
        return [];
      }

      final candidates = data['candidates'];
      if (candidates is! List || candidates.isEmpty) {
        debugPrint('[Backend] 후보 경로 없음');
        return [];
      }

      final recommendedId = data['recommended_route_id'] as String?;
      final fastestId = data['fastest_route_id'] as String?;

      // 안심경로가 어떻게 만들어졌는지: "schoolzone" | "detour" | "none"
      final alternativeKind = data['alternative_kind'] as String? ?? 'none';
      // 스쿨존 회피 경로는 안심점수와 무관하게 채택하므로 점수를 표시하지 않는다.
      final showSafetyScore = data['show_safety_score'] as bool? ?? true;
      // 최단경로 카드에 덧붙일 문구 (예: "스쿨존이 많아요")
      final shortestNote = data['shortest_route_note'] as String?;

      if (kDebugMode) {
        debugPrint('[Backend] 후보 ${candidates.length}개, '
            '추천=$recommendedId, 최단=$fastestId, '
            '대안=$alternativeKind, 점수표시=$showSafetyScore');
      }

      // 후보 경로를 RouteInfo로 변환
      final allRoutes = <RouteInfo>[];
      for (final candidate in candidates) {
        if (candidate is! Map<String, dynamic>) continue;
        final parsed = _parseCandidate(candidate);
        if (parsed != null) allRoutes.add(parsed);
      }

      if (allRoutes.isEmpty) {
        debugPrint('[Backend] 파싱된 경로 없음');
        return [];
      }

      // 추천경로(안심) 찾기
      RouteInfo? safeRoute;
      if (recommendedId != null) {
        safeRoute = allRoutes.cast<RouteInfo?>().firstWhere(
              (r) => r!.routeId == recommendedId,
              orElse: () => null,
            );
      }
      // 추천경로가 없으면 점수 최고 경로를 안심경로로
      safeRoute ??= allRoutes.reduce(
        (a, b) => a.safetyScore >= b.safetyScore ? a : b,
      );

      // 최단경로 찾기
      RouteInfo? fastRoute;
      if (fastestId != null) {
        fastRoute = allRoutes.cast<RouteInfo?>().firstWhere(
              (r) => r!.routeId == fastestId,
              orElse: () => null,
            );
      }
      // 최단경로가 없으면 시간 최소 경로를 최단경로로
      fastRoute ??= allRoutes.reduce(
        (a, b) => a.durationSeconds <= b.durationSeconds ? a : b,
      );

      if (kDebugMode) {
        debugPrint('[Backend] 안심: ${safeRoute.routeId} '
            '(${safeRoute.formattedDuration}, 점수${safeRoute.safetyScore.toStringAsFixed(0)})');
        debugPrint('[Backend] 최단: ${fastRoute.routeId} '
            '(${fastRoute.formattedDuration}, 점수${fastRoute.safetyScore.toStringAsFixed(0)})');
      }

      // 항상 [안심경로, 최단경로] 2개 반환
      return [
        safeRoute.copyWith(
          isSafeRoute: true,
          showSafetyScore: showSafetyScore,
          isSchoolzoneAvoid: alternativeKind == 'schoolzone',
        ),
        fastRoute.copyWith(
          isSafeRoute: false,
          showSafetyScore: showSafetyScore,
          note: shortestNote,
        ),
      ];
    } on DioException catch (e) {
      debugPrint('[Backend] API 호출 실패: '
          '${e.response?.statusCode} ${e.response?.data ?? e.message}');
      return [];
    } catch (e) {
      debugPrint('[Backend] 예외: $e');
      return [];
    }
  }

  /// 백엔드 CandidateRoute → RouteInfo 변환
  RouteInfo? _parseCandidate(Map<String, dynamic> candidate) {
    final id = candidate['id'] as String? ?? '';
    final score = (candidate['score'] as num?)?.toDouble() ?? 0.0;

    // summary 파싱
    final summary = candidate['summary'];
    if (summary is! Map<String, dynamic>) return null;

    final totalDistanceM =
        (summary['total_distance_m'] as num?)?.toDouble() ?? 0.0;
    final totalTimeS = (summary['total_time_s'] as num?)?.toDouble() ?? 0.0;

    // polyline 파싱: [{lat, lon}, ...]
    final polylineRaw = candidate['polyline'];
    if (polylineRaw is! List || polylineRaw.isEmpty) return null;

    final polyline = <RoutePoint>[];
    for (final point in polylineRaw) {
      if (point is! Map<String, dynamic>) continue;
      final lat = (point['lat'] as num?)?.toDouble();
      final lon = (point['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      polyline.add(RoutePoint(latitude: lat, longitude: lon));
    }

    if (polyline.length < 2) return null;

    // matched_bumps → SpeedBump 리스트 변환
    final matchedBumps = candidate['matched_bumps'];
    final bumpsOnRoute = <SpeedBump>[];
    if (matchedBumps is List) {
      for (final bump in matchedBumps) {
        if (bump is! Map<String, dynamic>) continue;
        final parsed = _parseBump(bump);
        if (parsed != null) bumpsOnRoute.add(parsed);
      }
    }

    return RouteInfo(
      routeId: id,
      polyline: polyline,
      durationSeconds: totalTimeS.round(),
      distanceMeters: totalDistanceM.round(),
      bumpsOnRoute: bumpsOnRoute,
      safetyScore: score.clamp(0.0, 100.0),
    );
  }

  /// 백엔드 BumpMatch → SpeedBump 변환
  SpeedBump? _parseBump(Map<String, dynamic> bump) {
    final lat = (bump['lat'] as num?)?.toDouble();
    final lon = (bump['lon'] as num?)?.toDouble();
    if (lat == null || lon == null) return null;

    final bumpTypeStr = bump['bump_type'] as String? ?? '';
    final heightCm = (bump['height_cm'] as num?)?.toDouble() ?? 0.0;
    final widthCm = (bump['width_cm'] as num?)?.toDouble() ?? 0.0;
    final impactScore = (bump['impact_score'] as num?)?.toDouble() ?? 0.0;
    final continuousYn = bump['continuous_yn'] as String? ?? 'N';
    final densityCount = bump['density_count'] as int? ?? 1;
    final roadName = bump['road_name'] as String? ?? '';
    final address = bump['address'] as String? ?? '';

    return SpeedBump(
      id: bump['id'] as int?,
      sido: '', // 백엔드 응답에 시도 정보 없음
      sigungu: '', // 백엔드 응답에 시군구 정보 없음
      roadName: roadName,
      address: address,
      type: _parseBumpType(bumpTypeStr),
      heightCm: heightCm,
      widthCm: widthCm,
      latitude: lat,
      longitude: lon,
      isContinuous: continuousYn == 'Y',
      hasSidewalkSep: false, // 백엔드 응답에 없음
      clusterCount: densityCount,
      slopeDegree: 0.0, // 백엔드 응답에 없음
      impactScore: impactScore,
      penaltyPerMeter: 0.0, // 백엔드가 이미 점수 산출 완료
    );
  }

  /// 문자열 → BumpType 열거형 변환
  BumpType _parseBumpType(String typeStr) {
    switch (typeStr.toLowerCase()) {
      case '원호형':
      case 'arc':
        return BumpType.arc;
      case '사다리꼴형':
      case 'trapezoid':
        return BumpType.trapezoid;
      case '볼록형':
      case 'convex':
        return BumpType.convex;
      case '가상형':
      case 'virtual':
        return BumpType.virtual_;
      default:
        return BumpType.other;
    }
  }
}
