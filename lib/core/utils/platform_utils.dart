import 'dart:ffi' show Abi;
import 'dart:io' show Platform;

/// 플랫폼별 기능 지원 여부 판별
class PlatformUtils {
  PlatformUtils._();

  /// 카카오맵 SDK 사용 가능 여부.
  ///
  /// 카카오맵 네이티브 라이브러리(libK3fAndroid.so)는 arm 계열만 배포된다.
  /// x86_64 에뮬레이터에서 초기화하면 다음과 같이 **프로세스가 죽는다**:
  ///   UnsatisfiedLinkError: dlopen failed: ".../libK3fAndroid.so"
  ///   is for EM_AARCH64 (183) instead of EM_X86_64 (62)
  ///
  /// Dart try/catch로는 막을 수 없는 네이티브 크래시라, 호출 자체를 피해야 한다.
  static final bool supportsKakaoMap = _computeSupportsKakaoMap();

  static bool _computeSupportsKakaoMap() {
    if (!Platform.isAndroid) return false;
    final abi = Abi.current();
    return abi == Abi.androidArm64 || abi == Abi.androidArm;
  }

  /// 현재 ABI 이름 (디버그 로그용)
  static String get abiName => Abi.current().toString();
}
