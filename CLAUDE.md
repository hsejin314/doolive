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
- `lib/*_page.dart`: 화면. 하단 탭은 홈 / 기록 / 통계입니다. 앱 전체 모양(흰 카드, 연회색 바탕, 초록 강조)은 `lib/main.dart`의 `_theme` 한 곳에서 정하고, 여러 화면이 같이 쓰는 위젯은 `lib/widgets.dart`에 둡니다.
- `lib/editor_page.dart`: **영상 만들기** 화면. 끝난 활동의 상세 화면에서 들어와 사진과 스토리 설정을 정한 뒤 `미리 보기`(스토리 재생)나 `영상으로 저장`(진행 화면 뒤에서 스토리를 처음부터 돌려 MP4로 만듦)을 합니다. 바꾼 것은 바로 활동 JSON에 저장합니다.
  - 사진은 `file_picker`의 파일 탐색기로 고릅니다. Android 사진 선택기는 사진의 GPS 정보를 지우고 넘겨주기 때문입니다. 고른 사진은 `photos/`로 복사합니다.
  - 사진의 위치와 촬영 시각은 `doolive/photos` 채널(`exif`)로 읽고, `models.dart`의 `placePhoto`가 경로 위 자리를 정합니다. 위치가 경로에서 300 m 안이면 위치로(같은 곳을 두 번 지나면 촬영 시각으로 고름), 아니면 촬영 시각으로 놓습니다. 둘 다 안 되면 사용자가 막대로 직접 놓습니다.
  - 스토리 설정은 `StoryOptions`(활동 JSON의 `story`)입니다: 사진 보여 주는 시간, 경로 재생 속도, 카메라 거리, 하이라이트 표시.
- `lib/replay_page.dart`: 3D 스토리(가로 화면). **타임라인은 Dart가 정하고**, 틱마다 "지금 있어야 할 곳"(`setCamera {pos, lat, lng, heading, tilt, range}`)을 지도에 보냅니다. 그 목표를 향해 카메라·"나" 표식·지나온 경로를 매 프레임 부드럽게 옮기는 일은 지도(JS)가 합니다.
  - 흐름: 제목 → 경로 비행(사진 지점에서 멈춤 → 줌인 → 사진 전체 화면 → 줌아웃 → 다시 출발, 최고 지점 배지) → 전체 경로와 통계 → 엔드 카드
  - 스토리가 따라가는 경로는 기록한 점 그대로가 아니라 GPS 떨림을 다듬은 것입니다. 먼저 튄 점을 제자리로 돌립니다(`models.dart`의 `despike`, 앞뒤 5점의 중앙값. 5점보다 오래 벗어나 있으면 돌아간 길과 구별할 수 없어 그대로 둡니다). 그다음 `smoothRoute`를 20 m로 두 번 합니다(직선 거리 20 m 안에 이어져 있는 점들의 평균, 가까울수록 크게 셈. 서 있는 동안 생긴 매듭은 한 곳으로 접힙니다). 기록(`Recorder`)은 다듬지 않습니다. 다듬는 정도를 나중에 바꿀 수 있어야 하기 때문입니다. 다듬은 경로는 기록한 거리보다 짧아서, 화면의 거리는 기록한 거리에 맞춰 보여 줍니다(`_counted`). 마커도 이 경로 위에 놓습니다.
  - 카메라는 "나" 표식을 보지 않습니다. 경로를 카메라 거리의 15%만큼 한 번 더 다듬은 선(`_glide`) 위의 점을 보고(`setCamera`의 `lat`/`lng`), 방향도 그 선에서 정합니다. 경로에 남은 떨림은 표식만 조금 움직이고 화면 전체를 흔들지 않습니다. 사진 지점에서 줌인할 때는 보는 곳이 표식으로 옮겨 갑니다.
  - 가기 전의 경로는 보여 주지 않습니다. 주황 경로는 "나" 표식이 지나간 곳에만 그려집니다.
  - 전체 경로가 보이는 두 장면(제목 아래 첫 장면, 마지막 전체 보기)에서는 사진·하이라이트 라벨을 숨깁니다(`markers` 명령). 경로를 가리기 때문입니다.
  - 사진이 나올 곳은 사진의 시각(`PhotoMoment.t`)으로 정합니다(`RoutePath.distanceAt`). 같은 곳을 두 번 지나는 경로에서도 자리가 헷갈리지 않습니다.
  - 인트로와 마지막 전체 보기처럼 정해진 시간 동안 보여 주는 장면은 지도가 명령을 받은 뒤부터 시간을 셉니다(`_call`을 `await`). 지도가 답하지 않아도 스토리와 영상이 끝나도록 5초만 기다립니다.
