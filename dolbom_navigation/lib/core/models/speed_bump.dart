import 'package:equatable/equatable.dart';

/// 방지턱 유형
enum BumpType {
  arc,       // 원호형
  trapezoid, // 사다리꼴형
  convex,    // 볼록형
  virtual_,  // 가상형 (높이 0)
  other,     // 기타
}

/// 방지턱 데이터 모델
class SpeedBump extends Equatable {
  final int? id;
  final String sido;           // 시도
  final String sigungu;        // 시군구
  final String roadName;       // 도로명
  final String address;        // 주소
  final BumpType type;         // 유형
  final double heightCm;       // 높이 (cm)
  final double widthCm;        // 폭 (cm)
  final double latitude;       // 위도
  final double longitude;      // 경도
  final bool isContinuous;     // 연속형 여부
  final bool hasSidewalkSep;   // 보차분리 여부
  final int clusterCount;      // 밀집개수
  final double slopeDegree;    // 경사도 (도)
  final double impactScore;    // 충격점수
  final double penaltyPerMeter; // 미터당감점
  final bool isCrowdsourced;   // 크라우드소싱 데이터 여부
  final int reportCount;       // 크라우드소싱 감지 횟수

  const SpeedBump({
    this.id,
    required this.sido,
    required this.sigungu,
    required this.roadName,
    required this.address,
    required this.type,
    required this.heightCm,
    required this.widthCm,
    required this.latitude,
    required this.longitude,
    required this.isContinuous,
    required this.hasSidewalkSep,
    required this.clusterCount,
    required this.slopeDegree,
    required this.impactScore,
    required this.penaltyPerMeter,
    this.isCrowdsourced = false,
    this.reportCount = 0,
  });

  /// CSV 행에서 SpeedBump 생성
  factory SpeedBump.fromCsvRow(List<String> fields) {
    return SpeedBump(
      sido: fields[0],
      sigungu: fields[1],
      roadName: fields[2],
      address: fields[3],
      type: _parseType(fields[4]),
      heightCm: double.tryParse(fields[5]) ?? 0.0,
      widthCm: double.tryParse(fields[6]) ?? 0.0,
      latitude: double.tryParse(fields[7]) ?? 0.0,
      longitude: double.tryParse(fields[8]) ?? 0.0,
      isContinuous: fields[9] == 'Y',
      hasSidewalkSep: fields[10] == 'Y',
      clusterCount: int.tryParse(fields[11]) ?? 1,
      slopeDegree: double.tryParse(fields[12]) ?? 0.0,
      impactScore: double.tryParse(fields[13]) ?? 0.0,
      penaltyPerMeter: double.tryParse(fields[14]) ?? 0.0,
    );
  }

  /// SQLite Map에서 SpeedBump 생성
  factory SpeedBump.fromMap(Map<String, dynamic> map) {
    return SpeedBump(
      id: map['id'] as int?,
      sido: map['sido'] as String,
      sigungu: map['sigungu'] as String,
      roadName: map['road_name'] as String,
      address: map['address'] as String,
      type: BumpType.values[map['type'] as int],
      heightCm: (map['height_cm'] as num).toDouble(),
      widthCm: (map['width_cm'] as num).toDouble(),
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      isContinuous: map['is_continuous'] == 1,
      hasSidewalkSep: map['has_sidewalk_sep'] == 1,
      clusterCount: map['cluster_count'] as int,
      slopeDegree: (map['slope_degree'] as num).toDouble(),
      impactScore: (map['impact_score'] as num).toDouble(),
      penaltyPerMeter: (map['penalty_per_meter'] as num).toDouble(),
      isCrowdsourced: map['is_crowdsourced'] == 1,
      reportCount: map['report_count'] as int? ?? 0,
    );
  }

  /// SQLite 저장용 Map 변환
  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'sido': sido,
      'sigungu': sigungu,
      'road_name': roadName,
      'address': address,
      'type': type.index,
      'height_cm': heightCm,
      'width_cm': widthCm,
      'latitude': latitude,
      'longitude': longitude,
      'is_continuous': isContinuous ? 1 : 0,
      'has_sidewalk_sep': hasSidewalkSep ? 1 : 0,
      'cluster_count': clusterCount,
      'slope_degree': slopeDegree,
      'impact_score': impactScore,
      'penalty_per_meter': penaltyPerMeter,
      'is_crowdsourced': isCrowdsourced ? 1 : 0,
      'report_count': reportCount,
    };
  }

  /// QCM 충격점수 계산
  /// 충격점수 = (h/10) × shape_multiplier × WTR × gravity_ratio
  double calculateImpactScore({double gravityRatio = 1.0}) {
    if (heightCm <= 0) return 0.0;

    final hNorm = heightCm / 10.0;
    final shapeMult = _shapeMultiplier;
    final wtr = _widthToHeightRatio;

    return hNorm * shapeMult * wtr * gravityRatio;
  }

  /// 형상 계수
  double get _shapeMultiplier {
    switch (type) {
      case BumpType.arc:
        return 1.0;
      case BumpType.trapezoid:
        return 1.3;
      case BumpType.convex:
        return 1.5;
      case BumpType.virtual_:
        return 0.0;
      case BumpType.other:
        return 1.2; // 기타 유형은 사다리꼴에 가깝게
    }
  }

  /// 폭/높이 비율 보정 (WTR)
  double get _widthToHeightRatio {
    if (heightCm <= 0 || widthCm <= 0) return 1.0;
    final ratio = widthCm / heightCm;
    // WTR: 비율이 높을수록(넓을수록) 충격 감소 → 0.7~1.0
    if (ratio >= 50) return 0.7;
    if (ratio >= 40) return 0.8;
    if (ratio >= 30) return 0.9;
    return 1.0;
  }

  /// 충격 위험 등급
  ImpactLevel get impactLevel {
    if (impactScore >= 1.0) return ImpactLevel.danger;
    if (impactScore >= 0.5) return ImpactLevel.caution;
    return ImpactLevel.safe;
  }

  static BumpType _parseType(String value) {
    switch (value) {
      case '원호형':
        return BumpType.arc;
      case '사다리꼴':
      case '사다리꼴형':
        return BumpType.trapezoid;
      case '볼록형':
        return BumpType.convex;
      case '가상형':
        return BumpType.virtual_;
      case '기타':
        return BumpType.other;
      default:
        return BumpType.other;
    }
  }

  @override
  List<Object?> get props => [id, latitude, longitude, type, heightCm];
}

enum ImpactLevel { safe, caution, danger }
