import 'package:flutter/foundation.dart';
// kakao_map_sdk의 Route와 이름이 겹쳐 material의 Route를 숨긴다(이 화면에서 미사용).
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kakao_map_sdk/kakao_map_sdk.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/models/route_info.dart';
import '../../../../core/utils/marker_utils.dart';
import '../../../../core/utils/platform_utils.dart';
import '../../../../shared/providers/service_providers.dart';
import '../../../home/presentation/widgets/map_placeholder.dart';

/// 화면 4: 경로 선택
/// 안심 경로(핑크) vs 최단 경로(파랑), 안심점수 표시
class RouteSelectionPage extends ConsumerStatefulWidget {
  final double startLat;
  final double startLng;
  final double endLat;
  final double endLng;
  final String destinationName;

  const RouteSelectionPage({
    super.key,
    required this.startLat,
    required this.startLng,
    required this.endLat,
    required this.endLng,
    required this.destinationName,
  });

  @override
  ConsumerState<RouteSelectionPage> createState() => _RouteSelectionPageState();
}

class _RouteSelectionPageState extends ConsumerState<RouteSelectionPage> {
  List<RouteInfo> _routes = [];
  bool _isLoading = true;
  int _selectedIndex = 0;
  String? _errorMessage;

  KakaoMapController? _mapController;

  // SDK에 clearAll이 없어 직접 추가한 오버레이를 추적해 개별 제거한다.
  final List<Route> _drawnRoutes = [];
  final List<Poi> _drawnPois = [];

  // 런타임 생성 마커 아이콘 (에셋 PNG 불필요). 한 번 만들어 재사용.
  KImage? _bumpIcon;
  KImage? _startIcon;
  KImage? _endIcon;

  @override
  void initState() {
    super.initState();
    _searchRoutes();
  }

