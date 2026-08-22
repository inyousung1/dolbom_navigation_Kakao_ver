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
import '../../../../core/utils/route_progress_tracker.dart';
import '../../../../shared/widgets/bump_warning_overlay.dart';
import '../../../home/presentation/widgets/map_placeholder.dart';

/// 화면 5: 내비게이션 (실시간 안내)
///
/// KNSDK 없이 동작한다. GPS(Geolocator)로 위치를 추적하고,
/// 경로 폴리라인으로 잔여 거리/시간을 추정하며,
/// 경로 위 방지턱에 접근하면 경고를 띄운다.
/// TBT(턴바이턴) 안내는 KNSDK가 있어야 가능해 현재는 제공하지 않는다.
class NavigationPage extends ConsumerStatefulWidget {
  final RouteInfo routeInfo;

  /// true면 실제 GPS 대신 경로 폴리라인을 따라 자동 주행한다(테스트용).
  final bool simulationMode;

  const NavigationPage({
    super.key,
    required this.routeInfo,
    this.simulationMode = false,
  });

  @override
  ConsumerState<NavigationPage> createState() => _NavigationPageState();
}

class _NavigationPageState extends ConsumerState<NavigationPage> {
  KakaoMapController? _mapController;
  StreamSubscription<Position>? _positionSub;

  int _remainingSeconds = 0;
  int _remainingMeters = 0;
  double _currentSpeed = 0;

  SpeedBump? _warningBump;
  int _warningDistanceM = 0;

  /// GPS 방위각. heading-up 모드에서 지도 회전각으로 쓴다.
  double _currentBearing = 0;
  bool _hasRouteBearing = false;

  /// 사용자가 지도를 직접 움직이면 카메라 자동 추적을 멈춘다.
  bool _isUserInteracting = false;

  /// 방지턱 경고 반경 (m)
  static const int _bumpWarningRadius = 200;

  /// 주행 중 유지할 줌 레벨
  static const int _navZoomLevel = 17;

  /// 한 번의 갱신에서 허용할 최대 회전량(도). 선회는 빠르게 따라가되 튀지 않게 한다.
  static const double _maxBearingStep = 20.0;

  /// 현재 위치 마커는 기존 32px보다 10px 큰 42px로 표시한다.
  static const int _markerDisplaySize = 42;

  /// 화면 위에서 70% 지점 = 화면 아래에서 30% 지점.
  static const double _markerAnchorFromTop = 0.70;

  /// 시뮬레이션 상태
  Timer? _simTimer;
  int _simIndex = 0;
  List<RoutePoint> _simPoints = const [];

  /// 마지막으로 반영된 위치 (GPS/시뮬레이션 공통)
  LatLng? _currentLatLng;

  late final RouteProgressTracker _routeTracker;
  RouteProgressMatch? _latestRouteMatch;
  double _routeProgressMeters = 0;

  /// 이미 지나간 방지턱 (재경고 방지)
  final Set<String> _warnedBumpKeys = {};
  final Map<String, double> _bumpProgressMeters = {};

  /// 지도 오버레이 추적 (SDK에 clearAll이 없음)
  final List<Route> _routeOverlays = [];
  final List<Poi> _poiOverlays = [];
  Route? _passedRouteOverlay;
  final RouteStyle _passedRouteStyle = RouteStyle(
    AppColors.textHint,
    14,
    strokeWidth: 3,
    strokeColor: AppColors.border,
  );
  double _lastPassedRouteRenderMeters = -double.infinity;
  RouteProgressMatch? _pendingPassedRouteMatch;
  bool _isPassedRouteUpdateRunning = false;

  double? _cameraForwardOffsetMeters;
  double _cameraOffsetBearingAdjustmentDegrees = 0;
  bool _isCalibratingCamera = false;
  LatLng? _latestCameraTarget;
  double _latestCameraBearing = 0;

  bool _arrived = false;

