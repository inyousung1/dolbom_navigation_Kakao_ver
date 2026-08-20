import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:kakao_map_sdk/kakao_map_sdk.dart';

import 'app.dart';
import 'core/services/kakao_bridge_service.dart';
import 'core/utils/platform_utils.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 환경변수 로드
  await dotenv.load(fileName: '.env');

  // Kakao Map SDK 초기화 — 네이티브 앱 키를 쓴다 (REST API 키가 아님).
  // x86_64 에뮬레이터에서는 네이티브 라이브러리가 없어 초기화 시 프로세스가 죽으므로
  // 지원 ABI에서만 호출한다.
  if (PlatformUtils.supportsKakaoMap) {
    await KakaoMapSdk.instance.initialize(dotenv.env['KAKAO_APP_KEY'] ?? '');
    if (kDebugMode) {
      // 콘솔의 [플랫폼 ▸ Android ▸ 키 해시]에 등록해야 하는 값
      debugPrint('Kakao Hash Key: ${await KakaoMapSdk.instance.hashKey()}');
    }
  } else if (kDebugMode) {
    debugPrint(
        '[Map] ${PlatformUtils.abiName} — 카카오맵 미지원 ABI. 지도를 자리표시자로 대체합니다.');
  }

  // 상태바 스타일
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );

  // 세로 모드 고정
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Kakao SDK 초기화
  final kakaoBridge = KakaoBridgeService();
  await kakaoBridge.initialize();

  runApp(
    const ProviderScope(
      child: DolbomApp(),
    ),
  );
}