  Future<void> _searchRoutes() async {
    final backendService = ref.read(backendRouteProvider);

    try {
      // 백엔드가 T-map 다중 경로 탐색 + 방지턱 매칭 + 점수 산출을 일괄 처리.
      // 반환값은 이미 [안심경로, 최단경로] 2개로 정렬되어 있다.
      final rankedRoutes = await backendService.searchRoutes(
        startLat: widget.startLat,
        startLng: widget.startLng,
        endLat: widget.endLat,
        endLng: widget.endLng,
      );

      if (rankedRoutes.isEmpty) {
        if (!mounted) return;
        setState(() {
          _isLoading = false;
          _errorMessage = '경로를 찾을 수 없습니다. 목적지를 확인해 주세요.';
        });
        return;
      }

      if (!mounted) return;
      setState(() {
        _routes = rankedRoutes;
        _isLoading = false;
      });

      // 지도에 경로 그리기 (지도가 아직 준비 안 됐으면 onMapReady에서 그린다)
      await _drawRoutesOnMap();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = '경로 탐색 중 오류가 발생했습니다.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // 지도 (PlatformView). 상단바·하단 카드가 위에 겹쳐 그려진다.
          // 카카오맵 미지원 ABI(x86_64 에뮬레이터)에서는 자리표시자로 대체한다.
          if (PlatformUtils.supportsKakaoMap)
            KakaoMap(
              option: KakaoMapOption(
                position: LatLng(
                  (widget.startLat + widget.endLat) / 2,
                  (widget.startLng + widget.endLng) / 2,
                ),
                zoomLevel: 12,
                mapType: MapType.normal,
              ),
              onMapReady: (controller) {
                _mapController = controller;
                if (kDebugMode) debugPrint('[Map] KakaoMap 준비 완료');
                // 경로 탐색이 지도보다 먼저 끝났을 수 있다.
                if (_routes.isNotEmpty) _drawRoutesOnMap();
              },
              onMapError: (e) => debugPrint('[Map] 지도 오류: $e'),
            )
          else
            const MapPlaceholder(),

          // 상단바
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  _circleButton(Icons.arrow_back_ios_new, () => context.pop()),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: Text(
                        widget.destinationName,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 하단 경로 카드
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _isLoading ? _buildLoading() : _buildRouteCards(),
          ),
        ],
      ),
    );
  }

  // ── 지도 렌더링 ──

  /// 지도에 경로 폴리라인 + 방지턱/출발·도착 마커 표시 후 카메라 피팅
  Future<void> _drawRoutesOnMap() async {
    final controller = _mapController;
    if (controller == null || _routes.isEmpty) return;

    // 1. 기존 오버레이 제거 (SDK에 clearAll이 없어 개별 제거)
    for (final r in _drawnRoutes) {
      try {
        await controller.routeLayer.removeRoute(r);
      } catch (_) {}
    }
    _drawnRoutes.clear();
    for (final p in _drawnPois) {
      try {
        await controller.labelLayer.removePoi(p);
      } catch (_) {}
    }
    _drawnPois.clear();

    if (kDebugMode) {
      debugPrint('[Map] 경로 ${_routes.length}개 지도에 표시');
      for (final r in _routes) {
        debugPrint(
            '  ${r.routeId}: 폴리라인 ${r.polyline.length}점, 방지턱 ${r.bumpsOnRoute.length}개');
      }
    }

    final allPoints = <LatLng>[];

    // 2. 비선택 경로를 먼저 그려 선택 경로가 위에 오도록 한다.
    for (int i = _routes.length - 1; i >= 0; i--) {
      final route = _routes[i];
      final isSelected = i == _selectedIndex;
      final isSafe = route.isSafeRoute;

      // RoutePoint(lat, lng) → LatLng(lat, lng) : 순서 동일
      final coords =
          route.polyline.map((p) => LatLng(p.latitude, p.longitude)).toList();
      if (coords.length < 2) continue;
      allPoints.addAll(coords);

      final baseColor = isSafe ? AppColors.safeRoute : AppColors.normalRoute;
      final strokeColor =
          isSafe ? AppColors.safeRouteStroke : AppColors.normalRouteStroke;

      try {
        final drawn = await controller.routeLayer.addRoute(
          coords,
          RouteStyle(
            isSelected ? baseColor : baseColor.withValues(alpha: 0.4),
            isSelected ? 12.0 : 8.0,
            strokeWidth: 2.0,
            strokeColor:
                isSelected ? strokeColor : Colors.white.withValues(alpha: 0.3),
          ),
          zOrder: isSelected ? 20000 : 10000,
        );
        _drawnRoutes.add(drawn);
      } catch (e) {
        debugPrint('[Map] 경로선 추가 실패: $e');
      }
    }

    // 3. 선택 경로의 방지턱 마커 + 출발/도착 마커
    await _drawBumpMarkers(_routes[_selectedIndex]);
    await _drawEndpointMarkers();

    // 4. 두 경로가 모두 보이도록 카메라 피팅
    if (allPoints.isNotEmpty) {
      try {
        await controller.moveCamera(
          CameraUpdate.fitMapPoints(allPoints, padding: 60),
          animation: const CameraAnimation(500),
        );
        if (kDebugMode) debugPrint('[Map] 카메라 피팅 완료');
      } catch (e) {
        debugPrint('[Map] 카메라 피팅 실패: $e');
      }
    }
  }

  /// 선택된 경로의 방지턱 마커 표시
  Future<void> _drawBumpMarkers(RouteInfo route) async {
    final controller = _mapController;
    if (controller == null || route.bumpsOnRoute.isEmpty) return;

    _bumpIcon ??= KImage.fromData(
      await createCircleMarkerPng(AppColors.impactDanger, '!', 48),
      24,
      24,
    );

    for (final bump in route.bumpsOnRoute) {
      try {
        final poi = await controller.labelLayer.addPoi(
          LatLng(bump.latitude, bump.longitude),
          style: PoiStyle(icon: _bumpIcon),
        );
        _drawnPois.add(poi);
      } catch (e) {
        debugPrint('[Map] 방지턱 마커 추가 실패: $e');
        break; // 첫 실패면 나머지도 같은 원인이므로 중단
      }
    }
  }

  /// 출발지, 도착지 마커 표시
  Future<void> _drawEndpointMarkers() async {
    final controller = _mapController;
    if (controller == null) return;

    _startIcon ??= KImage.fromData(
      await createCircleMarkerPng(AppColors.success, '출', 64),
      32,
      32,
    );
    _endIcon ??= KImage.fromData(
      await createCircleMarkerPng(AppColors.primary, '도', 64),
      32,
      32,
    );

    for (final entry in <(LatLng, KImage?)>[
      (LatLng(widget.startLat, widget.startLng), _startIcon),
      (LatLng(widget.endLat, widget.endLng), _endIcon),
    ]) {
      try {
        final poi = await controller.labelLayer.addPoi(
          entry.$1,
          style: PoiStyle(icon: entry.$2),
        );
        _drawnPois.add(poi);
      } catch (e) {
        debugPrint('[Map] 출발/도착 마커 실패: $e');
      }
    }
  }

  /// 내비게이션 시작. 길게 누르면 [simulationMode]로 진입한다.
  ///
  /// 폴리라인·방지턱까지 넘겨야 내비게이션 화면이 지도를 그릴 수 있다.
  void _startNavigation({required bool simulationMode}) {
    context.push('/navigation', extra: {
      'routeInfo': _routes[_selectedIndex],
      'simulationMode': simulationMode,
    });
  }

  // ── UI 조각 ──

  Widget _circleButton(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 8,
            ),
          ],
        ),
        child: Icon(icon, size: 18, color: AppColors.textPrimary),
      ),
    );
  }

  Widget _buildLoading() {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: AppColors.primary),
          SizedBox(height: 16),
          Text(
            '안심 경로를 찾고 있어요...',
            style: TextStyle(
              fontSize: 15,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRouteCards() {
    if (_routes.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(32),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _errorMessage ?? '경로를 찾을 수 없습니다.',
              style: const TextStyle(
                fontSize: 15,
                color: AppColors.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () {
                setState(() {
                  _isLoading = true;
                  _errorMessage = null;
                });
                _searchRoutes();
              },
              child: const Text('다시 시도'),
            ),
          ],
        ),
      );
    }

    return Container(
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 핸들
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 12, bottom: 16),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // 경로 카드 리스트
          ...List.generate(_routes.length, (index) {
            final route = _routes[index];
            final isSelected = index == _selectedIndex;
            return _RouteCard(
              route: route,
              isSelected: isSelected,
              onTap: () {
                setState(() => _selectedIndex = index);
                _drawRoutesOnMap(); // 선택 상태를 지도에 반영
              },
            );
          }),

          // 안내 시작 버튼 (길게 누르면 시뮬레이션 모드)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: GestureDetector(
              onLongPress: () => _startNavigation(simulationMode: true),
              child: ElevatedButton(
                onPressed: () => _startNavigation(simulationMode: false),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _routes[_selectedIndex].isSafeRoute
                      ? AppColors.primary
                      : AppColors.normalRoute,
                ),
                child: Text(
                  _routes[_selectedIndex].isSafeRoute
                      ? '안심 경로로 안내 시작'
                      : '최단 경로로 안내 시작',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteCard extends StatelessWidget {
  final RouteInfo route;
  final bool isSelected;
  final VoidCallback onTap;

  const _RouteCard({
    required this.route,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cardColor =
        route.isSafeRoute ? AppColors.safeRoute : AppColors.normalRoute;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected ? cardColor.withValues(alpha: 0.08) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? cardColor : AppColors.border,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            // 경로 아이콘
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: cardColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                route.isSafeRoute
                    ? Icons.shield_rounded
                    : Icons.directions_car_rounded,
                color: cardColor,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),

            // 정보
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      // 안심/최단 두 카드 모두 뱃지를 표시한다.
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: route.isSafeRoute
                              ? AppColors.primary // 핑크
                              : AppColors.normalRoute, // 파랑
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          route.isSafeRoute ? '안심' : '최단',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        route.formattedDuration,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        route.formattedDistance,
                        style: const TextStyle(
                          fontSize: 14,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      // 스쿨존 회피로 안심경로를 정한 경우에는 안심점수 대신
                      // 안내 문구를 보여준다. 이때 안심경로는 점수와 무관하게
                      // 채택되므로 점수를 나란히 두면 카드끼리 모순돼 보인다.
                      // 방지턱 개수도 같은 이유로 숨긴다. 개수를 남겨두면
                      // 안심경로 쪽이 더 많게 나올 수 있어 점수를 숨긴 의미가
                      // 없어진다.
                      Flexible(
                        child: route.showSafetyScore
                            ? Text(
                                '안심점수 ${route.safetyScore.toStringAsFixed(0)}점',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: _scoreColor(route.safetyScore),
                                ),
                              )
                            : Text(
                                route.isSafeRoute
                                    ? '스쿨존을 피해가요'
                                    : (route.note ?? '스쿨존이 많아요'),
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: route.isSafeRoute
                                      ? AppColors.safeRouteStroke
                                      : AppColors.warning,
                                ),
                              ),
                      ),
                      if (route.showSafetyScore) ...[
                        const SizedBox(width: 8),
                        Text(
                          '방지턱 ${route.bumpsOnRoute.length}개',
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),

            // 선택 라디오
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? cardColor : AppColors.border,
                  width: 2,
                ),
              ),
              child: isSelected
                  ? Center(
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: cardColor,
                        ),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Color _scoreColor(double score) {
    if (score >= 80) return AppColors.impactSafe;
    if (score >= 60) return AppColors.impactCaution;
    return AppColors.impactDanger;
  }
}
