import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
// kakao_map_sdk의 Route와 이름이 겹쳐 material의 Route를 숨긴다(이 화면에서 미사용).
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:kakao_map_sdk/kakao_map_sdk.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/models/route_info.dart';
import '../../../../core/models/speed_bump.dart';
import '../../../../core/utils/marker_utils.dart';
import '../../../../core/utils/platform_utils.dart';
import '../../../../shared/widgets/bump_warning_overlay.dart';
import '../../../home/presentation/widgets/map_placeholder.dart';

/// 화면 5: 내비게이션 (실시간 안내)
///
/// KNSDK 없이 동작한다. GPS(Geolocator)로 위치를 추적하고,
/// 경로 폴리라인으로 잔여 거리/시간을 추정하며,
/// 경로 위 방지턱에 접근하면 경고를 띄운다.
/// TBT(턴바이턴) 안내는 KNSDK가 있어야 가능해 현재는 제공하지 않는다.
class NavigationPage extends ConsumerStatefulWidget {
  final RouteInfo route;

  const NavigationPage({super.key, required this.route});

  @override
  ConsumerState<NavigationPage> createState() => _NavigationPageState();
}

class _NavigationPageState extends ConsumerState<NavigationPage> {
  KakaoMapController? _mapController;
  StreamSubscription<Position>? _positionSub;

  Position? _currentPosition;

  int _remainingSeconds = 0;
  int _remainingMeters = 0;
  double _currentSpeed = 0;

  SpeedBump? _warningBump;
  int _warningDistanceM = 0;

  /// 현재 위치 네이티브 마커 (화면 고정 오버레이가 아니라 지도 좌표에 붙는다)
  Poi? _myPoi;

  /// GPS 방위각. heading-up 모드에서 지도 회전각으로 쓴다.
  double _currentBearing = 0;

  /// 사용자가 지도를 직접 움직이면 카메라 자동 추적을 멈춘다.
  bool _isUserInteracting = false;

  /// 방지턱 경고 반경 (m)
  static const int _bumpWarningRadius = 200;

  /// 주행 중 유지할 줌 레벨
  static const int _navZoomLevel = 17;

  /// 이미 지나간 방지턱 (재경고 방지)
  final Set<int?> _warnedBumpIds = {};

  /// 지도 오버레이 추적 (SDK에 clearAll이 없음)
  final List<Route> _routeOverlays = [];
  final List<Poi> _poiOverlays = [];

  bool _arrived = false;

  @override
  void initState() {
    super.initState();
    _remainingSeconds = widget.route.durationSeconds;
    _remainingMeters = widget.route.distanceMeters;

    if (kDebugMode) {
      debugPrint('[Nav] 경로: ${widget.route.routeId}, '
          '폴리라인 ${widget.route.polyline.length}점, '
          '방지턱 ${widget.route.bumpsOnRoute.length}개');
    }

    _startGpsTracking();
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    super.dispose();
  }

  // ── GPS 추적 ──

  Future<void> _startGpsTracking() async {
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      debugPrint('[Nav] 위치 권한 거부됨');
      return;
    }

