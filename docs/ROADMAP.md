**언어 / Language**: **[한국어](ROADMAP.md)** | [English](ROADMAP.en.md)

# ImageViewer 로드맵 · 분석 · 리서치 기록

> 마지막 갱신: `2026-12-25` (`main` @ `b72d5aa`, 헌장 `v6.1.0`)
> 새 세션에서 프로젝트 현황, 리서치 근거, 미뤄진 마일스톤을 즉시 복원하기 위한 기준 문서입니다.

---

## 1. 완료 및 머지된 마일스톤 (`main` @ `54f397b`)

| 기능 | PR / 커밋 | 핵심 내용 |
|------|-----------|-----------|
| `007-macos-native-refactor` | PR #10 (`372df32`) | 무외부 의존성 Swift 6 / Apple Silicon `macOS 15+` 네이티브 전환 |
| `008-core-viewer-ux` | PR #11 (`43b870d`) | 줌/팬, 전체화면, EXIF, 슬라이드쇼, `MetalImageRenderer` |
| `009-xpc-decoder-isolation` | PR #11 (`43b870d`) | 독립 최소 샌드박스 `DecoderService.xpc` (`IOSurface` 제로 CPU 복사) |
| `010-thumbnail-strip` | PR #12 (`0cc6784`) | 하단 고정 `84 pt` 썸네일 바 (`alwaysShow` 기본, `⌥⌘T`) |
| `011-trash-deletion` | PR #13 (`1289cda`) | 휴지통 이동 삭제 (`Delete`/`⌘⌫`), 인윈도우 확인 창, `⌘Z` 복원 |
| `012-archive-viewer` | PR #14 (`04a57e0`) | `.zip`/`.cbz` 스트리밍 뷰어 (`64 KB` raw DEFLATE, `CP949`/`CP932`, `ZipCrypto`/`AES`, 5원칙 자연 정렬) |
| `013-waterfall-and-folder-nav` | PR #15 (`71a9e30`) | 그리드·메이슨리 브라우저(`⌘G`), 형제 폴더 점프(`⌥←`/`⌥→`, 마우스 사이드 버튼), 재귀 열람 |
| `014-hdr-and-extended-formats` | PR #16 (`4f142e0`) | HDR/EDR 표시 토글(기본 ON, 3요소 동시 활성화), `JXL`/`EXR`/`PSD`/`DDS`/`HDR` 확장 포맷 |
| `015-finder-organize-and-tags` | PR #17 (`eac98c2`) | 헌장 `v4.4.0`, Reveal/복사(PNG), 이름 변경(확장자 보존·APFS 2단계 롤백), 이동/복사, 통합 단일 슬롯 `⌘Z` Undo, Finder 7색 태그 & OR 필터 |
| `016-video-media` | PR #18 (`a733ea0`) | `.mp4`/`.mov`/`.m4v` 네이티브 썸네일(`image(at:)`) 및 인라인 재생(음소거 자동·반복 기본), `Space` 문맥 분기, `⌘O` 압축 파일 열기 수정 |
| `018-gestures-and-view-locks` | PR #23 (`df48323`), #24 (`b192240`), #25 (`d7eab86`), #26 (`54f397b`) | 최소 OS `macOS 26`, 길게 눌러 줌, 회전·줌 잠금, 우클릭 드래그 제스처, 휠·가장자리 클릭 설정, 브라우저 다중 선택과 일괄 작업, 새 폴더, 정보 보기 |

---

## 2. 진행 중 / 초안 완료 마일스톤

