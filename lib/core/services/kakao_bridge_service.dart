import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import '../models/route_info.dart';

/// Flutter ↔ Kakao Mobility SDK Native Bridge
///
/// Platform Channel을 통해 Android Native의 Kakao SDK를 호출한다.
/// iOS는 미지원 (Mac 없음), Android-first 전략.
class KakaoBridgeService {
  static const _channel = MethodChannel('com.safebump.dolbom/kakao_sdk');

  // ── SDK 초기화 ──

  /// Kakao SDK 초기화
  /// Android의 KNSDK.initialize()를 호출
  Future<bool> initialize() async {
    try {
      final appKey = dotenv.env['KAKAO_APP_KEY'] ?? '';
      final userKey = dotenv.env['KAKAO_USER_KEY'] ?? '';
      final result = await _channel.invokeMethod<bool>('initializeSDK', {
        'appKey': appKey,
        'userKey': userKey,
      });
      return result ?? false;
    } on PlatformException catch (e) {
      print('Kakao SDK 초기화 실패: ${e.message}');
      return false;
    }
  }

  // ── 경로 탐색 ──

  /// 다중 경로 탐색 요청
  /// [startLat], [startLng] 출발지 좌표
  /// [endLat], [endLng] 도착지 좌표
  /// 반환: 경로 리스트 (Kakao SDK가 제공하는 모든 대안 경로)
  @Deprecated(
    'KNSDK는 경로 좌표(polyline)를 외부에 노출하지 않아 방지턱 매칭에 쓸 수 없다. '
    '경로 탐색은 KakaoDirectionsService.searchRoutes()를 사용할 것. '
    'KNSDK는 실주행 턴바이턴 안내 전용이다.',
  )
  Future<List<RouteInfo>> searchRoutes({
    required double startLat,
    required double startLng,
    required double endLat,
    required double endLng,
    List<Map<String, double>>? waypoints,
  }) async {
    try {
      final result = await _channel.invokeMethod<List>('searchRoutes', {
        'startLat': startLat,
        'startLng': startLng,
        'endLat': endLat,
        'endLng': endLng,
        if (waypoints != null) 'waypoints': waypoints,
      });

      if (result == null) return [];

      return result.map((routeData) {
        final data = Map<String, dynamic>.from(routeData as Map);
        return _parseRouteInfo(data);
      }).toList();
    } on PlatformException catch (e) {
      print('경로 탐색 실패: ${e.message}');
      return [];
    }
  }

  // ── 내비게이션 ──

  /// 경로 안내 시작
  Future<bool> startNavigation({
    required String routeId,
  }) async {
    try {
      final result = await _channel.invokeMethod<bool>('startNavigation', {
        'routeId': routeId,
      });
      return result ?? false;
    } on PlatformException catch (e) {
      print('내비게이션 시작 실패: ${e.message}');
      return false;
    }
  }

  /// 경로 안내 중지
  Future<void> stopNavigation() async {
    try {
      await _channel.invokeMethod('stopNavigation');
    } on PlatformException catch (e) {
      print('내비게이션 중지 실패: ${e.message}');
    }
  }

  // ── 지도 관련 ──

  /// 지도 뷰에 경로 오버레이 표시
  /// [routeId] 표시할 경로
  /// [isSafeRoute] true → 핑크색, false → 파란색
  Future<void> showRouteOverlay({
    required String routeId,
    required bool isSafeRoute,
  }) async {
    try {
      await _channel.invokeMethod('showRouteOverlay', {
        'routeId': routeId,
        'isSafeRoute': isSafeRoute,
      });
    } on PlatformException catch (e) {
      print('경로 오버레이 표시 실패: ${e.message}');
    }
  }

  /// 지도 오버레이 초기화
  Future<void> clearOverlays() async {
    try {
      await _channel.invokeMethod('clearOverlays');
    } on PlatformException catch (e) {
      print('오버레이 초기화 실패: ${e.message}');
    }
  }

  /// 방지턱 마커 표시
  Future<void> showBumpMarkers({
    required List<Map<String, dynamic>> bumps,
  }) async {
    try {
      await _channel.invokeMethod('showBumpMarkers', {
        'bumps': bumps,
      });
    } on PlatformException catch (e) {
      print('방지턱 마커 표시 실패: ${e.message}');
    }
  }

  /// 현재 위치로 카메라 이동
  Future<void> moveToCurrentLocation() async {
    try {
      await _channel.invokeMethod('moveToCurrentLocation');
    } on PlatformException catch (e) {
      print('위치 이동 실패: ${e.message}');
    }
  }

  // ── 네비게이션 이벤트 스트림 ──

  /// 네비게이션 이벤트 수신 (위치 업데이트, TBT 안내 등)
  Stream<Map<String, dynamic>> get navigationEvents {
    const eventChannel = EventChannel('com.safebump.dolbom/nav_events');
    return eventChannel.receiveBroadcastStream().map((event) {
      return Map<String, dynamic>.from(event as Map);
    });
  }

  /// 경로 이탈 이벤트 수신
  Stream<Map<String, dynamic>> get rerouteEvents {
    const eventChannel = EventChannel('com.safebump.dolbom/reroute_events');
    return eventChannel.receiveBroadcastStream().map((event) {
      return Map<String, dynamic>.from(event as Map);
    });
  }

  // ── 내부 파서 ──

  RouteInfo _parseRouteInfo(Map<String, dynamic> data) {
    final polylineData = data['polyline'] as List? ?? [];
    final polyline = polylineData.map((p) {
      final point = Map<String, dynamic>.from(p as Map);
      return RoutePoint(
        latitude: (point['lat'] as num).toDouble(),
        longitude: (point['lng'] as num).toDouble(),
      );
    }).toList();

    return RouteInfo(
      routeId: data['routeId'] as String? ?? '',
      polyline: polyline,
      durationSeconds: data['duration'] as int? ?? 0,
      distanceMeters: data['distance'] as int? ?? 0,
      isExpressway: data['isExpressway'] as bool? ?? false,
    );
  }
}
