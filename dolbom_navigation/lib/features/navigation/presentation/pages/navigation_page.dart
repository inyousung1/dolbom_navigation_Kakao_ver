import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../shared/providers/service_providers.dart';
import '../../../home/presentation/widgets/map_placeholder.dart';

/// 화면 5: 내비게이션
/// 경로 안내 중 화면 — 화살표 마커, 그라데이션 경로선,
/// TBT(Turn-by-Turn) 안내, 방지턱 경고
class NavigationPage extends ConsumerStatefulWidget {
  final String routeId;

  const NavigationPage({super.key, required this.routeId});

  @override
  ConsumerState<NavigationPage> createState() => _NavigationPageState();
}

class _NavigationPageState extends ConsumerState<NavigationPage> {
  StreamSubscription? _navEventSub;
  String _currentRoad = '테헤란로';
  String _nextDirection = '직진';
  int _nextDistanceM = 350;
  int _remainingMin = 23;
  int _remainingDistanceKm = 5;
  double _currentSpeed = 45;

  @override
  void initState() {
    super.initState();
    _startNavigation();
  }

  Future<void> _startNavigation() async {
    final kakaoBridge = ref.read(kakaoBridgeProvider);
    await kakaoBridge.startNavigation(routeId: widget.routeId);

    // 내비게이션 이벤트 수신
    _navEventSub = kakaoBridge.navigationEvents.listen((event) {
      final type = event['type'] as String?;
      if (type == 'turn_by_turn') {
        setState(() {
          _nextDirection = event['direction'] as String? ?? '직진';
          _nextDistanceM = event['distance'] as int? ?? 0;
          _currentRoad = event['roadName'] as String? ?? '';
        });
      } else if (type == 'location_update') {
        setState(() {
          _currentSpeed = (event['speed'] as num?)?.toDouble() ?? 0;
        });
      }
    });
  }

  @override
  void dispose() {
    _navEventSub?.cancel();
    ref.read(kakaoBridgeProvider).stopNavigation();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // 지도
          const MapPlaceholder(),

          // 화살표 방향 마커 (위쪽 직진)
          Positioned(
            top: MediaQuery.of(context).size.height * 0.35,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 3),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withOpacity(0.4),
                      blurRadius: 12,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.navigation_rounded,
                  color: Colors.white,
                  size: 28,
                ),
              ),
            ),
          ),

          // 상단 TBT 안내 패널
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withOpacity(0.3),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    // 방향 아이콘
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        _directionIcon(_nextDirection),
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 14),

                    // 안내 텍스트
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${_nextDistanceM}m 앞',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$_currentRoad에서 $_nextDirection',
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.85),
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
                  // 잔여 시간
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$_remainingMin분',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        '${_remainingDistanceKm}km 남음',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),

                  // 현재 속도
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

                  // 안내 종료 버튼
                  GestureDetector(
                    onTap: () {
                      context.go('/home');
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.error.withOpacity(0.1),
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

          // 방지턱 경고 (조건부 표시)
          // TODO: 방지턱 접근 시 팝업 경고 표시
        ],
      ),
    );
  }

  IconData _directionIcon(String direction) {
    switch (direction) {
      case '좌회전':
        return Icons.turn_left_rounded;
      case '우회전':
        return Icons.turn_right_rounded;
      case '유턴':
        return Icons.u_turn_left_rounded;
      default:
        return Icons.straight_rounded;
    }
  }
}
