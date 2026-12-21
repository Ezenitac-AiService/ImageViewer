**언어 / Language**: **[한국어](README.md)** | [English](README.en.md)

# ImageViewer

`Ezenitac-AiService/ImageViewer`는 `edith2580/ImageViewer` (`v1.0.6`)에서 독립 포크된 **Apple 전용 네이티브 이미지 뷰어**입니다.

## 지원 플랫폼 (Apple Silicon `arm64`)

- **macOS (`arm64`, macOS 15 Sequoia 이상)**: 최우선 지원. 최소 권한 App Sandbox + Hardened Runtime, Apple `ImageIO` 핵심 포맷, SwiftUI 셸 + AppKit/CoreAnimation 하이브리드 캔버스.
- **iOS (`arm64`)**: 공유 코어(`ImageViewerCore`) 구조 준비 완료 — **앱 UI 및 실기기 검증은 아직 미완료(Pending / Unverified)**입니다.
- **은퇴/제외된 플랫폼**: `Linux Ubuntu Desktop`, `Android`, Intel `x86_64` `macOS`, `Windows` 및 이전 Rust 워크스페이스는 `main`에서 제거되었습니다.
  - 이전 Rust/Linux 상태: 불변 태그 `legacy-rust-v1.1.0-alpha.2`
  - 이전 C#/.NET `v1.0.6` 상태: 불변 태그 `legacy-v1.0.6`

## 아키텍처 및 보안 요약

- **외부 Swift 패키지 의존성**: `0개` (Apple 시스템 프레임워크 전용)
- **App Sandbox 최소 권한**: `user-selected.read-only`, `bookmarks.app-scope` (네트워크 권한 없음)
- **`ImageIO` 심층 방어**: 시작 시 `CGImageSourceSetAllowableTypes` 구체적 리프 UTI 1회 고정, `kCGImageSourceShouldCache: false`, 압축 바이트 상한(`512 MB`), 기본 픽셀 상한(`150 MP`), 스크립트/문서 위장 차단(`SVG`, `MVG`, `PDF`, `EPS`, `PS`, `HTML`)
- **설정 저장소**: 컨테이너 내 `Application Support/ImageViewer/settings.json` (원자적 저장, `64 KB` 상한, 심볼릭 링크 거부)
- **문서 안내**: [지원 기능 및 등급](docs/CAPABILITIES.md) | [첫 실행 안내](docs/FIRST_LAUNCH.md) | [보안 정책](SECURITY.md) | [기여 가이드](CONTRIBUTING.md)

## 개발 및 검증 명령

```bash
swift build -Xswiftc -swift-version -Xswiftc 6
swift test -Xswiftc -swift-version -Xswiftc 6
swift test --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
swift test --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
python3 packaging/verify/verify-repo-governance.py
```

## 라이선스 및 업스트림 안내

본 프로젝트는 **GNU GPLv3 (`GPL-3.0-only`)** 라이선스를 따릅니다. 원작자 `edith2580`의 저작권 고지를 보존하며([NOTICE](NOTICE), [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)), 본 포크 관련 이슈는 원작자가 아닌 `Ezenitac-AiService/ImageViewer` 저장소로 등록해 주세요.
