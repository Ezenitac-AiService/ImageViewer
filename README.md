**언어 / Language**: **[한국어](README.md)** | [English](README.en.md)

# ImageViewer

![어두운 슬레이트 인디고 배경 위 ImageViewer 앱 아이콘과 가로형 배너](docs/assets/github-banner.png)

`macOS 27.3+ arm64` · `Swift 6` · `GPL-3.0-only` · `Dependencies: 0` · `2.0.0-alpha.3`

빠르고 안전하게 사진·만화 압축 파일·동영상을 탐색하는 Apple Silicon macOS 네이티브 뷰어입니다.

## 주요 기능

- **탐색 및 적응형 브라우저**: 단일 파일·폴더 열기, 드래그 앤 드롭, 그리드·`Justified`·폭포수(Masonry) 브라우저(`⌘G`), 실시간 필터(`⌘F`), 이전/다음 형제 폴더 이동(`⌥←`/`⌥→`·마우스 사이드 버튼), 하위 폴더 재귀 열람(기본 OFF), 하단 고정 썸네일 바(`⌥⌘T`).
- **2페이지 보기 (`020`)**: 단일 페이지, 2페이지 나란히, 넓은 창 자동 전환과 좌→우/좌←우 읽기 방향·홀수+짝수/한 페이지 밀기(`⌥⌘P`) 조합을 지원합니다. 가로로 넓은 이미지, 애니메이션, 동영상은 단독으로 표시하며 탭별로 상태를 유지합니다.
- **탭과 창**: 폴더·압축 파일·이미지를 탭이나 독립된 창으로 열고, 닫은 탭을 다시 열며(`⌘⇧T`), 다음 시작 때 윈도우와 탭을 복원합니다(기본 OFF). 창마다 항상 위에 표시할 수 있습니다.
- **텍스트 인식·QR 코드**: 이미지 속 한국어·영어 텍스트를 선택·복사하고(`⇧⌘E`) QR 코드를 읽습니다(`⇧⌘K`). 움직이는 이미지(폴더·압축 파일)에서는 현재 보이는 프레임을 읽으며 모두 Mac 안에서 처리합니다.
- **읽기 전용 압축 파일 뷰어**: `.zip` / `.cbz` 내부의 정지 이미지와 움직이는 이미지(`GIF`, `WebP` 등)를 임시 압축 해제 없이 스트리밍으로 바로 열람합니다(암호화 압축, 한국어/일본어 파일명 인코딩 폴백, 자연스러운 파일명 순서 정렬 지원).
- **확장 포맷·HDR/EDR·동영상**: `JXL`, `EXR`, `PSD`, `DDS`, `HDR/Radiance` 확장 포맷과 HDR/EDR 고명암 표시를 지원하며, `.mp4`/`.mov`/`.m4v` 동영상은 썸네일과 인라인 재생을 제공합니다.
- **Finder 스타일 파일 정리 및 태그**: Finder에서 보기, 파일·이미지(PNG) 복사, 확장자 보존 이름 변경, 동일 볼륨 원자적 이동·복사, 새 폴더 만들기, 7색 Finder 컬러 태그·필터, 휴지통으로 이동(`Delete`/`⌘⌫`) 및 통합 실행 취소(`⌘Z`).
- **화면 제어 및 다국어**: EXIF 자동 회전·보기 회전, 회전·줌 잠금(`⌥⌘R`/`⌥⌘Z`), 확대·축소·이동, 슬라이드쇼 전환, 정보 HUD(`⌘I`), 몰입형 전체화면(`⌃⌘F`), 한국어(`ko`)·영어(`en`) UI(설정의 **언어**에서 재시작 없이 변경, 열기 창 등 macOS가 표시하는 창과 메뉴 항목은 시스템 언어).

![반투명 유리 카드와 폭포수 갤러리 창을 표현한 ImageViewer 콘셉트 미리보기](docs/assets/web-hero.png)
<sub>위 이미지는 프로젝트 디자인 콘셉트 미리보기입니다.</sub>

## 단축키

지원 포맷의 전체 목록과 기능 등급·제외 항목은 [지원 기능 및 등급](docs/CAPABILITIES.md)에서 확인할 수 있습니다.