### `017-flowvision-ui-ux-parity` (구현 완료, 브랜치 `017-gallery-implementation`, PR 대기)
- 경로: `specs/017-flowvision-ui-ux-parity/` (스펙·계획·리서치·데이터 모델·계약·작업 목록, PR #19·#20 머지)
- **클린룸 원칙**: `FlowVision` GPL 소스 코드 복제·이식 금지, 공개 UX 패턴만 재설계
- **구현 범위 (`US1`–`US4`, 작업 `T001`–`T067`)**:
  - `US4`: 폴더와 `.zip`/`.cbz`를 동등한 가상 컨테이너로 연속 순회, 뒤로/앞으로 기록(50개), 경계 정지 + `2 s` 재확인 자동 진행
  - `US2`: `Justified` 행 정렬 레이아웃, 리치 카드, 콜라주/표지 카드, 크기 슬라이더, ↑/↓ 행 이동
  - `US1`: 통합 툴바(브레드크럼·미디어 요약·폭 기반 접기), 정렬 5종(EXIF 촬영일은 XPC 파싱), 전체화면 커서 자동 숨김
  - `US3`: `[폴더 | 파일]` 사이드바 트리, 즐겨찾기(최대 20개), `⌘F` 필터와 폴더 간 유지/초기화 설정
- **성능**: 자연 정렬 비교기를 이름당 1회 토큰화하도록 개선해 10,000개 폴더 첫 화면 `2.0 s → 0.7 s`
- **보류**: `US5` / `FR-009`(길게 눌러 줌, 우클릭 제스처, 회전/줌 잠금, 다중 선택, Show Info)는 `018`로 이관
- **수동 확인 대기 (`T066`)**: 샌드박스 `.app` 북마크 크기, VoiceOver 경계 안내, 전체화면 커서 숨김, SMB 지연

---

## 3. 계획된 / 미뤄진 마일스톤

1. **`019-tabs-and-vision-tools`** — `017`에서 분리된 4단계 (`specs/019-tabs-and-vision-tools/`, PR 3개와 보완 PR 3개, 기능 구현 완료·보완 작업 남음)
   - **병합 완료 (PR ①)**: 독립된 창, 창 사이의 파일 변경 전달과 파일 작업 잠금
   - **병합 완료 (PR ②, #33 `62f6b06`)**: 탭, 윈도우와 탭 복원, 항상 위
   - **병합 완료 (PR ③, #35 `b72d5aa`)**: 텍스트 인식, QR 코드 읽기
   - **병합 완료 (PR ④, #36 `f64e209`)**: 로컬 전체 검사와 GitHub 검사 분담
   - **진행 중**: 최소 OS `macOS 27` 전환 PR, 그다음 PR ⑤(읽을 수 없거나 응답하지 않는 위치, 빈 폴더에 남는 안내 문구)
   - 네이티브 `NSWindow` 탭(`⌥⌘` 클릭·휠 클릭 백그라운드 탭, `⌘⇧T` 복구), 항상 위(Floating)
   - 온디바이스 Apple `Vision` OCR / QR 인식 (외부 의존성·네트워크 0)
2. **`020-release-hardening` — 서명·공증 및 수동 수용 검증**
   - Developer ID 서명·Apple 공증 (ad-hoc 재빌드 시 북마크 초기화 해소)
   - 실제 HDR/EDR 디스플레이 밝기 출력 검증
   - 실제 `JXL`/`EXR`/`PSD`/`DDS`/`HDR`/동영상 샘플 파일 육안 디코딩/재생 확인
   - Finder `Reveal`, `NSOpenPanel`, 타 앱 `Cmd+V`, `AXUIElement`/VoiceOver 수동 확인
3. **`021-perf-harness` — Apple Silicon 실측 성능 하네스**
   - 10,000장 폴더 첫 이미지 `<= 1 s`, 제어 응답 `<= 100 ms`, 메모리 목표(`<= 470 MB`) 실측
5. **보류 / `Unavailable` 포맷**
   - `.7z`, `.rar` 확장 압축 포맷 (GPLv3 호환성·보안 감사 및 외부 의존성 결정 선행 필요)
   - `.pcx`, `.mkv`, `.avi` 비네이티브 포맷
   - `iOS` (헌장 `v4.4.0` 기준 미지원)

---

## 4. 핵심 리서치 및 검증된 기술 함정 (재발 방지)

- **macOS 한국어 Finder 컬러 태그명 (`_kMDItemUserTags`)**: 실제 기본값은 `"빨강"/"초록"`이 아닌 **`"빨간색"`, `"주황색"`, `"노란색"`, `"녹색"`, `"파란색"`, `"보라색"`, `"회색"`** (인덱스 `6,7,5,2,4,3,1`), 영어는 `Gray`/`Grey` 공존. 태그 삭제 시 `nil` 대신 **빈 배열 `[String]()`** 전달 필수. 커스텀 태그 보존 필수.
- **APFS & 파일명 정규화**: APFS는 정규화 비구분·보존 방식. 기본 대소문자 비구분 APFS에서 `photo.jpg` → `Photo.jpg` 리네임은 `volumeSupportsCaseSensitiveNamesKey == false`일 때 **임시 UUID 2단계 이동 + 실패 시 롤백** 필수.
- **`FileManager.moveItem` 크로스 볼륨 위험**: 서로 다른 볼륨 간 `moveItem`은 비원자적 `copy` + `remove`로 동작함. `volumeIdentifierKey`로 동일 볼륨 확인 후 크로스 볼륨은 fail-closed 처리.
- **`NSPasteboard` 이미지 복사**: `clearContents()` 선행 호출 필수. `NSImage` 직접 전달 시 비압축 TIFF 블로트가 발생하므로 `NSPasteboardItem` `.png` 우선 기록.
- **`AVFoundation` (`macOS 15+`)**: 동기 `AVAssetImageGenerator.copyCGImage(at:actualTime:)`는 **deprecated** → 비동기 `image(at:)` 사용. `AVPlayerLooper`/`AVQueuePlayer`/`AVPlayerView`는 명시적 `teardown()`(`pause` → `disableLooping` → `removeAllItems` → `player = nil`) 및 `dismantleNSView` 필수.
- **ISO BMFF `ftyp` 충돌 방지**: `HEIC`/`HEICS`/`AVIF`도 `offset 4`의 `ftyp`를 사용함. `VideoMagicByteSniffer`는 스크립트 거부 우선 검사 후 비디오 브랜드(`isom`, `mp42`, `qt  `, `M4V ` 등)만 허용해야 하며, `videoExtensions`는 `candidateExtensions`(압축 파일용)와 엄격 분리.
- **(과거 기록, `macos-15` CI 제외 전) Xcode 16.4 SILGen 크래시 회피**: `@StateObject` 생성 경로에서 `MacViewerModel.init`에 `@MainActor` 기본 인자를 두면 컴파일러가 크래시(`signal 11/10`)함 → 항상 옵셔널 `= nil` 기본값 사용.
- **CLT 전용 로컬 환경 `SwiftUIMacros` 제약**: SwiftUI 뷰에서 `@State` 사용 시 컴파일 실패 → `ObservableObject`의 `@Published` 사용. 현재 개발 Mac(MacBook Pro 14인치, M5, 32GB)에는 전체 Xcode 27.3이 있어 이 제약이 없지만, CLT만 있는 기여자를 위해 규칙은 유지함.
- **PR 검사 분담 (헌장 `v6.0.0`)**: 전체 검사(일반·TSan·ASan·속도)는 개발 Mac에서 실행하고, GitHub CI는 `macOS 27`(`xcode-27` 러너) 빌드·기능 테스트·패키징을 확인함. 실제 텍스트 인식 테스트 8개는 GitHub 이미지에서 macOS가 인식 모델을 준비하지 못해 로컬 전체 검사에서만 실행함(`019` T135). 로컬 전체 검사 명령과 CI 설정 변경은 `019` 작업 T123, T124(PR ④)로 구현함. 읽을 수 없거나 응답하지 않는 위치 수정(T114, PR ⑤)은 `macOS 27` 전환 PR 다음에 진행함. 근거: `specs/019-tabs-and-vision-tools/research.md` R16.
- **GitHub Ruleset**: 저장소 Ruleset은 `--admin` 우회까지 차단하며 필수 체크 `Build, Test & Package`와 `Governance Audit`가 `SUCCESS`여야 머지 가능.
- **파일 정렬 5원칙 (`012`)**: CP949/CP932 폴백 → NFC/전각→반각(한글 자소 분해 방지 위해 순수 Swift ASCII 매핑) → 경로 세그먼트 분리 → 본문/확장자 분리 → 숫자 토큰 + 지연 선행 0 타이브레이커.
