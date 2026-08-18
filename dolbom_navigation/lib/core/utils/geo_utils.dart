import 'dart:math';

/// 지리 좌표 유틸리티
class GeoUtils {
  GeoUtils._();

  /// 두 좌표 간 Haversine 거리 (미터)
  static double haversineDistance(
    double lat1, double lng1,
    double lat2, double lng2,
  ) {
    const R = 6371000.0;
    final dLat = _toRad(lat2 - lat1);
    final dLng = _toRad(lng2 - lng1);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_toRad(lat1)) * cos(_toRad(lat2)) *
        sin(dLng / 2) * sin(dLng / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return R * c;
  }

  /// 미터 → 위도 변환
  static double metersToLatDeg(double meters) => meters / 111000.0;

  /// 미터 → 경도 변환 (위도 보정)
  static double metersToLngDeg(double meters, double atLatitude) {
    return meters / (111000.0 * cos(_toRad(atLatitude)));
  }

  static double _toRad(double deg) => deg * pi / 180.0;
}
