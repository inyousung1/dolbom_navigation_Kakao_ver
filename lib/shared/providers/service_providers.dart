import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/backend_route_service.dart';
import '../../core/services/kakao_bridge_service.dart';
import '../../core/services/kakao_directions_service.dart';
import '../../core/services/speed_bump_database.dart';
import '../../core/services/safety_score_service.dart';
import '../../core/services/sensor_service.dart';

/// Kakao Bridge 서비스 Provider
final kakaoBridgeProvider = Provider<KakaoBridgeService>((ref) {
  return KakaoBridgeService();
});

/// [레거시] 카카오 Directions REST API Provider (경로 탐색 + polyline)
/// 경로 탐색은 backendRouteProvider(T-map 백엔드)로 이관됐다. 참조용으로 보존.
final kakaoDirectionsProvider = Provider<KakaoDirectionsService>((ref) {
  return KakaoDirectionsService();
});

/// T-map 백엔드 경로 서비스 Provider
/// 백엔드가 T-map 다중 경로 + 방지턱 매칭 + 점수 산출을 일괄 처리한다.
final backendRouteProvider = Provider<BackendRouteService>((ref) {
  return BackendRouteService();
});

/// 방지턱 DB Provider
final speedBumpDatabaseProvider = Provider<SpeedBumpDatabase>((ref) {
  return SpeedBumpDatabase();
});

/// [레거시] 안심점수 서비스 Provider
/// 점수 산출은 백엔드가 담당한다. 로컬 방지턱 매칭이 필요할 때만 사용.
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
