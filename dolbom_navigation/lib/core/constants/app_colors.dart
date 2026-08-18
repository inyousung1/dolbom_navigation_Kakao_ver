import 'package:flutter/material.dart';

/// 돌봄 내비게이션 컬러 팔레트
/// 임산부 친화적 부드러운 핑크 톤 기반
class AppColors {
  AppColors._();

  // 프라이머리 (핑크 계열)
  static const Color primary = Color(0xFFF8A4BC);
  static const Color primaryLight = Color(0xFFFCD5E0);
  static const Color primaryDark = Color(0xFFE8839E);
  static const Color primarySurface = Color(0xFFFFF0F5);

  // 안심 경로 (핑크)
  static const Color safeRoute = Color(0xFFF8A4BC);
  static const Color safeRouteStroke = Color(0xFFE8839E);

  // 일반 경로 (블루)
  static const Color normalRoute = Color(0xFF6B9CFF);
  static const Color normalRouteStroke = Color(0xFF4A7FE5);

  // 충격점수 색상
  static const Color impactSafe = Color(0xFF4CAF50);     // < 0.5 안전
  static const Color impactCaution = Color(0xFFFF9800);   // 0.5~1.0 주의
  static const Color impactDanger = Color(0xFFF44336);    // >= 1.0 위험

  // 중립
  static const Color background = Color(0xFFFAFAFA);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color textPrimary = Color(0xFF1A1A2E);
  static const Color textSecondary = Color(0xFF6B7280);
  static const Color textHint = Color(0xFF9CA3AF);
  static const Color border = Color(0xFFE5E7EB);
  static const Color divider = Color(0xFFF3F4F6);

  // 상태
  static const Color error = Color(0xFFEF4444);
  static const Color success = Color(0xFF10B981);
  static const Color warning = Color(0xFFF59E0B);

  // 그라데이션
  static const LinearGradient primaryGradient = LinearGradient(
    colors: [Color(0xFFF8A4BC), Color(0xFFFCD5E0)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // 경로선 페이드 그라데이션 (내비게이션 화면용)
  static const LinearGradient routeFadeGradient = LinearGradient(
    colors: [Color(0xFFF8A4BC), Color(0x00F8A4BC)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );
}
