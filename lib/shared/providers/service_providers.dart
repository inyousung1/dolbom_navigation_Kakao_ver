import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/kakao_bridge_service.dart';
import '../../core/services/kakao_directions_service.dart';
import '../../core/services/speed_bump_database.dart';
import '../../core/services/safety_score_service.dart';
import '../../core/services/sensor_service.dart';

/// Kakao Bridge 서비스 Provider
final kakaoBridgeProvider = Provider<KakaoBridgeService>((ref) {
  return KakaoBridgeService();
});

/// 카카오 Directions REST API Provider (경로 탐색 + polyline)
final kakaoDirectionsProvider = Provider<KakaoDirectionsService>((ref) {
  return KakaoDirectionsService();
});

/// 방지턱 DB Provider
final speedBumpDatabaseProvider = Provider<SpeedBumpDatabase>((ref) {
  return SpeedBumpDatabase();
});

/// 안심점수 서비스 Provider
final safetyScoreServiceProvider = Provider<SafetyScoreService>((ref) {
  final bumpDb = ref.watch(speedBumpDatabaseProvider);
  return SafetyScoreService(bumpDb);
});

/// 센서 서비스 Provider
final sensorServiceProvider = Provider<SensorService>((ref) {
  final service = SensorService();
  ref.onDispose(() => service.dispose());
  return service;
});

/// DB 초기화 상태 Provider
final dbInitializedProvider = FutureProvider<int>((ref) async {
  final db = ref.watch(speedBumpDatabaseProvider);
  return db.importFromCsv();
});
