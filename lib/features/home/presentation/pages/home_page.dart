import 'package:flutter/foundation.dart';
// kakao_map_sdk의 Route와 이름이 겹쳐 material의 Route를 숨긴다(이 화면에서 미사용).
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:kakao_map_sdk/kakao_map_sdk.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/utils/marker_utils.dart';
import '../../../../core/utils/platform_utils.dart';
import '../widgets/home_bottom_sheet.dart';
import '../widgets/map_placeholder.dart';

/// 화면 2: 홈
/// 전면 지도 배경 + 상단 오버레이 + 드래그 가능 바텀시트
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  KakaoMapController? _mapController;
  Poi? _myLocationPoi;

  /// 현재 위치를 지도 중심으로 옮기고 네이티브 마커(POI)로 표시한다.
  Future<void> _moveToCurrentLocation(KakaoMapController controller) async {
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        debugPrint('[Home] 위치 권한 거부됨');
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      final latLng = LatLng(position.latitude, position.longitude);

      await controller.moveCamera(
        CameraUpdate.newCenterPosition(latLng, zoomLevel: 16),
      );

      // 화면 고정 오버레이가 아니라 지도 좌표에 붙는 네이티브 마커를 쓴다.
      if (_myLocationPoi == null) {
        final icon = KImage.fromData(
          await createCircleMarkerPng(AppColors.primary, '', 40),
          20,
          20,
        );
        _myLocationPoi = await controller.labelLayer.addPoi(
          latLng,
          style: PoiStyle(icon: icon),
        );
      } else {
        await _myLocationPoi!.move(latLng);
      }

      if (kDebugMode) {
        debugPrint('[Home] 현재 위치: ${position.latitude}, ${position.longitude}');
      }
    } catch (e) {
      debugPrint('[Home] 현재 위치 표시 실패: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // 전면 지도. 카카오맵 미지원 ABI에서는 자리표시자로 대체한다.
          if (PlatformUtils.supportsKakaoMap)
            KakaoMap(
              onMapReady: (controller) {
                _mapController = controller;
                _moveToCurrentLocation(controller);
              },
              onMapError: (e) => debugPrint('[Home] 지도 오류: $e'),
            )
          else
            const MapPlaceholder(),

          // 상단 오버레이
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 인사말
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '안녕하세요 👋',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      IconButton(
                        onPressed: () => context.push('/settings'),
                        icon: const Icon(Icons.settings_outlined),
                        color: AppColors.textSecondary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 검색 바
                  GestureDetector(
                    onTap: () => context.push('/search'),
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.08),
                            blurRadius: 12,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.search, color: AppColors.textHint, size: 20),
                          SizedBox(width: 10),
                          Text(
                            '어디로 갈까요?',
                            style: TextStyle(
                              color: AppColors.textHint,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 빠른 액션
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _QuickAction(
                        icon: Icons.home_rounded,
                        label: '집',
                        onTap: () {},
                      ),
                      _QuickAction(
                        icon: Icons.business_rounded,
                        label: '회사',
                        onTap: () {},
                      ),
                      _QuickAction(
                        icon: Icons.local_hospital_rounded,
                        label: '병원',
                        onTap: () {},
                      ),
                      _QuickAction(
                        icon: Icons.star_rounded,
                        label: '즐겨찾기',
                        onTap: () {},
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // 드래그 가능 바텀시트
          const HomeBottomSheet(),
        ],
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.06),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(icon, color: AppColors.primary, size: 22),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
