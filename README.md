# Doolive

달리기·하이킹·자전거를 GPS로 기록하고, 지나온 길을 **3D 플라이오버 영상**으로 다시 보여 주는 Android 앱입니다 (Flutter).

![경로를 따라 날아가는 3D 스토리](docs/screenshots/story-flight.jpg)

## 화면

| 홈 | 기록 | 활동 상세 | 영상 만들기 |
|---|---|---|---|
| <img src="docs/screenshots/home.png" width="190" alt="홈"> | <img src="docs/screenshots/record.png" width="190" alt="기록"> | <img src="docs/screenshots/detail.png" width="190" alt="활동 상세"> | <img src="docs/screenshots/editor.png" width="190" alt="영상 만들기"> |

스크린샷의 활동과 사진은 시험하려고 만든 데이터입니다.

## 3D 스토리

끝난 활동을 한 편의 영상처럼 다시 보여 줍니다. 제목으로 시작해 경로를 따라 날아가고, 사진을 찍은 곳에서는 멈춰서 사진을 화면 가득 보여 준 뒤, 전체 경로와 통계로 끝납니다.

| 제목 | 전체 경로와 통계 |
|---|---|
| <img src="docs/screenshots/story-title.jpg" width="400" alt="제목 장면"> | <img src="docs/screenshots/story-overview.jpg" width="400" alt="전체 경로와 통계"> |

- **영상으로 저장**하면 스토리를 처음부터 다시 그려 MP4로 만들어 `Movies/Doolive`에 넣습니다. 화면을 녹화하는 방식이 아니라서 알림 같은 것이 영상에 섞이지 않고, 만드는 동안 다른 앱을 쓰거나 화면을 꺼도 됩니다.
- 사진을 보여 주는 시간, 경로 재생 속도, 카메라 거리, 하이라이트 표시를 **영상 만들기** 화면에서 정합니다.
- GPS가 튄 점은 빼고 경로를 다듬어서 화면이 흔들리지 않게 합니다. 기록 자체는 다듬지 않고 그대로 둡니다.

## 기능

- 달리기, 자전거, 하이킹, 걷기를 GPS로 기록합니다. 앱을 내려놓아도 계속 기록합니다.
- 거리, 시간, 속도, 상승 고도와 고도 그래프를 보여 줍니다. 통계는 이번 주, 이번 달, 올해, 전체로 봅니다.
- 사진을 넣으면 사진에 담긴 위치와 촬영 시각으로 경로 위 자리를 스스로 찾습니다. 정보가 없는 사진은 직접 놓습니다.
- GPX 파일을 가져올 수 있습니다.
- 서버가 없습니다. 기록과 사진은 폰에만 저장합니다.

## 빌드

Flutter 3.44, JDK 17, Android SDK가 필요합니다.

```bash
flutter pub get
flutter test
flutter build apk --debug
```

기록 화면과 활동 상세 화면의 2D 지도는 Google 지도를 씁니다. Google Cloud에서 **Maps SDK for Android**를 켠 API 키를 받아 `android/secrets.properties`에 넣습니다. 이 파일은 git에 올리지 않습니다.

```properties
MAPS_API_KEY=여기에_키
```

키가 없어도 빌드는 되고 3D 스토리도 동작합니다. 2D 지도만 비어 보입니다.

## 지도

- 3D 스토리: [MapLibre GL JS](https://maplibre.org/), [OpenFreeMap](https://openfreemap.org/)의 지도(© OpenStreetMap contributors), Terrain Tiles on AWS의 지형(© Mapzen). API 키가 필요 없습니다.
- 2D 지도: Google Maps SDK for Android.

## 상태

Android 전용입니다. 개발하면서 한 시험은 에뮬레이터(Android 15)에서 했습니다. 코드 구조와 설계에서 지켜야 할 것은 [CLAUDE.md](CLAUDE.md)에 적어 두었습니다.
