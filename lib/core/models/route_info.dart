import 'package:equatable/equatable.dart';

import 'speed_bump.dart';

/// 경로 상의 좌표 포인트
class RoutePoint extends Equatable {
  final double latitude;
  final double longitude;

  const RoutePoint({
    required this.latitude,
    required this.longitude,
  });

  @override
  List<Object> get props => [latitude, longitude];
}

/// Kakao SDK에서 반환된 경로 정보
class RouteInfo extends Equatable {
  final String routeId;
  final List<RoutePoint> polyline;   // 경로 좌표 리스트
  final int durationSeconds;          // 예상 소요 시간 (초)
  final int distanceMeters;           // 예상 거리 (m)
  final List<SpeedBump> bumpsOnRoute; // 경로 위 방지턱 목록
  final double safetyScore;           // 안심점수 (0~100)
  final bool isSafeRoute;             // 안심 경로 여부
  final bool isExpressway;            // 자동차전용도로 포함 여부

  /// 안심점수를 화면에 표시해도 되는지.
  ///
  /// 스쿨존 회피 경로는 안심점수와 무관하게 안심경로로 채택하므로 점수를
  /// 표시하지 않는다. 방지턱 데이터 품질이 낮아 안심점수보다 스쿨존 회피
  /// 여부가 더 신뢰할 만하다는 판단이다.
  final bool showSafetyScore;

  /// 스쿨존 회피로 만들어진 안심경로인지 여부
  final bool isSchoolzoneAvoid;

  /// 카드에 덧붙일 안내 문구 (예: "스쿨존이 많아요")
  final String? note;

  const RouteInfo({
    required this.routeId,
    required this.polyline,
    required this.durationSeconds,
    required this.distanceMeters,
    this.bumpsOnRoute = const [],
    this.safetyScore = 100.0,
    this.isSafeRoute = false,
    this.isExpressway = false,
    this.showSafetyScore = true,
    this.isSchoolzoneAvoid = false,
    this.note,
  });

  /// 최단 경로 대비 시간 비율 계산
  double timeRatioTo(RouteInfo shortestRoute) {
    if (shortestRoute.durationSeconds == 0) return 1.0;
    return durationSeconds / shortestRoute.durationSeconds;
  }

  /// 소요 시간 포맷 (예: "23분")
  String get formattedDuration {
    final minutes = durationSeconds ~/ 60;
    if (minutes < 60) return '$minutes분';
    final hours = minutes ~/ 60;
    final mins = minutes % 60;
    return mins > 0 ? '$hours시간 $mins분' : '$hours시간';
  }

  /// 거리 포맷 (예: "5.2km")
  String get formattedDistance {
    if (distanceMeters < 1000) return '${distanceMeters}m';
    return '${(distanceMeters / 1000).toStringAsFixed(1)}km';
  }

  /// 안심점수에 따른 등급
  SafetyGrade get safetyGrade {
    if (safetyScore >= 80) return SafetyGrade.excellent;
    if (safetyScore >= 60) return SafetyGrade.good;
    if (safetyScore >= 40) return SafetyGrade.fair;
    return SafetyGrade.poor;
  }

  RouteInfo copyWith({
    String? routeId,
    List<SpeedBump>? bumpsOnRoute,
    double? safetyScore,
    bool? isSafeRoute,
    bool? isExpressway,
    bool? showSafetyScore,
    bool? isSchoolzoneAvoid,
    String? note,
  }) {
    return RouteInfo(
      routeId: routeId ?? this.routeId,
      polyline: polyline,
      durationSeconds: durationSeconds,
      distanceMeters: distanceMeters,
      bumpsOnRoute: bumpsOnRoute ?? this.bumpsOnRoute,
      safetyScore: safetyScore ?? this.safetyScore,
      isSafeRoute: isSafeRoute ?? this.isSafeRoute,
      isExpressway: isExpressway ?? this.isExpressway,
      showSafetyScore: showSafetyScore ?? this.showSafetyScore,
      isSchoolzoneAvoid: isSchoolzoneAvoid ?? this.isSchoolzoneAvoid,
      note: note ?? this.note,
    );
  }

  @override
  List<Object?> get props => [
        routeId,
        safetyScore,
        isSafeRoute,
        showSafetyScore,
        isSchoolzoneAvoid,
        note,
      ];
}

enum SafetyGrade { excellent, good, fair, poor }