| 구분 | 단축키 | 동작 |
| :--- | :--- | :--- |
| **탐색** | `⌘G` | 단일 이미지 / 그리드·폭포수 브라우저 전환 |
| **탐색** | `⌘F` | 브라우저 실시간 필터 (이름·태그·종류) |
| **탐색** | `←` / `→`, `↑` / `↓` | 이전 / 다음 미디어 (확대했을 때 `↑` / `↓`는 이미지 이동) |
| **탐색** | `⌥←` / `⌥→` | 이전 / 다음 형제 폴더 (마우스 사이드 버튼 지원) |
| **보기** | `Space` | 동영상 재생·일시정지 / 이미지 슬라이드쇼 |
| **보기** | `⌘L` / `⌘I` | 사이드바 / 정보 HUD 토글 |
| **보기** | `⌥⌘T` | 하단 썸네일 바 모드 순환 |
| **보기** | `⌥⌘P` | 2페이지 짝 한 칸 밀기 |
| **보기** | `⌘R` / `⇧⌘R` | 시계 방향 / 반시계 방향 보기 회전 |
| **보기** | `⌃⌘F` | 몰입형 전체화면 전환 |
| **인식** | `⇧⌘E` / `⇧⌘K` | 텍스트 인식 / QR 코드 읽기 (Mac 안에서만 처리) |
| **정리** | `Delete` / `⌘⌫` | 휴지통으로 이동 (확인 창 지원) |
| **정리** | `⌘Z` | 최근 작업 실행 취소 (휴지통·이름 변경·이동·복사·새 폴더) |

## 시작하기

### 지원 환경 및 요구 사항

- **지원**: Apple Silicon(`arm64`), **macOS 27.3 이상**, Swift 6.4 이상 도구체인(Xcode 또는 Command Line Tools)
- **대상 Mac**: MacBook Pro 14형(M5), MacBook Air(M5), MacBook Neo, Mac mini(M1). MacBook Pro에서 개발하고, MacBook Pro와 Mac mini에서 확인합니다. MacBook Neo는 가능할 때만 확인하며, 릴리스 노트에 확인 여부를 적습니다. MacBook Air에서는 확인하지 않습니다. `macOS 27.3`이 설치된 다른 Apple Silicon Mac에도 설치할 수 있지만, 그 Mac에서는 확인하지 않습니다.
- **다른 Mac에서 생긴 문제**: 대상 Mac에서도 나타나면 다루고, 그렇지 않으면 답변한 뒤 닫습니다. 보안 제보는 어느 Mac에서 왔든 코드를 기준으로 판단합니다([보안 정책](SECURITY.md)).
- **`macOS 27.0`–`27.2`**: 지원하지 않습니다. 이 앱은 출처를 모르는 이미지를 열고, Apple이 27.2와 27.3에서 이미지 해석 취약점을 고쳤기 때문입니다. `macOS` 업데이트를 권합니다. 업데이트하지 않으면 이 버전을 지원한 마지막 릴리스 `2.0.0-alpha.1`을 계속 쓸 수 있지만, 취약점은 남습니다.
- **지원 제외**: `macOS 26 Tahoe` 이하, `iOS`(현재 미지원), `Linux`, `Android`, Intel `x86_64`, `Windows`

### 빌드 및 실행

```bash
# 저장소 클론 후 프로젝트 폴더로 이동
cd ImageViewer

# Release .app 번들 및 .dmg 패키징 (Apple Silicon arm64)
./packaging/macos/package-macos.sh

# 빌드된 앱 실행
open dist/ImageViewer.app
```

> [!NOTE]
> 기본 서명은 ad-hoc(`-`)으로 처리되며 `dist/ImageViewer.app`과 `dist/ImageViewer-macos-arm64.dmg`가 생성됩니다. 재빌드 시 폴더 북마크가 초기화될 수 있으며, 첫 실행 및 폴더 승인 절차는 [첫 실행 안내](docs/FIRST_LAUNCH.md)를 참고하세요.

## 보안 및 아키텍처

