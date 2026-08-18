import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_colors.dart';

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

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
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

  @override
  Widget build(BuildContext context) {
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
                              onSubmitted: (value) {
                                if (value.isNotEmpty) {
                                  // TODO: 장소 검색 API 호출
                                  context.push('/route-selection', extra: {
                                    'startLat': 37.5665,
                                    'startLng': 126.9780,
                                    'endLat': 37.4979,
                                    'endLng': 127.0276,
                                    'destinationName': value,
                                  });
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 최근/즐겨찾기 탭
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

            // 탭 내용
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  // 최근 탭
                  _buildRecentList(),
                  // 즐겨찾기 탭
                  _buildFavoriteList(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentList() {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: const [
        _PlaceListItem(
          icon: Icons.access_time,
          title: '삼성서울병원',
          subtitle: '서울 강남구 일원로 81',
        ),
        _PlaceListItem(
          icon: Icons.access_time,
          title: '이대서울병원',
          subtitle: '서울 강서구 가양대로 260',
        ),
        _PlaceListItem(
          icon: Icons.access_time,
          title: '코엑스',
          subtitle: '서울 강남구 영동대로 513',
        ),
      ],
    );
  }

  Widget _buildFavoriteList() {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: const [
        _PlaceListItem(
          icon: Icons.star_rounded,
          iconColor: Color(0xFFFFB800),
          title: '집',
          subtitle: '서울 관악구 봉천동',
        ),
        _PlaceListItem(
          icon: Icons.star_rounded,
          iconColor: Color(0xFFFFB800),
          title: '회사',
          subtitle: '서울 강남구 테헤란로 152',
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

  const _PlaceListItem({
    required this.icon,
    required this.title,
    required this.subtitle,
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
      onTap: () {
        context.push('/route-selection', extra: {
          'startLat': 37.5665,
          'startLng': 126.9780,
          'endLat': 37.4979,
          'endLng': 127.0276,
          'destinationName': title,
        });
      },
    );
  }
}
