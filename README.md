# KakaoMap Tweaks

카카오맵 iOS 앱(`net.daum.maps`, 테스트 버전 `6.34.2`)용 통합 트윅입니다.
기존 `KakaoMap_Dark_V19.deb`의 다크모드(`KakaoMapDarkV19.dylib`)와, 하단 **홈** 탭을 길게 눌러 다크모드를 켜고 끌 수 있는 설정 화면(`KakaoMapTweakSettings.dylib`)을 함께 패키징합니다.

## 포함된 모듈

| 모듈 | 설명 |
|------|------|
| `KakaoMapTweakSettings` | 하단 탭바(`FloatingPillTabBar`)의 가장 왼쪽 **홈** 탭을 약 `0.7초` 길게 누르면 **트윅 설정** 화면을 엽니다. |
| `KakaoMapDarkV19` | 카카오맵 다크모드 (로드뷰 사진은 원본 색상 유지, `prebuilt/`에 원본 dylib/plist 포함). |

## 빌드 결과물

- `KakaoMapTweakSettings.dylib` — 홈 탭 길게 누르기 설정 화면 dylib
- `KakaoMapDarkV19.dylib` — 다크모드 V19 dylib
- `KakaoMapTweaks_19.1.0_iphoneos-arm64.deb` — Rootless 탈옥용 (`xz` 압축, `/var/jb/Library/MobileSubstrate/DynamicLibraries/`)
- `KakaoMapTweaks_19.1.0_iphoneos-arm.deb` — Rootful 탈옥용 (`xz` 압축, `/Library/MobileSubstrate/DynamicLibraries/`)

## GitHub Actions로 빌드하기

1. 이 폴더의 내용을 GitHub 저장소에 푸시합니다.
2. **자동 빌드**: `main` 브랜치에 push하거나 PR을 올리면 `.github/workflows/build.yml`이 실행됩니다.
3. **수동 빌드**: GitHub 저장소 **Actions** → **Build KakaoMap Tweaks** → **Run workflow**에서 실행할 수 있습니다.
4. 빌드가 끝나면 **Artifacts**에서 `KakaoMapTweaks`(`KakaoMapTweakSettings.dylib`, `KakaoMapDarkV19.dylib`, `.deb` 2개)를 다운로드합니다.
5. `v19.1.0` 같은 태그를 푸시하면 GitHub **Releases**에 파일이 자동 첨부됩니다.

## 설치 및 주입 방법

- **사이드로딩(IPA 주입)**: Sideloadly / ESign / Feather / Azule 등으로 복호화된 IPA에 `KakaoMapDarkV19.dylib`와 `KakaoMapTweakSettings.dylib` **2개 모두** 주입합니다.
- **탈옥 기기**: 기기 환경에 맞는 `.deb` 파일(`iphoneos-arm64` Rootless 또는 `iphoneos-arm` Rootful)을 Sileo / Zebra 등으로 설치합니다. (`com.kang.kakaomapdarkv19`와 충돌/대체 설정되어 있어 기존 패키지를 자동으로 교체합니다.)

## 사용 방법

- 앱 하단 가장 왼쪽 **홈** 탭을 약 `0.7초` 길게 누르면 **트윅 설정** 화면이 열립니다.
- **다크모드** 스위치를 바꾼 뒤 **앱 종료**를 눌러 앱을 완전히 종료하고 다시 실행하면 적용됩니다.
- 참고: 내부적으로 `NSUserDefaults`의 `KBMDarkTweakXXX` 키를 반전(`YES` = 다크모드 꺼짐, `NO`/미설정 = 다크모드 켜짐)해 `KakaoMapDarkV19`와 상태를 공유합니다.
