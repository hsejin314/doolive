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
- 여러 날에 걸친 여행은 그날그날의 활동을 골라 **여행 하나로 합쳐** 영상 한 편으로 만듭니다(홈 화면 오른쪽 위의 합치기 아이콘). 영상에서는 날이 바뀔 때 "2일차" 카드가 나오고 그날의 출발점으로 날아갑니다. 원래 활동은 그대로 남고, 통계는 하루치 활동만 셉니다.
- GPX 파일을 가져올 수 있습니다.
- 서버가 없습니다. 기록과 사진은 폰에만 저장합니다.

## 설치

[Releases](https://github.com/hsejin314/doolive/releases)에서 APK를 받아 폰에서 엽니다. Android 7 이상의 64비트 ARM 폰용입니다.

- Play 스토어 밖의 앱이라 폰이 설치를 한 번 더 묻습니다. "출처를 알 수 없는 앱" 설치를 허용하고, Play 프로텍트 창이 뜨면 **세부정보 더보기 → 무시하고 설치**를 누릅니다.
- APK에는 Google 지도 키가 들어 있지 않습니다. 기록 화면과 활동 상세 화면의 지도를 보려면 아래 [Google 지도 키](#google-지도-키)대로 자기 키를 넣습니다.

## 빌드

Flutter 3.44, JDK 17, Android SDK가 필요합니다.

```bash
flutter pub get
flutter test
flutter build apk --debug
```

## Google 지도 키

기록 화면과 활동 상세 화면의 2D 지도는 Google 지도라서 **각자 받은 API 키**가 필요합니다. 키가 없어도 기록, 통계, 3D 스토리, 영상 만들기는 그대로 됩니다. 2D 지도 자리에만 "키 넣기" 안내가 보입니다.

### 앱에 키 넣기

1. 홈 화면 오른쪽 위의 열쇠 아이콘을 누릅니다. (지도 자리의 **키 넣기** 버튼도 같습니다.)
2. 받은 키(`AIza`로 시작)를 붙여 넣고 **저장**을 누릅니다.

키는 폰 안의 앱 저장소에만 두고 어디로도 보내지 않습니다. 처음 넣으면 지도가 바로 뜹니다. 키를 바꾸거나 지웠을 때는 앱을 완전히 껐다 켜야 적용됩니다.

### 키 받는 방법

Google 계정이 있으면 됩니다. Google의 공식 안내는 [Maps SDK for Android: API 키 사용](https://developers.google.com/maps/documentation/android-sdk/get-api-key)입니다.

1. [Google Cloud 콘솔](https://console.cloud.google.com/)에서 프로젝트를 만듭니다.
2. 프로젝트에 결제 계정을 연결합니다. Google이 요구하는 조건이라 카드 등록이 필요합니다.
3. API 라이브러리에서 **Maps SDK for Android**를 찾아 **사용 설정**을 누릅니다.
4. **Google Maps Platform > 키 및 사용자 인증 정보**에서 **사용자 인증 정보 만들기 > API 키**를 누릅니다.
5. **API 제한사항**에서 **Maps SDK for Android**만 남기고 만듭니다. 화면에 나온 키를 복사해 앱에 넣습니다.

알아 둘 것:

- **요금**: Doolive는 지도 ID를 쓰지 않는 기본 지도만 띄웁니다. [Google Maps Platform 요금표](https://developers.google.com/maps/billing-and-pricing/pricing)에서 이 방식(Maps SDK)은 무제한 무료입니다(2026년 12월에 확인). 요금 정책은 바뀔 수 있으니 직접 확인하세요.
- **키 관리**: 키는 비밀번호처럼 다룹니다. 남에게 주거나 공개된 곳에 올리지 않습니다. 5번의 API 제한을 걸어 두면 키가 새어도 Maps SDK for Android에만 쓸 수 있습니다.
- **더 조이려면**: 키의 **애플리케이션 제한사항**을 **Android 앱**으로 하고 패키지 이름 `com.doolive.doolive`와 설치한 APK의 서명 인증서 SHA-1 지문을 넣습니다. Releases의 APK는 `2D:67:54:85:9C:B6:85:49:18:98:66:B2:61:0E:C9:03:69:B5:F3:9B`입니다. 직접 빌드한 APK의 지문은 `keytool -list -v -keystore ~/.android/debug.keystore -storepass android`로 봅니다.

### 빌드할 때 넣기

직접 빌드해서 혼자 쓴다면 `android/secrets.properties`에 키를 넣어도 됩니다. 이 파일은 git에 올리지 않습니다. 앱에서 넣은 키가 있으면 그 키가 먼저입니다.

```properties
MAPS_API_KEY=여기에_키
```

이렇게 빌드한 APK에는 키가 들어 있으니 남에게 주지 않습니다. 남에게 줄 APK는 키를 빼고 빌드합니다.

```bash
flutter build apk --release --split-per-abi --target-platform android-arm64 --android-project-arg=noMapsKey=1
```

## 지도

- 3D 스토리: [MapLibre GL JS](https://maplibre.org/), [OpenFreeMap](https://openfreemap.org/)의 지도(© OpenStreetMap contributors), Terrain Tiles on AWS의 지형(© Mapzen). API 키가 필요 없습니다.
- 2D 지도: Google Maps SDK for Android. 위의 [Google 지도 키](#google-지도-키)가 필요합니다.

## 상태

Android 전용입니다. 개발하면서 한 시험은 에뮬레이터(Android 15)에서 했습니다. 코드 구조와 설계에서 지켜야 할 것은 [CLAUDE.md](CLAUDE.md)에 적어 두었습니다.
