import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_colors.dart';

/// GPS를 못 받았을 때 쓰는 기본 출발지 (서울시청)
const _fallbackLat = 37.5665;
const _fallbackLng = 126.9780;

/// 화면 3: 검색
/// 출발지/목적지 입력, 최근/즐겨찾기 탭
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _startController = TextEditingController(text: '현재 위치');
  final _endController = TextEditingController();
  final _endFocusNode = FocusNode();
  final _dio = Dio();

  double? _currentLat;
  double? _currentLng;

  List<Map<String, dynamic>> _searchResults = [];
  bool _isSearching = false;
  String? _searchError;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _getCurrentLocation();
    // 자동으로 목적지 입력에 포커스
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _endFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _startController.dispose();
    _endController.dispose();
    _endFocusNode.dispose();
    super.dispose();
  }

  Future<void> _getCurrentLocation() async {
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return; // 기본값(서울시청)으로 진행
      }
      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      if (!mounted) return;
      setState(() {
        _currentLat = position.latitude;
        _currentLng = position.longitude;
      });
    } catch (_) {
      // GPS 실패 시 기본값 사용. 별도 처리 없음.
    }
  }

  /// 카카오 로컬 키워드 검색으로 장소명 → 좌표 조회
  Future<void> _searchPlace(String query) async {
    if (query.isEmpty) return;
    setState(() {
      _isSearching = true;
      _searchError = null;
    });

    try {
      final apiKey = dotenv.env['KAKAO_REST_API_KEY'] ?? '';
      final response = await _dio.get(
        'https://dapi.kakao.com/v2/local/search/keyword.json',
        options: Options(headers: {'Authorization': 'KakaoAK $apiKey'}),
        queryParameters: {'query': query, 'size': 10},
      );

      final documents = (response.data['documents'] as List?) ?? [];
      if (!mounted) return;
      setState(() {
        _searchResults = documents
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
        _isSearching = false;
        _searchError = _searchResults.isEmpty ? '검색 결과가 없습니다.' : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _searchError = '장소를 검색하지 못했습니다.';
      });
    }
  }

  /// 검색 결과의 x=경도(lng), y=위도(lat) 임에 주의.
  void _selectPlace(Map<String, dynamic> place) {
    final endLat = double.tryParse('${place['y'] ?? ''}');
    final endLng = double.tryParse('${place['x'] ?? ''}');
    if (endLat == null || endLng == null) return;

    _goToRouteSelection(
      endLat: endLat,
      endLng: endLng,
      name: '${place['place_name'] ?? ''}',
    );
  }

  void _goToRouteSelection({
    required double endLat,
    required double endLng,
    required String name,
  }) {
    context.push('/route-selection', extra: {
      'startLat': _currentLat ?? _fallbackLat,
      'startLng': _currentLng ?? _fallbackLng,
      'endLat': endLat,
      'endLng': endLng,
      'destinationName': name,
    });
  }

  @override
  Widget build(BuildContext context) {
    final showResults =
        _isSearching || _searchError != null || _searchResults.isNotEmpty;

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            // 상단 입력 영역
            Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x0A000000),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                children: [
                  // 뒤로가기 + 입력 필드
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => context.pop(),
                        icon: const Icon(Icons.arrow_back_ios_new, size: 20),
                        color: AppColors.textPrimary,
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            // 출발지
                            _SearchField(
                              controller: _startController,
                              hint: '출발지',
                              prefixIcon: Icons.circle,
                              prefixColor: AppColors.success,
                              prefixSize: 10,
                            ),
                            const SizedBox(height: 8),
                            // 목적지
                            _SearchField(
                              controller: _endController,
                              focusNode: _endFocusNode,
                              hint: '목적지를 입력하세요',
                              prefixIcon: Icons.circle,
                              prefixColor: AppColors.primary,
                              prefixSize: 10,
                              onSubmitted: _searchPlace,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 검색 결과를 보여주는 동안에는 탭을 숨긴다
                  if (!showResults)
                    TabBar(
                      controller: _tabController,
                      labelColor: AppColors.primary,
                      unselectedLabelColor: AppColors.textHint,
                      indicatorColor: AppColors.primary,
                      indicatorSize: TabBarIndicatorSize.label,
                      labelStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      tabs: const [
                        Tab(text: '최근'),
                        Tab(text: '즐겨찾기'),
                      ],
                    ),
                ],
              ),
            ),

            // 본문
            Expanded(
              child: showResults
                  ? _buildSearchResults()
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildRecentList(),
                        _buildFavoriteList(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchResults() {
    if (_isSearching) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }
    if (_searchError != null) {
      return Center(
        child: Text(
          _searchError!,
          style: const TextStyle(fontSize: 15, color: AppColors.textSecondary),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _searchResults.length,
      itemBuilder: (context, index) {
        final place = _searchResults[index];
        final address = place['road_address_name'] as String?;
        return _PlaceListItem(
          icon: Icons.place_outlined,
          title: '${place['place_name'] ?? ''}',
          subtitle: (address != null && address.isNotEmpty)
              ? address
              : '${place['address_name'] ?? ''}',
          onTap: () => _selectPlace(place),
        );
      },
    );
  }

  Widget _buildRecentList() {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        _PlaceListItem(
          icon: Icons.access_time,
          title: '삼성서울병원',
          subtitle: '서울 강남구 일원로 81',
          onTap: () => _goToRouteSelection(
            endLat: 37.4882,
            endLng: 127.0856,
            name: '삼성서울병원',
          ),
        ),
        _PlaceListItem(
          icon: Icons.access_time,
          title: '이대서울병원',
          subtitle: '서울 강서구 가양대로 260',
          onTap: () => _goToRouteSelection(
            endLat: 37.5499,
            endLng: 126.8533,
            name: '이대서울병원',
          ),
        ),
        _PlaceListItem(
          icon: Icons.access_time,
          title: '코엑스',
          subtitle: '서울 강남구 영동대로 513',
          onTap: () => _goToRouteSelection(
            endLat: 37.5130,
            endLng: 127.0596,
            name: '코엑스',
          ),
        ),
      ],
    );
  }

  Widget _buildFavoriteList() {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        _PlaceListItem(
          icon: Icons.star_rounded,
          iconColor: const Color(0xFFFFB800),
          title: '집',
          subtitle: '서울 관악구 봉천동',
          onTap: () => _goToRouteSelection(
            endLat: 37.4783,
            endLng: 126.9516,
            name: '집',
          ),
        ),
        _PlaceListItem(
          icon: Icons.star_rounded,
          iconColor: const Color(0xFFFFB800),
          title: '회사',
          subtitle: '서울 강남구 테헤란로 152',
          onTap: () => _goToRouteSelection(
            endLat: 37.5013,
            endLng: 127.0396,
            name: '회사',
          ),
        ),
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final IconData prefixIcon;
  final Color prefixColor;
  final double prefixSize;
  final ValueChanged<String>? onSubmitted;

  const _SearchField({
    required this.controller,
    this.focusNode,
    required this.hint,
    required this.prefixIcon,
    required this.prefixColor,
    required this.prefixSize,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      onSubmitted: onSubmitted,
      textInputAction: TextInputAction.search,
      style: const TextStyle(fontSize: 15),
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: Padding(
          padding: const EdgeInsets.all(14),
          child: Icon(prefixIcon, size: prefixSize, color: prefixColor),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 40),
        filled: true,
        fillColor: AppColors.divider,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
    );
  }
}

class _PlaceListItem extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _PlaceListItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.iconColor = AppColors.textHint,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: iconColor, size: 20),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(
          fontSize: 13,
          color: AppColors.textSecondary,
        ),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      onTap: onTap,
    );
  }
}
