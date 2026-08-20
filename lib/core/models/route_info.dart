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

  const RouteInfo({
    required this.routeId,
    required this.polyline,
    required this.durationSeconds,
    required this.distanceMeters,
    this.bumpsOnRoute = const [],
    this.safetyScore = 100.0,
    this.isSafeRoute = false,
    this.isExpressway = false,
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
    );
  }

  @override
  List<Object?> get props => [routeId, safetyScore, isSafeRoute];
}

enum SafetyGrade { excellent, good, fair, poor }
