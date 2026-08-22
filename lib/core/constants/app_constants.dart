/// 앱 전역 상수
class AppConstants {
  AppConstants._();

  // 안심 경로 알고리즘
  static const double defaultTimeFilterRatio = 1.15; // 15% 시간 필터
  static const double maxSafetyScore = 100.0;

  // 충격점수 임계값
  static const double impactSafeThreshold = 0.5;
  static const double impactDangerThreshold = 1.0;

  // 방지턱 매칭
  static const double bumpMatchRadiusMeters = 3.0; // 경로-방지턱 좌표 매칭 반경
  static const double bumpDeduplicateRadiusMeters = 5.0; // 중복 제거 반경

  // 크라우드소싱
  static const int crowdsourceMinReports = 3; // 정식 등록 최소 감지 수
  static const double crowdsourceBufferMeters = 30.0;

  // 지도
  static const double defaultZoomLevel = 15.0;
  static const double navigationZoomLevel = 17.0;
  static const double routeStrokeWidth = 8.0;

  // 바텀시트 (와이어프레임 기준)
  static const double bottomSheetMinFraction = 0.35; // 최소 높이 비율
  static const double bottomSheetMaxFraction = 0.75; // 최대 높이 비율

  // API
  static const int kakaoFreeDailyQuota = 100000;
  static const int kakaoTpsLimit = 50;

  // 센서
  static const int sensorSamplingRateHz = 100;
  static const double zAxisPeakThreshold = 3.0; // m/s² — 방지턱 감지 임계값
}
