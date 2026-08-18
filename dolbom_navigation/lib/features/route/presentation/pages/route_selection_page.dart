import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/models/route_info.dart';
import '../../../../shared/providers/service_providers.dart';
import '../../../home/presentation/widgets/map_placeholder.dart';

/// 화면 4: 경로 선택
/// 안심 경로(핑크) vs 일반 경로(파랑) 토글, 안심점수 표시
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

  @override
  void initState() {
    super.initState();
    _searchRoutes();
  }

  Future<void> _searchRoutes() async {
    final kakaoBridge = ref.read(kakaoBridgeProvider);
    final safetyService = ref.read(safetyScoreServiceProvider);

    try {
      // 1. Kakao SDK 경로 탐색
      final rawRoutes = await kakaoBridge.searchRoutes(
        startLat: widget.startLat,
        startLng: widget.startLng,
        endLat: widget.endLat,
        endLng: widget.endLng,
      );

      // 2. 안심점수 계산 및 순위 정렬
      final rankedRoutes = await safetyService.rankRoutes(routes: rawRoutes);

      setState(() {
        _routes = rankedRoutes;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // 지도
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
                            color: Colors.black.withOpacity(0.08),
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
            child: _isLoading
                ? _buildLoading()
                : _buildRouteCards(),
          ),
        ],
      ),
    );
  }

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
              color: Colors.black.withOpacity(0.1),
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
        child: const Text(
          '경로를 찾을 수 없습니다.',
          style: TextStyle(fontSize: 15, color: AppColors.textSecondary),
          textAlign: TextAlign.center,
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
              onTap: () => setState(() => _selectedIndex = index),
            );
          }),

          // 안내 시작 버튼
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: ElevatedButton(
              onPressed: () {
                final selectedRoute = _routes[_selectedIndex];
                context.push('/navigation', extra: selectedRoute.routeId);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: _routes[_selectedIndex].isSafeRoute
                    ? AppColors.primary
                    : AppColors.normalRoute,
              ),
              child: Text(
                _routes[_selectedIndex].isSafeRoute
                    ? '안심 경로로 안내 시작'
                    : '이 경로로 안내 시작',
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
    final cardColor = route.isSafeRoute ? AppColors.safeRoute : AppColors.normalRoute;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected ? cardColor.withOpacity(0.08) : Colors.white,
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
                color: cardColor.withOpacity(0.15),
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
                      if (route.isSafeRoute)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          margin: const EdgeInsets.only(right: 8),
                          decoration: BoxDecoration(
                            color: AppColors.primary,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            '안심',
                            style: TextStyle(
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
                      Text(
                        '안심점수 ${route.safetyScore.toStringAsFixed(0)}점',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: _scoreColor(route.safetyScore),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '방지턱 ${route.bumpsOnRoute.length}개',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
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
