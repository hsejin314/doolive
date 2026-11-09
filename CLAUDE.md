# Doolive

달리기·하이킹·자전거를 GPS로 기록하고, 경로를 **3D 플라이오버 스토리**로 다시 보여 주는 Android 앱 (Flutter).
참고 앱은 Relive(`cc.relive.reliveapp`)이고, 분석 문서는 [relive-feature-ui-analysis.md](relive-feature-ui-analysis.md)입니다.

## 프로젝트 범위
- **독립 프로젝트**입니다. 이 폴더(`H:\Claude\App\Relive`)가 루트입니다.
- 상위 폴더나 다른 프로젝트의 파일을 참조·수정하지 않습니다.
- 개발 환경: Windows 11, PowerShell. Flutter 3.44, JDK 17, Android SDK는 `C:\src\android-sdk`에 있습니다.

## 구조
- 서버 없이 폰에만 저장합니다. 활동마다 `<앱 문서 폴더>/activities/<id>.json` 파일 하나, 사진은 `photos/`에 둡니다.
- `lib/models.dart`: 데이터 모델, 통계, 지리 계산, GPX 파싱, 경로 보간(`RoutePath`). Flutter에 의존하지 않고 테스트 대상입니다.
- `lib/store.dart`: `ActivityStore`(저장), `Recorder`(GPS 기록, foreground service)
- `lib/*_page.dart`: 화면. 하단 탭은 홈 / 기록 / 통계입니다.
- `lib/replay_page.dart`: 3D 스토리(가로 화면). **타임라인과 카메라 계산은 Dart가 하고**, 프레임마다 `setCamera`를 보냅니다.
  - 흐름: 제목 → 경로 비행(사진 지점에서 멈추고 사진을 전체 화면으로 보여 줌, 최고 지점 배지) → 전체 경로와 통계 → 엔드 카드
- `android/.../RecordService.kt`: 스토리를 화면 녹화(MediaProjection → MediaRecorder)해 `Movies/Doolive`에 MP4로 저장합니다. 채널은 `doolive/recorder`(`start`/`go`/`stop`)입니다.
  - Map3DView는 Flutter가 캡처할 수 없는 GL 화면이라 화면 녹화를 씁니다. Android 14 이상의 "앱 하나만" 녹화는 Doolive 자신을 고를 수 없어서 전체 화면만 요청합니다.
- `android/.../Map3DPlatformView.kt`: Google **Maps 3D SDK**(`play-services-maps3d`)의 `Map3DView`를 감싼 얇은 platform view. 채널 이름은 `doolive/map3d_<id>`입니다.
  - Map3DView는 한 번에 하나만 활성화할 수 있고, 지도 상태가 뷰끼리 공유됩니다. 그래서 dispose할 때 추가한 선과 마커를 직접 제거합니다.
- 2D 지도는 `google_maps_flutter`를 씁니다.

## API 키
- `android/secrets.properties`에 `MAPS_API_KEY=...`를 넣습니다(git 제외). 2D와 3D 지도가 같은 키를 씁니다.
- 키에는 **Maps SDK for Android**와 **Maps 3D SDK for Android**가 사용 설정되어 있어야 합니다.

## 명령
```bash
flutter analyze
flutter test
flutter build apk --debug
flutter run
```
- 에뮬레이터 AVD 이름은 `doolive`(Pixel 7, API 35, Google APIs)입니다. 실행하려면 BIOS에서 가상화(SVM)가 켜져 있어야 합니다.
- 가짜 GPS 위치: `adb emu geo fix <경도> <위도> <고도>`
- 에뮬레이터의 Play 서비스는 3D 지도 모듈을 받지 못합니다. 3D 지도 없이 스토리 화면 구성과 녹화를 확인하려면 `--dart-define=FAKE_3D=true`를 붙여 실행합니다. 3D 지도 자체는 실제 폰에서 확인합니다.

## 규칙
- 사용자 응답과 문서는 한국어로 씁니다.
- Relive는 기능 참고용으로만 씁니다. 이름, 로고, 아이콘, 음악, 디자인 에셋은 복제하지 않습니다. Doolive 브랜드 색은 초록 `#00A86B`, 경로 색은 주황 `#FF6A13`입니다.
