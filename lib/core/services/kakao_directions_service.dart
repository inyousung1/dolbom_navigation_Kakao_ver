import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import '../models/route_info.dart';

/// 카카오 모빌리티 REST Directions API 클라이언트
///
/// KNSDK는 경로 좌표(polyline)를 외부로 노출하지 않으므로, 방지턱 매칭에
/// 필요한 좌표는 REST API에서 가져온다. KNSDK는 실주행 턴바이턴 안내 전용.
///
/// 비용: 일 10,000건 무료, 초과 시 건당 8원.
class KakaoDirectionsService {
  KakaoDirectionsService({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  static const String _baseUrl =
      'https://apis-navi.kakaomobility.com/v1/directions';

  /// 고속도로/자동차전용도로 판별용 도로명 패턴.
  /// road 객체에 도로 종별 코드가 없어 도로명과 통행료로 판별한다.
  static final RegExp _expresswayNamePattern =
      RegExp('고속도로|자동차전용|도시고속');

  /// 다중 경로 탐색
  ///
  /// 두 번 호출한다 (1회 탐색 = API 2건):
  ///   1) RECOMMEND — 최단경로 후보
  ///   2) MAIN_ROAD + avoid=schoolzone — 안심경로 후보.
  ///      큰도로 우선으로 골목·주택가를 피하고 어린이보호구역을 회피한다.
  ///      DISTANCE는 시간을 크게 희생해(실측 +56%) 15% 필터에 항상 걸리므로 쓰지 않는다.
  ///
  /// [startLat], [startLng] 출발지 좌표 (위도, 경도)
  /// [endLat], [endLng] 도착지 좌표
  /// 반환: 중복이 제거된 경로 목록 (보통 2~3개)
  Future<List<RouteInfo>> searchRoutes({
    required double startLat,
    required double startLng,
    required double endLat,
    required double endLng,
  }) async {
    final apiKey = dotenv.env['KAKAO_REST_API_KEY'] ?? '';
    if (apiKey.isEmpty) {
      debugPrint('[Directions] KAKAO_REST_API_KEY가 설정되지 않았습니다.');
      return [];
    }

    // 주의: 카카오 REST API는 경도,위도(lng,lat) 순서다.
    final origin = '$startLng,$startLat';
    final destination = '$endLng,$endLat';
    final headers = Options(headers: {'Authorization': 'KakaoAK $apiKey'});

    if (kDebugMode) {
      debugPrint(
          '[Directions] 요청: origin=$origin destination=$destination');
    }

    final routes = <RouteInfo>[];

    // ── 1차 호출: RECOMMEND (최단경로 후보) ──
    await _request(
      headers: headers,
      query: {
        'origin': origin,
        'destination': destination,
        'priority': 'RECOMMEND',
        'alternatives': 'true',
      },
      routes: routes,
      prefix: 'recommend',
      label: 'RECOMMEND',
    );
    if (kDebugMode) {
      debugPrint('[Directions] RECOMMEND 경로 수: ${routes.length}');
    }

    // ── 2차 호출: MAIN_ROAD + schoolzone 회피 (안심경로 후보) ──
    final ok = await _request(
      headers: headers,
      query: {
        'origin': origin,
        'destination': destination,
        'priority': 'MAIN_ROAD',
        'avoid': 'schoolzone',
        'alternatives': 'true',
      },
      routes: routes,
      prefix: 'safe',
      label: 'MAIN_ROAD+avoid',
    );

    // avoid 파라미터가 거부되는 경우를 대비한 fallback
    if (!ok) {
      await _request(
        headers: headers,
        query: {
          'origin': origin,
          'destination': destination,
          'priority': 'MAIN_ROAD',
          'alternatives': 'true',
        },
        routes: routes,
        prefix: 'safe',
        label: 'MAIN_ROAD (avoid 없이 재시도)',
      );
    }

    if (kDebugMode) {
      debugPrint(
          '[Directions] +MAIN_ROAD(avoid=schoolzone) 후 총 경로 수: ${routes.length}');
      for (final r in routes) {
        debugPrint(
            '  ${r.routeId}: ${r.formattedDistance}, ${r.formattedDuration}, 폴리라인 ${r.polyline.length}점, 고속도로=${r.isExpressway}');
      }
    }

    return routes;
  }

  /// 한 번의 API 호출을 수행하고 결과를 [routes]에 병합한다.
  /// 호출 자체가 성공했으면 true (경로가 0개여도 true), 실패하면 false.
  Future<bool> _request({
    required Options headers,
    required Map<String, dynamic> query,
    required List<RouteInfo> routes,
    required String prefix,
    required String label,
  }) async {
    try {
      final response =
          await _dio.get(_baseUrl, options: headers, queryParameters: query);
      _addParsedRoutes(response.data, routes, prefix);
      return true;
    } on DioException catch (e) {
      debugPrint(
          '[Directions] 경로 탐색 실패 ($label): ${e.response?.statusCode} ${e.response?.data ?? e.message}');
      return false;
    } catch (e) {
      debugPrint('[Directions] 경로 파싱 예외 ($label): $e');
      return false;
    }
  }

  /// API 응답에서 경로를 파싱하여 [routes]에 추가 (중복 제거)
  void _addParsedRoutes(
    dynamic responseData,
    List<RouteInfo> routes,
    String prefix,
  ) {
    if (responseData is! Map || responseData['routes'] is! List) {
      debugPrint('[Directions] 예상과 다른 응답 형식: $responseData');
      return;
    }

    final routesList = responseData['routes'] as List;
    for (var i = 0; i < routesList.length; i++) {
      final raw = routesList[i];
      if (raw is! Map) continue;
      final routeData = raw.cast<String, dynamic>();

      final resultCode = routeData['result_code'] as int? ?? -1;
      if (resultCode != 0) {
        debugPrint(
            '[Directions] 경로 실패 code=$resultCode msg=${routeData['result_msg']}');
        continue;
      }

      final parsed = _parseRoute(routeData, '${prefix}_$i');
      if (parsed == null) continue; // 빈 폴리라인 등

      // 중복 경로 제거 (거리+시간이 동일하면 같은 경로)
      final isDuplicate = routes.any((r) =>
          r.distanceMeters == parsed.distanceMeters &&
          r.durationSeconds == parsed.durationSeconds);
      if (!isDuplicate) routes.add(parsed);
    }
  }

  /// API 응답에서 RouteInfo 파싱. 폴리라인이 비면 null.
  RouteInfo? _parseRoute(Map<String, dynamic> routeData, String routeId) {
    final summary = (routeData['summary'] as Map?)?.cast<String, dynamic>();
    final sections = routeData['sections'];
    if (summary == null || sections is! List) return null;

    // 전체 폴리라인 추출: sections → roads → vertexes
    final polyline = <RoutePoint>[];
    var hasExpressway = false;

    for (final section in sections) {
      if (section is! Map) continue;
      final roads = section['roads'];
      if (roads is! List) continue;

      for (final road in roads) {
        if (road is! Map) continue;

        final roadName = road['name'];
        if (roadName is String && _expresswayNamePattern.hasMatch(roadName)) {
          hasExpressway = true;
        }

        final vertexes = road['vertexes'];
        if (vertexes is! List) continue;

        // vertexes는 [lng1, lat1, lng2, lat2, ...] 평탄 배열
        for (var j = 0; j + 1 < vertexes.length; j += 2) {
          final lng = vertexes[j];
          final lat = vertexes[j + 1];
          if (lng is! num || lat is! num) continue;

          final latD = lat.toDouble();
          final lngD = lng.toDouble();

          // 인접 road 구간의 끝점/시작점이 겹치므로 연속 중복은 건너뛴다
          if (polyline.isNotEmpty &&
              polyline.last.latitude == latD &&
              polyline.last.longitude == lngD) {
            continue;
          }

          polyline.add(RoutePoint(latitude: latD, longitude: lngD));
        }
      }
    }

    if (polyline.isEmpty) {
      debugPrint('[Directions] polyline이 비어 있어 경로를 건너뜁니다.');
      return null;
    }

    // 통행료가 있으면 유료도로(고속도로)를 지난 것으로 본다.
    final toll = (summary['fare'] as Map?)?['toll'];
    if (toll is num && toll > 0) hasExpressway = true;

    return RouteInfo(
      routeId: routeId,
      polyline: polyline,
      durationSeconds: (summary['duration'] as num?)?.toInt() ?? 0,
      distanceMeters: (summary['distance'] as num?)?.toInt() ?? 0,
      isExpressway: hasExpressway,
    );
  }
}