- `android/.../StoryRecorder.kt`: 스토리를 `Movies/Doolive`의 MP4로 만듭니다. 채널은 `doolive/recorder`(`start(스토리 길이 ms)`/`go`/`stop {keep}`)입니다.
  - 화면 녹화(MediaProjection)가 아닙니다. 메모리에만 있는 화면(비공개 `VirtualDisplay`, 그림이 곧바로 `MediaRecorder`의 입력 표면으로 감)을 만들고, 그 화면의 창(`Presentation`)에 둔 새 `FlutterView`로 엔진을 옮겨 붙입니다. 지도(WebView)도 따라가므로 스토리가 폰 화면 대신 거기에 그려집니다. 그래서 Android의 "화면 공유" 동의 창이 뜨지 않고, 알림 같은 다른 것이 영상에 들어가지 않습니다.
  - 앱이 화면에 없어도(다른 앱 사용, 화면 끔) 계속 만듭니다. `RenderService`(foreground service와 알림)가 프로세스를 살려 두고 wake lock이 프로세서를 깨워 둡니다. 만드는 동안에는 `MainActivity.shouldDispatchAppLifecycleState`가 "앱이 가려졌다"를 Dart에 알리지 않습니다. 알리면 Dart가 프레임을 만들지 않기 때문입니다. 가려진 채 끝나면 `StoryRecorder`가 그때 알리고 "영상을 저장했어요" 알림을 띄웁니다.
  - `start`는 지도를 만들기 전에(`ReplayPage.initState`) 부릅니다. 이미 돌고 있는 WebView를 옮기면 영상의 첫 1초가 빈 화면으로 찍힙니다. `go`는 스토리가 처음으로 돌아간 뒤에 불러 프레임을 쓰기 시작합니다.
  - 만드는 동안 보이는 진행 화면("지도를 준비하는 중…" → "영상을 만드는 중… N%")은 Activity 창에 얹은 네이티브 뷰입니다. 스토리가 그려지는 화면이 아니라서 영상에는 안 들어갑니다.
  - 스토리를 실제 속도로 재생하며 찍으므로 영상 길이만큼 걸립니다. 뒤로 가기는 취소입니다(`ReplayPage.dispose`가 `stop {keep: false}`).
  - 가려진 채 끝나면 Dart가 프레임을 만들지 않아, 화면을 닫는 애니메이션과 `dispose`가 앱을 다시 열 때까지 미뤄집니다. 그래서 세로 화면으로 되돌리는 일은 `dispose`에 맡기지 않고 `_stopRecording`에서 합니다.
- `lib/story_map.dart` + `assets/story_map.html`: 3D 스토리 지도. **MapLibre GL JS**를 WebView에 띄우고, API 키 없이 OpenFreeMap 지도(OpenStreetMap)와 Terrain Tiles on AWS 지형을 씁니다.
  - Dart는 `cmd(method, args)` 하나로 명령을 보냅니다. 한 번에 하나만 보내고, 밀린 `setCamera`는 최신 것으로 바꿔 느린 기기에서도 지도가 스토리보다 늦어지지 않게 합니다. 명령의 `Future`는 지도가 그 명령을 실행했을 때 끝납니다.
  - 끊김을 막으려고 지키는 것 (지형을 켠 MapLibre는 여기서 벗어나면 프레임이 몇 배 느려집니다):
    - 지형에 입히는(draped) 레이어(`fill`, `line` 등)는 **한 덩어리로 이어져** 있어야 합니다. 사이에 다른 종류 레이어가 끼면 지형 타일을 매 프레임 다시 그리므로, `load`에서 그런 레이어를 위로 올립니다. 레이어를 추가할 때도 이 순서를 지킵니다.
    - 지나온 경로는 자라나는 선이 아니라 **미리 깔아 둔 점(`circle`)을 feature-state로 켜는** 방식입니다. 선의 데이터를 바꾸면 지형 타일을 다시 그립니다.
    - 마커는 `pin()`으로 만듭니다. 그냥 `Marker`는 카메라가 움직일 때마다 지형에 가려졌는지 GPU에서 읽어 와 가장 큰 병목이 됩니다.
    - `jumpTo`에는 `elevation`(그 지점의 지형 높이)을 같이 줍니다. 안 주면 `flyTo` 뒤로 카메라 목표 높이가 고정돼 오르막에서 카메라가 산속으로 들어갑니다.
  - 지도 출처 표기(`#credit`)는 라이선스 조건이라 지우지 않습니다. 영상에도 들어가야 합니다.
- 2D 지도(기록·상세 화면)는 `google_maps_flutter`를 씁니다.
- 앱 아이콘과 시작 화면: `res/drawable/ic_launcher_foreground.xml`(한 바퀴 도는 경로로 그린 D, 그 안의 진행 방향 화살표, 경로 위의 주황 "나" 점)을 적응형 아이콘과 `launch_background.xml`, 영상 만들기 알림이 같이 씁니다. `mipmap-*dpi`의 PNG는 Android 7용 같은 그림입니다.
- "Doolive" 글자(`lib/widgets.dart`의 `Wordmark`)는 글꼴이 아니라 그림입니다. 첫 글자 D가 아이콘의 D와 같은 숫자로 그려지고, 나머지 글자도 같은 굵기의 둥근 선입니다. 아이콘의 모양을 바꾸면 둘을 같이 바꿉니다.

## API 키
- `android/secrets.properties`에 `MAPS_API_KEY=...`를 넣습니다(git 제외). 2D 지도용이며 **Maps SDK for Android**가 사용 설정되어 있어야 합니다.
- 3D 스토리는 키가 필요 없습니다.

## 명령
```bash
flutter analyze
flutter test
flutter build apk --debug
flutter run
```
- 에뮬레이터 AVD 이름은 `doolive`(Pixel 7, API 35, Google APIs)입니다. 실행하려면 BIOS에서 가상화(SVM)가 켜져 있어야 합니다.
- 가짜 GPS 위치: `adb emu geo fix <경도> <위도> <고도>`
- 3D 스토리와 영상 만들기는 에뮬레이터에서도 동작합니다(WebView의 WebGL). 에뮬레이터에서는 지도 렌더링이 느려 영상의 움직임이 실제 폰보다 덜 부드럽습니다.

## 규칙
- 사용자 응답과 문서는 한국어로 씁니다.
- Relive는 기능 참고용으로만 씁니다. 이름, 로고, 아이콘, 음악, 디자인 에셋은 복제하지 않습니다. Doolive 브랜드 색은 초록 `#00A86B`, 경로 색은 주황 `#FF6A13`입니다.
