import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../shared/providers/service_providers.dart';

/// 설정 상태 Provider
final timeFilterProvider = StateProvider<double>(
  (ref) => AppConstants.defaultTimeFilterRatio,
);
final notificationEnabledProvider = StateProvider<bool>((ref) => true);
final dataCollectionEnabledProvider = StateProvider<bool>((ref) => true);

/// 화면 6: 설정
/// 시간 비율 조절 (+/- 버튼), 알림/데이터 수집 토글
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeFilter = ref.watch(timeFilterProvider);
    final notificationEnabled = ref.watch(notificationEnabledProvider);
    final dataCollection = ref.watch(dataCollectionEnabledProvider);

    final dbState = ref.watch(dbInitializedProvider);
    final bumpCountText = dbState.when(
      data: (count) => '${_formatNumber(count)}건',
      loading: () => '로딩 중...',
      error: (_, __) => '조회 실패',
    );

    final timePercent = ((timeFilter - 1.0) * 100).round();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.pop(),
          icon: const Icon(Icons.arrow_back_ios_new, size: 20),
        ),
        title: const Text('설정'),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          // ── 안심 경로 설정 ──
          _SectionHeader(title: '안심 경로'),

          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '허용 우회 시간',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  '최단 경로 대비 허용하는 추가 소요 시간입니다.\n높일수록 더 안전한 경로를 찾을 수 있어요.',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 16),

                // +/- 버튼
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _CircleStepButton(
                      icon: Icons.remove,
                      onTap: () {
                        final current = ref.read(timeFilterProvider);
                        if (current > 1.05) {
                          ref.read(timeFilterProvider.notifier).state =
                              current - 0.05;
                        }
                      },
                    ),
                    const SizedBox(width: 24),
                    Container(
                      width: 80,
                      alignment: Alignment.center,
                      child: Text(
                        '+$timePercent%',
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    _CircleStepButton(
                      icon: Icons.add,
                      onTap: () {
                        final current = ref.read(timeFilterProvider);
                        if (current < 1.50) {
                          ref.read(timeFilterProvider.notifier).state =
                              current + 0.05;
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    '최단 경로보다 $timePercent% 더 걸려도 안전한 경로 탐색',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textHint,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // ── 알림 설정 ──
          _SectionHeader(title: '알림'),

          _SettingToggle(
            icon: Icons.notifications_outlined,
            title: '방지턱 접근 알림',
            subtitle: '경로 위 방지턱에 가까워지면 알림으로 알려드려요',
            value: notificationEnabled,
            onChanged: (v) {
              ref.read(notificationEnabledProvider.notifier).state = v;
            },
          ),

          const SizedBox(height: 16),

          // ── 데이터 설정 ──
          _SectionHeader(title: '데이터'),

          _SettingToggle(
            icon: Icons.sensors_rounded,
            title: '주행 데이터 수집',
            subtitle: '가속도 센서로 미등록 방지턱을 자동으로 찾아요.\n수집된 데이터는 익명으로 처리됩니다.',
            value: dataCollection,
            onChanged: (v) {
              ref.read(dataCollectionEnabledProvider.notifier).state = v;
            },
          ),

          const SizedBox(height: 16),

          // ── 정보 ──
          _SectionHeader(title: '정보'),

          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                _InfoRow(title: '앱 버전', value: '1.0.0'),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _InfoRow(title: '방지턱 데이터', value: bumpCountText),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _InfoRow(title: '데이터 출처', value: '행정안전부'),
              ],
            ),
          ),

          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

  /// 숫자 천 단위 콤마 포맷
  static String _formatNumber(int n) {
    final str = n.toString();
    final buf = StringBuffer();
    for (int i = 0; i < str.length; i++) {
      if (i > 0 && (str.length - i) % 3 == 0) buf.write(',');
      buf.write(str[i]);
    }
    return buf.toString();
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.textHint,
        ),
      ),
    );
  }
}

class _CircleStepButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _CircleStepButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: AppColors.primarySurface,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.primaryLight),
        ),
        child: Icon(icon, color: AppColors.primary, size: 22),
      ),
    );
  }
}

class _SettingToggle extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SettingToggle({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.primarySurface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: AppColors.primary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeColor: AppColors.primary,
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String title;
  final String value;

  const _InfoRow({required this.title, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              color: AppColors.textPrimary,
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 14,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