    _positionSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5, // 5m 이동마다 갱신
      ),
    ).listen(_onPositionUpdate);

    try {
      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      _onPositionUpdate(position);
    } catch (e) {
      debugPrint('[Nav] 초기 위치 가져오기 실패: $e');
    }
  }

  void _onPositionUpdate(Position position) {
    if (!mounted) return;

    setState(() {
      _currentPosition = position;
      _currentSpeed = position.speed * 3.6; // m/s → km/h
    });

    if (kDebugMode) {
      debugPrint('[Nav] GPS 위치: ${position.latitude}, ${position.longitude}, '
          '속도: ${(position.speed * 3.6).toStringAsFixed(1)}km/h');
    }

    // 정지 상태의 heading은 튀는 값이 많아 주행 중일 때만 반영한다.
    if (position.heading != 0 && position.speed > 1.0) {
      _currentBearing = position.heading;
    }

    _updateMarkerPosition(position);
    _updateRemaining(position);
    _checkBumpProximity(position);
    _moveCameraToPosition(position);
  }

  /// 현재 위치 마커를 지도 좌표계에서 이동시킨다.
  Future<void> _updateMarkerPosition(Position position) async {
    final controller = _mapController;
    if (controller == null) return;

    final latLng = LatLng(position.latitude, position.longitude);
    try {
      if (_myPoi == null) {
        final icon = KImage.fromData(
          await createArrowMarkerPng(AppColors.primary, 64),
          32,
          32,
        );
        _myPoi = await controller.labelLayer.addPoi(
          latLng,
          style: PoiStyle(icon: icon),
          // 지도가 회전해도 마커는 화면 기준 위쪽을 유지한다(heading-up UX).
          transform: TransformMethod.absoluteRotationKeepUpright,
          rank: 30000,
        );
      } else {
        // 300ms 보간 이동 — GPS 갱신 간격에 맞춰 부드럽게 따라간다.
        await _myPoi!.move(latLng, 300);
      }
    } catch (e) {
      debugPrint('[Nav] 마커 이동 실패: $e');
    }
  }

  /// 현재 위치에서 경로 끝까지의 잔여 거리/시간 추정
  void _updateRemaining(Position position) {
    final polyline = widget.route.polyline;
    if (polyline.isEmpty) return;

    // 현재 위치에서 가장 가까운 경로 지점
    var closestIdx = 0;
    var closestDist = double.infinity;
    for (var i = 0; i < polyline.length; i++) {
      final dist = _haversineDistance(
        position.latitude,
        position.longitude,
        polyline[i].latitude,
        polyline[i].longitude,
      );
      if (dist < closestDist) {
        closestDist = dist;
        closestIdx = i;
      }
    }

    // 그 지점부터 끝까지 누적 거리
    var remainingDist = 0.0;
    for (var i = closestIdx; i < polyline.length - 1; i++) {
      remainingDist += _haversineDistance(
        polyline[i].latitude,
        polyline[i].longitude,
        polyline[i + 1].latitude,
        polyline[i + 1].longitude,
      );
    }

    // 잔여 거리 비율로 시간 추정 (실시간 교통 반영 불가)
    final totalDist = widget.route.distanceMeters.toDouble();
    final ratio =
        totalDist > 0 ? (remainingDist / totalDist).clamp(0.0, 1.0) : 0.0;

    if (!mounted) return;
    setState(() {
      _remainingMeters = remainingDist.toInt();
      _remainingSeconds = (widget.route.durationSeconds * ratio).toInt();
    });

    if (kDebugMode) {
      debugPrint(
          '[Nav] 잔여: $_formattedRemainingTime, $_formattedRemainingDistance');
    }

    if (remainingDist < 50) _onArrival();
  }

  /// 경로 위 방지턱 접근 감지
  void _checkBumpProximity(Position position) {
    final bumps = widget.route.bumpsOnRoute;
    if (bumps.isEmpty) return;

    SpeedBump? nearest;
    var nearestDist = double.infinity;

    for (final bump in bumps) {
      if (_warnedBumpIds.contains(bump.id)) continue; // 이미 지난 방지턱

      final dist = _haversineDistance(
        position.latitude,
        position.longitude,
        bump.latitude,
        bump.longitude,
      );
      if (dist < nearestDist && dist <= _bumpWarningRadius) {
        nearestDist = dist;
        nearest = bump;
      }
    }

    if (!mounted) return;

    if (nearest != null) {
      setState(() {
        _warningBump = nearest;
        _warningDistanceM = nearestDist.toInt();
      });
      // 50m 이내로 붙으면 통과한 것으로 보고 재경고를 막는다
      if (nearestDist < 50) _warnedBumpIds.add(nearest.id);
    } else if (_warningBump != null) {
      setState(() => _warningBump = null);
    }
  }

  // ── 지도 ──

  /// 카메라를 현재 위치로 이동하고 진행 방향이 화면 위쪽이 되도록 회전(heading-up).
  ///
  /// 사용자가 지도를 직접 조작 중이면 추적하지 않는다(마커만 갱신).
  Future<void> _moveCameraToPosition(Position position) async {
    final controller = _mapController;
    if (controller == null || _isUserInteracting) return;

    try {
      // 이동과 회전을 한 번의 카메라 업데이트로 처리해야 흔들림이 적다.
      await controller.moveCamera(
        CameraUpdate.newCameraPos(
          CameraPosition(
            LatLng(position.latitude, position.longitude),
            _navZoomLevel,
            rotationAngle: _currentBearing,
          ),
        ),
        animation: const CameraAnimation(300),
      );
    } catch (e) {
      debugPrint('[Nav] 카메라 이동 실패: $e');
    }
  }

  /// '현재 위치로' 버튼 — 추적을 다시 켠다.
  Future<void> _resumeTracking() async {
    setState(() => _isUserInteracting = false);
    final pos = _currentPosition;
    if (pos != null) await _moveCameraToPosition(pos);
  }

  /// 경로 폴리라인 + 방지턱/도착 마커 표시
  Future<void> _drawRouteOnMap() async {
    final controller = _mapController;
    if (controller == null) return;

    final route = widget.route;
    final coords =
        route.polyline.map((p) => LatLng(p.latitude, p.longitude)).toList();
    if (coords.length < 2) return;

    final lineColor =
        route.isSafeRoute ? AppColors.safeRoute : AppColors.normalRoute;
    final strokeColor = route.isSafeRoute
        ? AppColors.safeRouteStroke
        : AppColors.normalRouteStroke;

    try {
      final overlay = await controller.routeLayer.addRoute(
        coords,
        RouteStyle(lineColor, 14.0,
            strokeWidth: 3.0, strokeColor: strokeColor),
      );
      _routeOverlays.add(overlay);
    } catch (e) {
      debugPrint('[Nav] 경로선 그리기 실패: $e');
    }

    // 방지턱 마커 (아이콘은 런타임 생성 — 에셋 PNG 불필요)
    if (route.bumpsOnRoute.isNotEmpty) {
      final icon = KImage.fromData(
        await createCircleMarkerPng(AppColors.impactDanger, '!', 48),
        24,
        24,
      );
      for (final bump in route.bumpsOnRoute) {
        try {
          final poi = await controller.labelLayer.addPoi(
            LatLng(bump.latitude, bump.longitude),
            style: PoiStyle(icon: icon),
          );
          _poiOverlays.add(poi);
        } catch (e) {
          debugPrint('[Nav] 방지턱 마커 실패: $e');
          break;
        }
      }
    }

    // 도착지 마커
    try {
      final endIcon = KImage.fromData(
        await createCircleMarkerPng(AppColors.primary, '도', 64),
        32,
        32,
      );
      final poi = await controller.labelLayer.addPoi(
        coords.last,
        style: PoiStyle(icon: endIcon),
      );
      _poiOverlays.add(poi);
    } catch (e) {
      debugPrint('[Nav] 도착지 마커 실패: $e');
    }

    // 초기 카메라
    final pos = _currentPosition;
    if (pos != null) {
      await _moveCameraToPosition(pos);
    } else {
      try {
        await controller
            .moveCamera(CameraUpdate.newCenterPosition(coords.first));
      } catch (_) {}
    }

    if (kDebugMode) {
      debugPrint('[Nav] 경로 표시 완료: 폴리라인 ${coords.length}점, '
          '방지턱 ${route.bumpsOnRoute.length}개');
    }
  }

  // ── 도착 ──

  void _onArrival() {
    if (_arrived) return; // 중복 다이얼로그 방지
    _arrived = true;
    _positionSub?.cancel();

    if (!mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('도착했습니다'),
        content: Text(
          '안심점수 ${widget.route.safetyScore.toStringAsFixed(0)}점으로 '
          '안전하게 도착했어요!',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              context.go('/home');
            },
            child: const Text('확인'),
          ),
        ],
      ),
    );
  }

  // ── 유틸 ──

  double _haversineDistance(
      double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = _toRad(lat2 - lat1);
    final dLng = _toRad(lng2 - lng1);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_toRad(lat1)) * cos(_toRad(lat2)) * sin(dLng / 2) * sin(dLng / 2);
    return r * 2 * atan2(sqrt(a), sqrt(1 - a));
  }

  double _toRad(double deg) => deg * pi / 180.0;

  String get _formattedRemainingTime {
    final min = _remainingSeconds ~/ 60;
    if (min < 60) return '$min분';
    final h = min ~/ 60;
    final m = min % 60;
    return m > 0 ? '$h시간 $m분' : '$h시간';
  }

  String get _formattedRemainingDistance {
    if (_remainingMeters < 1000) return '${_remainingMeters}m';
    return '${(_remainingMeters / 1000).toStringAsFixed(1)}km';
  }

  // ── UI ──

  @override
  Widget build(BuildContext context) {
    final accent =
        widget.route.isSafeRoute ? AppColors.primary : AppColors.normalRoute;

    return Scaffold(
      body: Stack(
        children: [
          // 지도 (미지원 ABI에서는 자리표시자)
          if (PlatformUtils.supportsKakaoMap)
            KakaoMap(
              option: KakaoMapOption(
                position: LatLng(
                  widget.route.polyline.isNotEmpty
                      ? widget.route.polyline.first.latitude
                      : 37.5665,
                  widget.route.polyline.isNotEmpty
                      ? widget.route.polyline.first.longitude
                      : 126.9780,
                ),
                zoomLevel: 16,
                mapType: MapType.normal,
              ),
              onMapReady: (controller) {
                _mapController = controller;
                _drawRouteOnMap();
                final pos = _currentPosition;
                if (pos != null) _updateMarkerPosition(pos);
              },
              // 사용자가 지도를 만지면 자동 추적을 중단한다.
              onCameraMoveStart: (gesture) {
                if (!_isUserInteracting) {
                  setState(() => _isUserInteracting = true);
                }
              },
              onMapError: (e) => debugPrint('[Nav] 지도 오류: $e'),
            )
          else
            const MapPlaceholder(),

          // 자동 추적이 꺼졌을 때만 '현재 위치로' 버튼을 띄운다.
          if (_isUserInteracting)
            Positioned(
              right: 16,
              bottom: 160,
              child: FloatingActionButton.small(
                heroTag: 'nav_recenter',
                backgroundColor: Colors.white,
                foregroundColor: AppColors.primary,
                onPressed: _resumeTracking,
                child: const Icon(Icons.my_location_rounded),
              ),
            ),

          // 방지턱 경고가 있으면 상단 패널을 대체한다
          if (_warningBump != null)
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: BumpWarningOverlay(
                  bump: _warningBump!,
                  distanceMeters: _warningDistanceM,
                  onDismiss: () => setState(() => _warningBump = null),
                ),
              ),
            )
          else
            SafeArea(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.3),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          widget.route.isSafeRoute
                              ? Icons.shield_rounded
                              : Icons.directions_car_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.route.isSafeRoute
                                  ? '안심 경로 안내 중'
                                  : '최단 경로 안내 중',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '안심점수 ${widget.route.safetyScore.toStringAsFixed(0)}점 · '
                              '방지턱 ${widget.route.bumpsOnRoute.length}개',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.85),
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // 하단 정보 바
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                boxShadow: [
                  BoxShadow(
                    color: Color(0x1A000000),
                    blurRadius: 16,
                    offset: Offset(0, -4),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _formattedRemainingTime,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        '$_formattedRemainingDistance 남음',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: AppColors.divider,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '${_currentSpeed.toInt()}',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const Text(
                          'km/h',
                          style: TextStyle(
                            fontSize: 9,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      _positionSub?.cancel();
                      context.go('/home');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        '안내 종료',
                        style: TextStyle(
                          color: AppColors.error,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