- **외부 의존성 `0개`**: Apple 시스템 프레임워크(`SwiftUI`, `AppKit`, `Metal`, `ImageIO`, `AVFoundation`, `Vision`)만 사용합니다.
- **네트워크 권한 없음**: 로컬 파일만 처리하며 외부 전송·자동 업데이터가 없습니다.
- **격리 디코딩 및 읽기**: 외부 이미지·압축 파일은 별도 읽기 전용 XPC 프로세스(`DecoderService.xpc`)에서 해석하고, 폴더 목록과 파일 읽기는 쓰기 권한이 없는 별도 XPC 프로세스(`FileReaderService.xpc`)에서 처리합니다.

<details>
<summary>기술 아키텍처 및 보안 상세</summary>

- **App Sandbox 최소 권한 (`v4.4.0`)**: `user-selected.read-write`는 사용자 명시 요청 작업(휴지통으로 이동, 이름 변경·동일 볼륨 이동·복사, 새 폴더 만들기, Finder 컬러 태그 쓰기)에만 사용하며 영구 삭제와 백그라운드 자동 수정은 금지합니다. `bookmarks.app-scope` 외에 네트워크 권한은 없습니다.
- **`DecoderService.xpc`·`FileReaderService.xpc` 격리**: 두 프로세스 모두 독립 최소 샌드박스(`app-sandbox` 단독, `inherit` 없음)로 동작합니다. `DecoderService.xpc`는 `IOSurface` 제로 CPU 복사, 커널 속성 교차 검증, `15s` 타임아웃, 동일 파일 `0`회 재시도를 적용하고, `FileReaderService.xpc`는 응답 없는 볼륨의 폴더 읽기를 최대 `30s`로 제한해 앱이 멈추지 않도록 합니다.
- **`ImageIO` 심층 방어**: 시작 시 `CGImageSourceSetAllowableTypes` 구체적 리프 UTI 1회 고정, `kCGImageSourceShouldCache: false`, 압축 바이트 상한(`512 MB`), 기본 픽셀 상한(`150 MP`), 스크립트/문서 위장 차단(`SVG`, `MVG`, `PDF`, `EPS`, `PS`, `HTML`), 직접 연 이미지·동영상의 심볼릭 링크 거부(`O_NOFOLLOW`)를 적용합니다.
- **설정 저장소**: 컨테이너 내 `Application Support/ImageViewer/settings.json` (원자적 저장, `64 KB` 상한, 심볼릭 링크 거부).

</details>

## 개발·검증 및 문서

```bash
# 1. Swift 6 빌드
swift build -Xswiftc -swift-version -Xswiftc 6

# 2. 단위·통합 테스트 실행
swift test --no-parallel -Xswiftc -swift-version -Xswiftc 6

# 3. PR 전 전체 검사: TSan, ASan, 속도, 저장소 검사, 패키징 포함 (커밋한 상태에서 실행)
python3 packaging/verify/local-check.py
```

- **문서 안내**:
  - [지원 기능 및 등급](docs/CAPABILITIES.md) — 지원 포맷·기능 등급 및 제외 항목
  - [첫 실행 안내](docs/FIRST_LAUNCH.md) — 파일·압축·동영상 열기 및 폴더 접근 권한 안내
  - [보안 정책](SECURITY.md) — App Sandbox(`v4.4.0`), `DecoderService.xpc` 격리 및 취약점 제보
  - [변경 이력](CHANGELOG.md) — 버전별 주요 변경 및 기능 이력
  - [로드맵](docs/ROADMAP.md) — 병합된 마일스톤 현황, 계획된 작업 및 기술 기록
  - [기여 가이드](CONTRIBUTING.md) — 개발·PR 기여 원칙

## 라이선스 및 업스트림 안내

본 프로젝트는 **GNU GPLv3 (`GPL-3.0-only`)** 라이선스를 따르며, `edith2580/ImageViewer` (`v1.0.6`)에서 독립 포크되었습니다. 이전 기록은 `legacy-rust-v1.1.0-alpha.2`, `legacy-v1.0.6` 불변 태그에 보존되어 있습니다.

원작자 `edith2580`의 저작권 고지를 보존합니다([NOTICE](NOTICE), [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)). 버그 제보 및 문의는 원작자 저장소가 아닌 `Ezenitac-AiService/ImageViewer` 저장소 이슈로 등록해 주세요.