  @override
  void initState() {
    super.initState();
    _routeTracker = RouteProgressTracker(widget.routeInfo.polyline);
    _indexBumpProgress();
    _remainingSeconds = widget.routeInfo.durationSeconds;
    _remainingMeters = widget.routeInfo.distanceMeters;

    if (kDebugMode) {
      debugPrint('[Nav] 경로: ${widget.routeInfo.routeId}, '
          '폴리라인 ${widget.routeInfo.polyline.length}점, '
          '방지턱 ${widget.routeInfo.bumpsOnRoute.length}개');
    }

    if (widget.simulationMode) {
      _startSimulation();
    } else {
      _startGpsTracking();
    }
  }

  @override
  void dispose() {
    _simTimer?.cancel();
    _positionSub?.cancel();
    super.dispose();
  }

  // ── 시뮬레이션 ──

  /// 경로 폴리라인을 3m 간격으로 보간해 실제 위치 갱신과 같은 단위로 전진한다.
  void _startSimulation() {
    final polyline = widget.routeInfo.polyline;
    if (polyline.isEmpty) return;

    _simPoints = _interpolatePolyline(polyline, intervalMeters: 3);
    if (kDebugMode) {
      debugPrint(
          '[Nav][SIM] 폴리라인 ${polyline.length}점 → 보간 ${_simPoints.length}점');
    }

    _onLocationUpdate(
      LatLng(_simPoints[0].latitude, _simPoints[0].longitude),
      speedKmh: 0,
      smoothBearing: false,
    );

    _simTimer = Timer.periodic(const Duration(milliseconds: 180), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_simIndex >= _simPoints.length - 1) {
        timer.cancel();
        _onArrival();
        return;
      }

      _simIndex++;
      final current = _simPoints[_simIndex];

      _onLocationUpdate(
        LatLng(current.latitude, current.longitude),
        speedKmh: 60, // 3m / 180ms 기준의 미리보기 속도
      );
    });
  }

  /// 폴리라인을 [intervalMeters] 간격으로 균일하게 보간한다.
  /// 원본은 좌표 간 거리가 들쑥날쑥해 그대로 쓰면 속도가 불규칙해진다.
  List<RoutePoint> _interpolatePolyline(
    List<RoutePoint> original, {
    double intervalMeters = 10,
  }) {
    if (original.length < 2) return List.of(original);

    final result = <RoutePoint>[original.first];
    for (var i = 0; i < original.length - 1; i++) {
      final start = original[i];
      final end = original[i + 1];
      final segment = _haversineDistance(
        start.latitude,
        start.longitude,
        end.latitude,
        end.longitude,
      );

      if (segment <= intervalMeters) {
        result.add(end);
        continue;
      }

      final steps = (segment / intervalMeters).ceil();
      for (var s = 1; s <= steps; s++) {
        final t = s / steps;
        result.add(RoutePoint(
          latitude: start.latitude + (end.latitude - start.latitude) * t,
          longitude: start.longitude + (end.longitude - start.longitude) * t,
        ));
      }
    }
    return result;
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
        distanceFilter: 3, // 3m 이동마다 경로 진행 좌표 갱신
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

    if (kDebugMode) {
      debugPrint('[Nav] GPS 위치: ${position.latitude}, ${position.longitude}, '
          '속도: ${(position.speed * 3.6).toStringAsFixed(1)}km/h');
    }

    _onLocationUpdate(
      LatLng(position.latitude, position.longitude),
      speedKmh: position.speed * 3.6,
      headingHint: position.heading != 0 && position.speed > 1.0
          ? position.heading
          : null,
    );
  }

  /// GPS·시뮬레이션 공통 위치 갱신 경로.
  ///
  /// [targetBearing]이 있으면 급격한 회전을 막기 위해 보간해서 반영한다.
  void _onLocationUpdate(
    LatLng rawLatLng, {
    required double speedKmh,
    double? headingHint,
    bool smoothBearing = true,
  }) {
    if (!mounted) return;

    var routeMatch = _routeTracker.match(
      latitude: rawLatLng.latitude,
      longitude: rawLatLng.longitude,
      previousProgressMeters:
          _latestRouteMatch == null ? null : _routeProgressMeters,
    );

    if (routeMatch != null &&
        routeMatch.distanceFromStartMeters < _routeProgressMeters) {
      routeMatch = _routeTracker.matchAtDistance(_routeProgressMeters);
    }

    final snappedLatLng = routeMatch == null
        ? rawLatLng
        : LatLng(
            routeMatch.snappedPoint.latitude,
            routeMatch.snappedPoint.longitude,
          );
    final targetBearing = routeMatch == null
        ? headingHint
        : _routeTracker.bearingAhead(routeMatch, lookAheadMeters: 15);

    if (targetBearing != null) {
      _currentBearing = !smoothBearing || !_hasRouteBearing
          ? targetBearing
          : _smoothBearing(_currentBearing, targetBearing);
      _hasRouteBearing = true;
    }

    if (routeMatch != null) {
      _latestRouteMatch = routeMatch;
      _routeProgressMeters = max(
        _routeProgressMeters,
        routeMatch.distanceFromStartMeters,
      );
    }

    setState(() {
      _currentLatLng = snappedLatLng;
      _currentSpeed = speedKmh;
    });

    if (routeMatch != null) {
      _updateRemaining(routeMatch);
      _checkBumpProximity(routeMatch);
      _schedulePassedRouteUpdate(routeMatch);
    }
    unawaited(_moveCameraWithOffset(snappedLatLng, _currentBearing));

    if (kDebugMode && routeMatch != null) {
      debugPrint('[Nav] 경로 스냅: 진행 '
          '${routeMatch.distanceFromStartMeters.toStringAsFixed(1)}m, '
          '도로 이격 ${routeMatch.distanceToRouteMeters.toStringAsFixed(1)}m');
    }
  }

  /// 방위각을 한 번에 [_maxBearingStep]도까지만 움직여 지도 회전을 부드럽게 한다.
  double _smoothBearing(double current, double target) {
    var diff = target - current;
    while (diff > 180) {
      diff -= 360;
    }
    while (diff < -180) {
      diff += 360;
    }
    if (diff.abs() > _maxBearingStep) {
      diff = diff.sign * _maxBearingStep;
    }
    final next = current + diff;
    return (next % 360 + 360) % 360;
  }

  /// 투영된 경로 진행률로 잔여 거리/시간을 추정한다.
  void _updateRemaining(RouteProgressMatch match) {
    final routeGeometryMeters = _routeTracker.totalMeters;
    if (routeGeometryMeters <= 0) return;

    final ratio = (1 - match.distanceFromStartMeters / routeGeometryMeters)
        .clamp(0.0, 1.0);
    final remainingDist = widget.routeInfo.distanceMeters * ratio;

    if (!mounted) return;
    setState(() {
      _remainingMeters = remainingDist.toInt();
      _remainingSeconds = (widget.routeInfo.durationSeconds * ratio).toInt();
    });

    if (kDebugMode) {
      debugPrint(
          '[Nav] 잔여: $_formattedRemainingTime, $_formattedRemainingDistance');
    }

    if (remainingDist < 50) _onArrival();
  }

  void _indexBumpProgress() {
    for (final bump in widget.routeInfo.bumpsOnRoute) {
      final match = _routeTracker.match(
        latitude: bump.latitude,
        longitude: bump.longitude,
      );
      if (match != null) {
        _bumpProgressMeters[_bumpKey(bump)] = match.distanceFromStartMeters;
      }
    }
  }

  String _bumpKey(SpeedBump bump) =>
      bump.id?.toString() ??
      '${bump.latitude.toStringAsFixed(7)},${bump.longitude.toStringAsFixed(7)}';

  /// 경로 진행 거리 기준으로 앞쪽 방지턱만 경고한다.
  void _checkBumpProximity(RouteProgressMatch currentMatch) {
    final bumps = widget.routeInfo.bumpsOnRoute;
    if (bumps.isEmpty) return;

    SpeedBump? nearest;
    var nearestAlongRoute = double.infinity;

    for (final bump in bumps) {
      final key = _bumpKey(bump);
      if (_warnedBumpKeys.contains(key)) continue;
      final bumpProgress = _bumpProgressMeters[key];
      if (bumpProgress == null) continue;

      final alongRoute = bumpProgress - currentMatch.distanceFromStartMeters;
      if (alongRoute < -3) {
        _warnedBumpKeys.add(key);
        continue;
      }
      if (alongRoute < nearestAlongRoute && alongRoute <= _bumpWarningRadius) {
        nearestAlongRoute = alongRoute;
        nearest = bump;
      }
    }

    if (!mounted) return;

    if (nearest != null) {
      setState(() {
        _warningBump = nearest;
        _warningDistanceM = max(0, nearestAlongRoute.round());
      });
    } else if (_warningBump != null) {
      setState(() => _warningBump = null);
    }
  }

  void _schedulePassedRouteUpdate(RouteProgressMatch match) {
    _pendingPassedRouteMatch = match;
    if (_isPassedRouteUpdateRunning) return;
    _isPassedRouteUpdateRunning = true;
    unawaited(_drainPassedRouteUpdates());
  }

  Future<void> _drainPassedRouteUpdates() async {
    try {
      while (mounted && _pendingPassedRouteMatch != null) {
        final match = _pendingPassedRouteMatch!;
        _pendingPassedRouteMatch = null;
        await _updatePassedRoute(match);
      }
    } finally {
      _isPassedRouteUpdateRunning = false;
      if (mounted && _pendingPassedRouteMatch != null) {
        _schedulePassedRouteUpdate(_pendingPassedRouteMatch!);
      }
    }
  }

  Future<void> _updatePassedRoute(RouteProgressMatch match) async {
    final controller = _mapController;
    if (controller == null || match.distanceFromStartMeters < 1) return;
    if (match.distanceFromStartMeters - _lastPassedRouteRenderMeters < 12) {
      return;
    }

    final points = _routeTracker
        .pointsThrough(match)
        .map((point) => LatLng(point.latitude, point.longitude))
        .toList();
    if (points.length < 2) return;

    try {
      // kakao_map_sdk 1.2.6의 Route.changePoint는 Android 네이티브에서
      // 스타일 NPE가 발생하므로, 새 선을 먼저 추가한 뒤 이전 선을 제거한다.
      final previousOverlay = _passedRouteOverlay;
      final replacement = await controller.routeLayer.addRoute(
        points,
        _passedRouteStyle,
        zOrder: 11000,
      );
      _passedRouteOverlay = replacement;
      _lastPassedRouteRenderMeters = match.distanceFromStartMeters;

      if (previousOverlay != null) {
        await controller.routeLayer.removeRoute(previousOverlay);
      }
    } catch (error) {
      debugPrint('[Nav] 지나간 경로 갱신 실패: $error');
    }
  }

  // ── 지도 ──

  /// 카메라를 진행 방향 앞쪽으로 당겨서 마커가 화면 하단 30%에 오게 하고,
  /// 진행 방향이 화면 위쪽이 되도록 회전한다(heading-up).
  ///
  /// SDK의 화면↔지도 좌표 변환으로 현재 줌에서 필요한 오프셋 거리를 한 번
  /// 측정한 뒤 카메라 중심 좌표를 전방으로 이동시킨다.
  /// POI 좌표는 실제 위치 그대로이므로 마커 끝점은 경로선 위에 유지된다.
  ///
  /// 사용자가 지도를 직접 조작 중이면 추적하지 않는다(마커만 갱신).
  Future<void> _moveCameraWithOffset(LatLng latLng, double bearing) async {
    final controller = _mapController;
    if (controller == null || _isUserInteracting) return;

    _latestCameraTarget = latLng;
    _latestCameraBearing = bearing;

    if (_cameraForwardOffsetMeters == null) {
      if (!_isCalibratingCamera) {
        unawaited(_calibrateCameraOffset(latLng, bearing));
      }
      return;
    }

    await _applyCameraMove(
      controller,
      latLng,
      bearing,
      _cameraForwardOffsetMeters!,
    );
  }

  Future<void> _calibrateCameraOffset(
    LatLng latLng,
    double bearing,
  ) async {
    final controller = _mapController;
    if (controller == null || _isCalibratingCamera) return;
    _isCalibratingCamera = true;

    try {
      await controller.moveCamera(
        CameraUpdate.newCameraPos(
          CameraPosition(
            latLng,
            _navZoomLevel,
            rotationAngle: _mapRotationForBearing(bearing),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final centerPoint = await controller.toScreenPoint(latLng);
      if (centerPoint != null) {
        final desiredY = (centerPoint.y * (_markerAnchorFromTop / 0.5)).round();
        final pointBelowCenter = await controller.fromScreenPoint(
          centerPoint.x.round(),
          desiredY,
        );
        if (pointBelowCenter != null) {
          final measuredDistance = _haversineDistance(
            latLng.latitude,
            latLng.longitude,
            pointBelowCenter.latitude,
            pointBelowCenter.longitude,
          );
          if (measuredDistance >= 10 && measuredDistance <= 1000) {
            _cameraForwardOffsetMeters = measuredDistance;
            final measuredCenterBearing = _bearingDegrees(
              pointBelowCenter,
              latLng,
            );
            _cameraOffsetBearingAdjustmentDegrees =
                _signedAngleDifference(bearing, measuredCenterBearing);

            if (kDebugMode) {
              debugPrint('[Nav] 카메라 오프셋: '
                  '${measuredDistance.toStringAsFixed(1)}m, 방위 보정 '
                  '${_cameraOffsetBearingAdjustmentDegrees.toStringAsFixed(1)}°');
            }
          }
        }
      }
    } catch (error) {
      debugPrint('[Nav] 카메라 앵커 보정 실패: $error');
    } finally {
      // 화면 좌표 변환을 지원하지 않는 경우에도 기존 경험값으로 추적을 유지한다.
      _cameraForwardOffsetMeters ??= 40;
      _isCalibratingCamera = false;
    }

    final latestTarget = _latestCameraTarget;
    if (mounted && latestTarget != null && !_isUserInteracting) {
      await _applyCameraMove(
        controller,
        latestTarget,
        _latestCameraBearing,
        _cameraForwardOffsetMeters!,
      );
    }
  }

  Future<void> _applyCameraMove(
    KakaoMapController controller,
    LatLng latLng,
    double bearing,
    double distance,
  ) async {
    final centerShiftBearing = bearing + _cameraOffsetBearingAdjustmentDegrees;
    final bearingRad = centerShiftBearing * pi / 180;

    const metersPerDegLat = 111320.0;
    final cosLat = cos(latLng.latitude * pi / 180);
    final centerLat =
        latLng.latitude + (distance / metersPerDegLat) * cos(bearingRad);
    final centerLng = latLng.longitude +
        (distance / (metersPerDegLat * (cosLat.abs() < 1e-6 ? 1e-6 : cosLat))) *
            sin(bearingRad);

    try {
      // 이동과 회전을 한 번의 카메라 업데이트로 처리해야 흔들림이 적다.
      await controller.moveCamera(
        CameraUpdate.newCameraPos(
          CameraPosition(
            LatLng(centerLat, centerLng),
            _navZoomLevel,
            rotationAngle: _mapRotationForBearing(bearing),
          ),
        ),
        animation: CameraAnimation(widget.simulationMode ? 180 : 280),
      );
    } catch (e) {
      debugPrint('[Nav] 카메라 이동 실패: $e');
    }
  }

  /// 카카오 네이티브 SDK의 rotationAngle은 지도를 시계 방향으로 돌리는
  /// 라디안 값이다. 진행 방향을 화면 위로 맞추려면 반대 방향으로 회전한다.
  double _mapRotationForBearing(double bearing) {
    return ((360 - bearing) % 360) * pi / 180;
  }

  double _bearingDegrees(LatLng from, LatLng to) {
    final latitude1 = _toRad(from.latitude);
    final latitude2 = _toRad(to.latitude);
    final deltaLongitude = _toRad(to.longitude - from.longitude);
    final y = sin(deltaLongitude) * cos(latitude2);
    final x = cos(latitude1) * sin(latitude2) -
        sin(latitude1) * cos(latitude2) * cos(deltaLongitude);
    final degrees = atan2(y, x) * 180 / pi;
    return (degrees % 360 + 360) % 360;
  }

  double _signedAngleDifference(double from, double to) {
    var difference = (to - from) % 360;
    if (difference > 180) difference -= 360;
    if (difference < -180) difference += 360;
    return difference;
  }

  /// '현재 위치로' 버튼 — 추적을 다시 켠다.
  Future<void> _resumeTracking() async {
    setState(() => _isUserInteracting = false);
    final latLng = _currentLatLng;
    if (latLng != null) await _moveCameraWithOffset(latLng, _currentBearing);
  }

  /// 경로 폴리라인 + 방지턱/도착 마커 표시
  Future<void> _drawRouteOnMap() async {
    final controller = _mapController;
    if (controller == null) return;

    final route = widget.routeInfo;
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
        RouteStyle(lineColor, 14.0, strokeWidth: 3.0, strokeColor: strokeColor),
        zOrder: 10000,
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
          final bumpMatch = _routeTracker.match(
            latitude: bump.latitude,
            longitude: bump.longitude,
          );
          final markerPoint = bumpMatch?.snappedPoint;
          final poi = await controller.labelLayer.addPoi(
            LatLng(
              markerPoint?.latitude ?? bump.latitude,
              markerPoint?.longitude ?? bump.longitude,
            ),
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
    final latLng = _currentLatLng;
    if (latLng != null) {
      await _moveCameraWithOffset(latLng, _currentBearing);
    } else {
      try {
        await controller
            .moveCamera(CameraUpdate.newCenterPosition(coords.first));
      } catch (_) {}
    }

    final latestMatch = _latestRouteMatch;
    if (latestMatch != null) {
      _schedulePassedRouteUpdate(latestMatch);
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
          '안심점수 ${widget.routeInfo.safetyScore.toStringAsFixed(0)}점으로 '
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
    final accent = widget.routeInfo.isSafeRoute
        ? AppColors.primary
        : AppColors.normalRoute;

    return Scaffold(
      body: Stack(
        children: [
          // 지도 (미지원 ABI에서는 자리표시자)
          if (PlatformUtils.supportsKakaoMap)
            KakaoMap(
              option: KakaoMapOption(
                position: LatLng(
                  widget.routeInfo.polyline.isNotEmpty
                      ? widget.routeInfo.polyline.first.latitude
                      : 37.5665,
                  widget.routeInfo.polyline.isNotEmpty
                      ? widget.routeInfo.polyline.first.longitude
                      : 126.9780,
                ),
                zoomLevel: 16,
                mapType: MapType.normal,
              ),
              onMapReady: (controller) {
                _mapController = controller;
                unawaited(_drawRouteOnMap());
              },
              // 사용자가 지도를 만지면 자동 추적을 중단한다.
              onCameraMoveStart: (gesture) {
                if (gesture != GestureType.unknown && !_isUserInteracting) {
                  setState(() => _isUserInteracting = true);
                }
              },
              onMapError: (e) => debugPrint('[Nav] 지도 오류: $e'),
            )
          else
            const MapPlaceholder(),

          // 지도 이동 애니메이션과 무관하게 항상 좌우 중앙, 화면 위에서 70%에
          // 고정한다. 카메라가 스냅된 도로 좌표를 이 기준점 아래로 이동시킨다.
          if (_currentLatLng != null && !_isUserInteracting)
            Align(
              alignment: const Alignment(
                0,
                _markerAnchorFromTop * 2 - 1,
              ),
              child: IgnorePointer(
                child: Container(
                  width: _markerDisplaySize.toDouble(),
                  height: _markerDisplaySize.toDouble(),
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x33000000),
                        blurRadius: 8,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.navigation_rounded,
                    color: Colors.white,
                    size: 30,
                  ),
                ),
              ),
            ),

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
                          widget.routeInfo.isSafeRoute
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
                              widget.routeInfo.isSafeRoute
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
                              '안심점수 ${widget.routeInfo.safetyScore.toStringAsFixed(0)}점 · '
                              '방지턱 ${widget.routeInfo.bumpsOnRoute.length}개',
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

          // 시뮬레이션(테스트) 모드 배지.
          // 상단 패널에 가리지 않도록 Stack의 마지막에 둔다.
          if (widget.simulationMode)
            Positioned(
              top: MediaQuery.of(context).padding.top + 8,
              right: 16,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.orange,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  '시뮬레이션',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
