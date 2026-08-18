import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/models/speed_bump.dart';

/// 방지턱 접근 경고 오버레이
/// 내비게이션 중 방지턱에 가까워지면 표시
class BumpWarningOverlay extends StatelessWidget {
  final SpeedBump bump;
  final int distanceMeters;
  final VoidCallback? onDismiss;

  const BumpWarningOverlay({
    super.key,
    required this.bump,
    required this.distanceMeters,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final level = bump.impactLevel;
    final color = _levelColor(level);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          // 경고 아이콘
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.warning_amber_rounded,
              color: Colors.white,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),

          // 정보
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${distanceMeters}m 앞 방지턱',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '높이 ${bump.heightCm}cm · ${_levelText(level)}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),

          if (onDismiss != null)
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 18),
              color: AppColors.textHint,
            ),
        ],
      ),
    );
  }

  Color _levelColor(ImpactLevel level) {
    switch (level) {
      case ImpactLevel.danger:
        return AppColors.impactDanger;
      case ImpactLevel.caution:
        return AppColors.impactCaution;
      case ImpactLevel.safe:
        return AppColors.impactSafe;
    }
  }

  String _levelText(ImpactLevel level) {
    switch (level) {
      case ImpactLevel.danger:
        return '서행하세요';
      case ImpactLevel.caution:
        return '주의하세요';
      case ImpactLevel.safe:
        return '낮은 충격';
    }
  }
}
