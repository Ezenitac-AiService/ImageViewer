# 변경 이력 (Changelog)

**언어 / Language**: **[한국어](CHANGELOG.md)** | [English](CHANGELOG.en.md)

이 프로젝트의 주요 변경 사항은 본 문서에 기록됩니다.

## [2.0.0-alpha.1] - 미출시 (Apple Silicon macOS 네이티브 Swift 6 전환 및 `008`–`016` 기능 반영)

GPLv3 §5(a)에 따른 수정 고지: 2026-12-22 `Ezenitac-AiService`가 Constitution `v4.1.0`–`v5.1.0`에 따라 수정했습니다.

### 추가됨 (Added)
- **격리 XPC 디코더 (`009`)**: 독립 최소 샌드박스(`app-sandbox` 단독) `DecoderService.xpc`와 `IOSurface` 제로 CPU 복사 + 커널 속성 교차 검증, `15s` 타임아웃, 동일 파일 `0`회 재시도 도입.
- **뷰어 핵심 UX 및 썸네일 바 (`008`, `010`)**: `MetalImageRenderer`(선형 광원 밉맵), 확대/축소/팬, 슬라이드쇼 전환, EXIF 회전, 정보 HUD(`⌘I`), 사이드바(`⌘L`), 몰입형 전체화면(`⌃⌘F`), 하단 고정 `84 pt` 썸네일 바(`alwaysShow` 기본, `⌥⌘T`).
- **휴지통 이동 삭제 (`011`)**: `Delete`/`⌘⌫` 인윈도우 확인 창(`←`/`→`) 및 `⌘Z` 복원.
- **읽기 전용 압축 파일 뷰어 (`012`)**: `.zip`/`.cbz` 랜덤 액세스 스트리밍(`64 KB` raw DEFLATE, `CWE-409` 방어), `ZipCrypto` + WinZip `AES` `AE-2`, `CP949`/`CP932` 폴백, 5원칙 자연 정렬.
- **그리드·폭포수 브라우저 및 폴더 탐색 (`013`)**: `⌘G` 브라우저 전환(Grid / 다중 컬럼 `LazyVStack` Waterfall), 형제 폴더 점프(`⌥←`/`⌥→`, 마우스 사이드 버튼), 하위 폴더 재귀 열람(기본 OFF).
- **HDR/EDR 및 확장 포맷 (`014`)**: `JXL`, `EXR`, `PSD`, `DDS`, `HDR/Radiance` 확장 포맷 지원 및 Metal HDR/EDR 표시 토글(기본 ON).
- **Finder 정리 및 컬러 태그 (`015`, 헌장 `v4.4.0`)**: Finder에서 보기, 파일·이미지(PNG) 복사, 확장자 보존 이름 변경(APFS 대소문자 2단계 롤백), 동일 볼륨 원자적 이동·복사, 통합 단일 슬롯 `⌘Z` Undo, Finder 7색 컬러 태그(커스텀 보존·OR 필터).
- **네이티브 동영상 (`016`)**: `.mp4`/`.mov`/`.m4v` 비동기 썸네일(`image(at:)`) 및 인라인 재생(음소거 자동·반복 기본), `Space` 문맥 분기(재생/일시정지 vs 슬라이드쇼), `⌘O` 압축 파일 열기 라우팅 수정.
- **제스처·보기 잠금·다중 선택 (`018`)**: 좌클릭 길게 `100%`·우클릭 길게 창 맞춤, 회전·줌 잠금(`⌥⌘R`/`⌥⌘Z`), 선택형 우클릭 드래그 제스처와 `W`/`S`, 마우스 휠 모드·감도·가장자리 클릭·툴팁 끄기 설정, 브라우저 다중 선택과 일괄 휴지통·이동·복사·태그(`⌘Z` 한 번에 복원), 선택 항목으로 새 폴더, 정보 보기 팝오버. 일괄 작업은 `1 s` 후 진행률과 취소를 보이고, 취소·실패 시 전부 되돌립니다. 폴더와 압축 파일도 일괄 작업에 포함되고, 정보 보기에 카메라 EXIF(기종·렌즈·노출·조리개·ISO)가 압축 파일 안의 이미지까지 나옵니다. 메뉴 막대의 파일 명령(휴지통·Finder에서 보기·파일 복사·이름 변경·이동·복사·태그)은 브라우저에서 선택한 항목에 적용됩니다.
- **앱 아이콘 및 저장소 시각 자산**: 투명 배경 `ImageViewer.png`(`1024×1024` RGBA), `packaging/macos/AppIcon.icns`(`Info.plist.in`·`package-macos.sh` 연동), `docs/assets/github-banner.png`, `docs/assets/web-hero.png` 반영.

