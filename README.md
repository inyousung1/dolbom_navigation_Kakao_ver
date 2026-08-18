# 돌봄 내비게이션 (Kakao API 버전)

임산부를 위한 방지턱 회피 내비게이션 앱입니다. 행안부 방지턱 데이터(94,046건)를 기반으로 경로별 안심점수를 산출하고, 방지턱이 적은 안전한 경로를 추천합니다.

## 핵심 기능

- **안심 경로 추천**: Kakao Directions API로 다중 경로를 탐색하고, 각 경로의 방지턱을 매칭하여 안심점수(100점 만점)를 산출합니다.
- **실시간 방지턱 경고**: 내비게이션 중 전방 200m 이내 방지턱을 감지하면 시각적 경고를 표시합니다.
- **방지턱 자동 감지**: 가속도계 센서로 주행 중 방지턱을 자동 감지하여 크라우드소싱 DB를 구축합니다.

## 기술 스택

- **프레임워크**: Flutter (Dart)
- **지도**: kakao_map_sdk v1.2.6 (네이티브 PlatformView)
- **경로 탐색**: Kakao Directions REST API
- **위치 추적**: Geolocator
- **로컬 DB**: sqflite (SQLite)
- **상태 관리**: Riverpod
- **라우팅**: GoRouter

## 프로젝트 구조

```
lib/
├── main.dart                          # 앱 진입점
├── app.dart                           # MaterialApp 설정
├── core/
│   ├── constants/                     # 색상, 테마, 상수값
│   ├── models/
│   │   ├── route_info.dart            # 경로 데이터 모델
│   │   ├── speed_bump.dart            # 방지턱 데이터 모델
│   │   └── place.dart                 # 장소 모델
│   ├── services/
│   │   ├── safety_score_service.dart   # ★ 안심점수 산출 엔진
│   │   ├── speed_bump_database.dart    # ★ 방지턱 SQLite DB
│   │   ├── kakao_bridge_service.dart   # Kakao SDK 네이티브 브릿지
│   │   └── sensor_service.dart        # 가속도계 방지턱 감지
│   └── utils/
│       └── geo_utils.dart             # 좌표 계산 유틸
├── features/
│   ├── splash/                        # DB 로딩 화면
│   ├── auth/                          # 로그인
│   ├── home/                          # 홈 (지도 + 검색바)
│   ├── search/                        # 목적지 검색
│   ├── route/                         # ★ 경로 선택 (안심 vs 최단)
│   └── navigation/                    # ★ 실시간 내비게이션
└── shared/
    ├── providers/                     # Riverpod 프로바이더
    └── widgets/
        └── bump_warning_overlay.dart  # 방지턱 접근 경고 UI
```

## 안심점수 알고리즘

안심점수 = 100 - Σ(경로 위 방지턱의 충격점수)

1. Kakao Directions API로 다중 경로 탐색 (RECOMMEND + DISTANCE/avoid=schoolzone)
2. 각 경로의 폴리라인에서 반경 내 방지턱 매칭 (바운딩 박스 → 세그먼트 거리 2단계 필터)
3. 최단 경로 대비 15% 이상 소요 경로 제외
4. 안심점수 내림차순 정렬 → 1위 = 안심 경로

## 화면 흐름

스플래시 (DB 로딩) → 홈 (지도 + 검색) → 검색 (목적지) → 경로 선택 (안심/최단 비교) → 내비게이션 (실시간 안내)

## 빌드 및 실행

```
flutter pub get
flutter run
```

### 참고사항

- **에뮬레이터**: kakao_map_sdk는 ARM 전용이므로 x86_64 에뮬레이터에서는 MapPlaceholder로 자동 전환됩니다. 지도 외 기능은 정상 동작합니다.
- **실기기 테스트**: ARM 기반 Android 폰에서 전체 기능을 확인할 수 있습니다.

## 데이터

- assets/data/speed_bumps.csv: 행안부 방지턱 원본 데이터 94,046건
- 앱 최초 실행 시 SQLite로 자동 임포트

## 팀

- **인유성** — Kakao API 버전 (Flutter 단일 앱)
- **minseong0213** — T-map API 버전 (Python 백엔드 + 모바일)
