# fix/navigation-ux 브랜치 수정사항 및 주의사항

## 브랜치 정보

- 브랜치: `fix/navigation-ux`
- 목적: 실기기 테스트 피드백 반영 — 내비게이션 UX 핵심 수정
- main 브랜치에 머지 전 검증 필요

---

## 수정사항 요약

### 1. 홈 화면 — 실기기 지도 표시 수정

**문제**: 실기기(ARM)에서도 KakaoMap이 아닌 초록색 배경(MapPlaceholder)이 표시됨

**원인**: `home_page.dart`에서 `const MapPlaceholder()`가 하드코딩되어 PlatformUtils 분기가 적용되지 않았음

**수정 내용**:
- `home_page.dart`를 `ConsumerStatefulWidget`으로 변경
- PlatformUtils.supportsKakaoMap 분기 적용 (ARM → KakaoMap, x86_64 → MapPlaceholder)
- 분홍 원형 마커(Positioned 위젯) 제거 → KakaoMap 네이티브 POI로 현재 위치 표시
- Geolocator로 현재 위치 획득 후 카메라 이동

### 2. 내비게이션 — GPS 마커 추적

**문제**: 마커가 화면 고정 위치에 있어서 GPS 위치 변경과 무관하게 화면 중앙에 고정됨

**원인**: 마커가 Flutter `Positioned` 위젯(`top: height * 0.35`)으로 구현되어 있었음. 지도 좌표계와 무관한 화면 오버레이라서 지도를 움직여도 마커가 화면 위치를 따라감

**수정 내용**:
- Positioned 위젯 마커 완전 제거
- KakaoMap 네이티브 POI로 전환 (`Poi.move(latLng, 300)`)
- Geolocator GPS 스트림으로 실시간 위치 추적 (3m 간격)
- 마커가 실제 GPS 좌표를 따라 지도 위에서 이동

### 3. Heading-Up 모드 (지도 회전)

**수정 내용**:
- GPS heading(방위각)에 따라 지도 전체 회전 (`CameraPosition.rotationAngle`)
- 마커는 항상 화면 위쪽(직진 방향)을 가리킴
- 도로가 마커를 기준으로 회전하는 네비게이션 UX 구현
- `TransformMethod.absoluteRotationKeepUpright`로 마커 아이콘이 지도 회전과 무관하게 항상 정방향 유지

### 4. 사용자 지도 터치 핸들링

**수정 내용**:
- 사용자가 지도를 터치해서 움직이면 GPS 추적 일시 중단 (`_isUserInteracting` 플래그)
- GPS 스트림은 계속 동작하되, 카메라 이동/회전만 중단
- "현재 위치로" 플로팅 버튼 표시 → 누르면 GPS 추적 재개

### 5. kakaoBridge 스텁 제거

**수정 내용**:
- 구현되지 않은 네이티브 브릿지 호출 제거: `kakaoBridge.startNavigation()`, `kakaoBridge.navigationEvents` 등
- GPS 기반 자체 구현으로 완전 전환 (Geolocator)

### 6. NavigationPage 파라미터 변경

**수정 내용**:
- `NavigationPage`가 `String routeId` 대신 `RouteInfo` 객체를 받도록 변경
- `router_provider.dart`의 `/navigation` 라우트도 `RouteInfo`를 extra로 전달하도록 수정

---

## SDK API 보정사항

프롬프트에서 제시한 API 이름과 kakao_map_sdk v1.2.6의 실제 API가 달랐던 항목:

| 프롬프트 API | 실제 API (v1.2.6) |
|-------------|-------------------|
| `controller.setCenter(LatLng)` | `moveCamera(CameraUpdate.newCenterPosition(...))` |
| `controller.animateCamera(...)` | `moveCamera(..., animation: CameraAnimation(300))` |
| `controller.setBearing(angle)` | `CameraPosition.rotationAngle` |
| `labelLayer.movePoi(id, pos)` | `Poi.move(latLng, millis)` |
| `onCameraMoveStarted` 콜백 | `onCameraMoveStart(GestureType)` |
| Transform.rotate 마커 회전 | `TransformMethod.absoluteRotationKeepUpright` |

로컬 Claude Code가 실제 SDK 소스를 확인하여 자동 보정했음.

---

## 알려진 제한사항

### 지도 텍스트 라벨 회전

지도를 heading-up 모드로 회전하면 건물명/도로명 텍스트도 함께 회전됨. kakao_map_sdk v1.2.6에는 라벨을 가로로 고정하는 API가 없어서 현재 SDK 버전에서는 해결 불가.

```
// TODO: SDK 업데이트 시 라벨 가로 고정 적용
```

### 에뮬레이터 제한

kakao_map_sdk는 ARM 전용 .so 라이브러리를 사용하므로 x86_64 에뮬레이터에서는 KakaoMap이 동작하지 않음. PlatformUtils로 자동 분기되어 MapPlaceholder가 표시됨. 지도 외 기능(경로 탐색, 안심점수, UI)은 에뮬레이터에서도 정상 동작.

---

## 설정 주의사항

### 1. .env 파일 필수

앱 실행 시 `.env` 파일이 없으면 크래시 발생 (`dotenv.load(fileName: '.env')`).

프로젝트 루트에 `.env` 파일 생성:
```
KAKAO_APP_KEY=d4eef9071273b2532ff733ac0f639aae
KAKAO_USER_KEY=사용자키
```

> `.env`는 `.gitignore`에 포함되어 있으므로 GitHub에 올라가지 않음. 클론 후 반드시 수동 생성 필요.

### 2. pubspec.lock 미포함

`pubspec.lock`은 `.gitignore`에 포함됨. 클론 후 반드시 `flutter pub get` 실행하여 의존성 설치 필요.

### 3. gradlew 실행 권한

클론 후 `android/gradlew`에 실행 권한이 없을 수 있음:
```bash
chmod +x android/gradlew
```

### 4. API 키

Kakao API 키가 코드에 직접 포함되어 있음 (추후 .env로 완전 분리 필요):
- REST API Key: `fb480325694aa03cac03822d46eefacd` — Kakao Directions REST API 호출용
- Native App Key: `d4eef9071273b2532ff733ac0f639aae` — kakao_map_sdk 초기화용
- Android 설정: `android/app/src/main/AndroidManifest.xml`에 meta-data로 등록

---

## 변경 파일 목록

| 파일 | 변경 내용 |
|------|----------|
| `lib/features/home/presentation/pages/home_page.dart` | ConsumerStatefulWidget 전환, PlatformUtils 분기, 네이티브 POI 현재 위치 표시 |
| `lib/features/navigation/presentation/pages/navigation_page.dart` | 전면 재작성: Positioned 마커 제거, KakaoMap 네이티브 POI, GPS 추적, heading-up 회전, kakaoBridge 스텁 제거 |
| `lib/shared/providers/router_provider.dart` | /navigation 라우트가 RouteInfo 객체를 받도록 변경 |

---

## 빌드 및 실행

```bash
# 의존성 설치
flutter pub get

# .env 파일 생성 (위 설정 주의사항 참고)

# 실기기 연결 후 실행
flutter run

# APK 빌드
flutter build apk --release
```