### 수정됨 (Fixed)
- 격리 디코더로 연 이미지에서 회전(`⌘R`/`⇧⌘R`, 회전 잠금)이 화면에 나타나지 않던 문제. 이제 GPU에서 회전합니다.
- 한글 입력 상태에서 `A`/`D`/`W`/`S`/`F`와 브라우저의 `⌘A`가 동작하지 않던 문제.
- 썸네일 브라우저에서 많은 항목이 한꺼번에 사라지면 앱이 종료되던 문제.
- 많은 항목을 되돌리거나 태그할 때 앱이 멈추던 문제. 이제 `1 s`가 넘으면 진행률을 보이고, 끝날 때까지 다른 파일 작업을 막습니다.
- 확인 창이나 입력 창이 열린 동안에도 일부 파일 명령이 실행되던 문제.
- 폴더 복사가 중간에 실패하면 일부만 복사된 폴더가 남던 문제. 만들다 만 복사본은 휴지통으로 옮깁니다.
- `⌘F`를 눌러도 검색란에 바로 입력되지 않던 문제와, 입력란에서 `⌘Z`가 동작하지 않던 문제.
- 동영상의 이름을 바꾸면 이미지로 취급되던 문제.
- 실제 크기(`⌘1`)에서 휠로 확대하면 크기가 튀던 문제와, 줌 잠금이 실제 크기·창 맞춤 상태를 기억하지 못하던 문제.
- 정보 HUD(`⌘I`)가 잠금 표시를 가리던 문제.

### 변경됨 (Changed)
- **macOS 네이티브 Swift 6 전환**: 기존 Rust 워크스페이스를 `legacy-rust-v1.1.0-alpha.2` 불변 태그에 보존하고 `main`에서 제거한 뒤, 외부 의존성 `0개`의 `SwiftPM`(`ImageViewerCore` + `ImageViewerMacApp` + `ImageViewerDecoderService`)으로 전환했습니다.
- **타깃 플랫폼 정리**: `Linux Ubuntu Desktop`, `Android`, Intel `x86_64` `macOS` 지원을 `main`에서 완전히 삭제하고 **Apple Silicon `arm64` `macOS 26+`** 중심으로 단순화했습니다(`iOS` 앱 검증은 미완료/미지원).
- **최소 OS `macOS 26` (`018`, 헌장 `v5.0.0`)**: `macOS 15 Sequoia` 지원을 끝냈습니다. 최소 지원 버전(`LSMinimumSystemVersion`)과 `Package.swift`를 `26.0`으로 올리고, CI·릴리스 워크플로를 `macos-26` 러너만 쓰도록 바꿨습니다. 릴리스 번들 버전은 이제 태그에서 가져옵니다.
- **보안 강화 (`v4.4.0`)**: 최소 권한 App Sandbox(`user-selected.read-write`: 사용자 명시 요청 휴지통 이동·이름 변경·이동·복사·Finder 태그 쓰기 전용, `DecoderService.xpc`는 완전 읽기 전용; `bookmarks.app-scope`; 네트워크 권한 없음) + Hardened Runtime, `CGImageSourceSetAllowableTypes` 구체적 리프 UTI 1회 고정, `kCGImageSourceShouldCache: false`, `Application Support` 원자적 `64 KB` JSON 설정을 적용했습니다.

## [1.1.0-alpha.2] - 미출시 (실행 안정성 리팩터링 · 플랫폼 우선순위 재정렬)

`v1.1.0-alpha.1`이 macOS에서 사용할 수 없었던 문제를 고치고, 헌법 `v3.0.0`에 따라 플랫폼 지원 계층을 재정렬한 버전입니다. GPLv3 §5(a)에 따른 수정 고지: 2026-11-16–17 및 2026-11-24 `Ezenitac-AiService`가 수정했습니다.

### 수정됨 (Fixed)
- **macOS**: 창이 입력에 반응하지 않던 문제와 다운로드 앱이 "손상됨"으로 보이던 문제. 직접 작성한 창·렌더링 코드를 `eframe`으로 교체하고, 번들 전체를 ad-hoc 서명한 Apple Silicon·Intel 공용(universal) 파일로 배포합니다.
- 시작에 실패하면 아무 말 없이 종료되던 문제. 이제 원인을 알리는 창을 띄우고 진단 기록을 남깁니다.
- 여러 인스턴스가 동시에 설정을 저장할 때 저장이 실패할 수 있던 경쟁 조건.
- 폴더 내용이 바뀌면 처음 연 이미지로 돌아가던 문제.

### 변경됨 (Changed)
- **플랫폼 우선순위 재정렬 (2026-11-24, Constitution v3.0.0)**:
  - **최우선 (Top Priority, 빌드 결과 및 실행 검증)**: `macOS` (`aarch64` · `x86_64`)를 활성 최우선 검증 대상으로 전환했으며, `iOS` (`arm64`) 지원은 마일스톤 `007`에서 순차 구현할 예정입니다.
  - **하위 우선순위 (Lower Priority, 빌드 전용·미검증)**: `Linux` (`x86_64`)는 CI 컴파일·단위 테스트 및 빌드 전용 아카이브 생성만 유지하고 실행·창 검증을 수행하지 않습니다(`Android` 빌드 전용 예정은 `007`).
  - **지원 제외 (Excluded)**: `Windows` 빌드·패키징·실행 검증 및 Windows 전용 의존성(`windows`, `winreg`, `winresource`)을 제거했습니다(전환 이전 Windows C#/.NET `v1.0.6` 기록은 `legacy-v1.0.6` 태그 참고).
- 이번 버전은 검증된 기능만 제공합니다([기능 목록](docs/CAPABILITIES.md)). 업데이트 확인, 확장 포맷, OS 코덱, 셸 등록, 썸네일 줄은 제외했고 앱은 네트워크에 접속하지 않습니다.
- 파일 형식을 확장자가 아니라 내용으로 판별하고, 512MB를 넘는 파일은 읽기 전에 거부합니다.
- 처음 실행할 때 OS 언어(한국어·영어)를 따르고, 설정에서 언어를 바꿀 수 있습니다.
- macOS Finder "다른 앱으로 열기"를 지원합니다.
- 진단 기록 시각은 UTC로 표기합니다.

### 보안 (Security)
- `zip` 9(취약점 4건 수정), `lru` 0.19(unsound 2건 수정), `notify` 8(유지보수 중단 의존성 제거)로 올렸습니다.
- 릴리스는 최우선 대상(`macOS`)에서 실제로 실행해 검사하고, `cargo deny`에서 알려진 취약점이 발견되면 초안이 생성되지 않습니다.

## [1.1.0-alpha.1] - 2026-11-16 (독립 크로스 플랫폼 Rust 포크 — 알파 프리릴리스)

### 변경 사항 (Changed)
- **독립 포크 분리**: [edith2580/ImageViewer](https://github.com/edith2580/ImageViewer)(`v1.0.6`)에서 파생된 독립 크로스 플랫폼 포크 저장소로 `Ezenitac-AiService/ImageViewer`를 분리했습니다.
- **크로스 플랫폼 Rust 전면 전환**: 기존 Windows 전용 C#/.NET 코드베이스를 Windows·macOS·Linux를 지원하는 4-크레이트 Rust 워크스페이스(`iv-core`, `iv-media`, `iv-platform`, `iv-app`)로 재작성했습니다.
- **라이선스 및 고지 정비**: 루트 `LICENSE`(GNU GPLv3)와 일치하도록 Cargo 워크스페이스 메타데이터를 `GPL-3.0-only`로 통일하고, `NOTICE`(`NOTICE.en.md`), `THIRD_PARTY_NOTICES.md`(`THIRD_PARTY_NOTICES.en.md`), `deny.toml`(`cargo-deny` 라이선스 검증 게이트)을 추가했습니다.
- **업데이트 및 식별자 격리**: 자동 업데이트 피드를 `Ezenitac-AiService/ImageViewer` 전용으로 격리하고 OS별 릴리스 에셋 자동 선택을 적용했으며, 기존 `ImageViewer` 설정 폴더(`settings.json`) 호환성을 유지하면서 macOS 번들 ID를 `com.ezenitac.imageviewer`로 갱신했습니다.
- **레거시 아카이브 보존**: 전환 이전의 Windows C#/.NET `v1.0.6` 기준선을 불변 Git 태그 `legacy-v1.0.6`에 보존했습니다.

## [1.0.6] - 업스트림 레거시 기준선

- 원작자 `edith2580`(`edith2580/ImageViewer`)의 Windows C#/.NET 릴리스이며, Git 태그 `legacy-v1.0.6`에 아카이브되어 있습니다.
