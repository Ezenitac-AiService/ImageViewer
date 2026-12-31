**언어 / Language**: **[한국어](ROADMAP.md)** | [English](ROADMAP.en.md)

# ImageViewer 로드맵 · 분석 · 리서치 기록

> 마지막 갱신: `2026-12-29` (`feat/028-us3-reconciliation`, 헌장 `v8.1.0`)
> 새 세션에서 프로젝트 현황, 리서치 근거, 미뤄진 마일스톤을 즉시 복원하기 위한 기준 문서입니다.

---

## 1. 완료 및 머지된 마일스톤 (`main` @ `9c6186a`)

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
| `017-flowvision-ui-ux-parity` | PR #21 (`463f114`) | 통합 툴바, `Justified` 행 정렬, 사이드바, `⌘F` 필터, 폴더와 압축 파일 연속 순회 (자세한 내용은 2절) |
| `018-gestures-and-view-locks` | PR #23 (`df48323`), #24 (`b192240`), #25 (`d7eab86`), #26 (`54f397b`) | 최소 OS `macOS 26`, 길게 눌러 줌, 회전·줌 잠금, 우클릭 드래그 제스처, 휠·가장자리 클릭 설정, 브라우저 다중 선택과 일괄 작업, 새 폴더, 정보 보기 |
| `019-tabs-and-vision-tools` | PR #31 (`480452a`), #33 (`62f6b06`), #35 (`b72d5aa`), #36 (`f64e209`), #38 (`c9b8b1c`), #39 (`ae61aa1`), #40 (`8193d6c`), #41 (`7c04597`), #42 (`c7962d9`), #43 (`1d73ef7`), #46 (`9cf3ca2`), #44 (`d309ddd`), #47 (`6b93587`), #49 (`5309fb1`), #50 (`1a8a95c`), #52 (`382f7d9`), #53 (`fe2c13f`), #55 (`aa17108`), #56 (`1a0f351`), #57 (`ea0963a`), #58 (`000f571`), #60 (`35d6af2`), #62 (`49e93b0`), #63 (`4426acd`), #64 (`9c6186a`) | 독립된 창, 탭과 윈도우 복원, 항상 위, `Vision` 텍스트·QR 인식, 로컬 전체 검사 분담, 최소 OS `macOS 27.3`, 배포 파일 생성·확인 명령, Mac mini(M1) 대상 Mac 추가, 비공개 폴더 분리(`T180`), 실행 앱 차단 및 심층 방어 보강(`T151`/`T178`), Open decisions `O2`–`O9` 통합 수정, 지연 탭 복원 M1 `500 ms` 한도 충족, 복원 중 창·탭 닫기·탭 막대·동영상 복귀 결함 수정(`T181`–`T190`), 쓰지 않는 해석 코드 삭제(`T193`), 동영상 길이를 읽기 전 형식 확인(`T195`), 전체 화면 툴바(`T197`)와 메뉴 번역 멈춤(`T199`) 수정 |
| `020-two-page-spread-view` | PR #45 (`4fd5100`), #55 (`aa17108`) | 넓은 화면의 2페이지 보기: 한 페이지, 두 페이지, 창이 넓을 때만 두 페이지, 읽는 방향(왼쪽·오른쪽부터), 한 페이지 밀기(`⌥⌘P`), 동영상·움직이는 이미지·가로로 긴 이미지는 한 장만 표시; PR #55에서 `T179` 2페이지 결함 7건 수정 |
| `021-archive-gif-and-webp-webm` | PR #54 (`258dcd3`) | `.zip`/`.cbz` 내 움직이는 이미지(GIF, WebP 등, 암호화 압축 포함) 재생 수정, WebP 컨테이너 헤더 엄격 검증, 손상된 뒤쪽 프레임 시 마지막 정상 프레임 유지, 현재 표시 프레임 텍스트·QR 인식 |
| `029-wide-color-gamut-pipeline` | PR #71 (`c1564c6`), PR #72 (`3ed45cf`) | 정규 `extendedLinearDisplayP3` 16비트 표면으로 광색역 SDR 들뜸 제거, 무명 커스텀 ICC 보존, 게인맵/선형 HDR 판별 및 GPU SDR 톤매핑, 실시간 멀티 디스플레이 적응(`DisplayCapabilityMonitor`), SDR P3 썸네일/클립보드, `512 MB` 폴백, Info HUD/Show Info 색 정보 UI |
| `022-webm-hardware-playback` | PR #73 (`d42cbc3`), PR 2 | 무외부 의존성 `DecoderService.xpc` 격리 EBML/WebM 파싱 + 압축 바이너리 프레이밍, 하드웨어 전용 `VideoToolbox`(VP9 M1+, AV1 M3+/M5, M1 AV1 fail-closed 안내), `AlphaMode = 1` Metal 합성, 오버레이 컨트롤/단축키, `VideoCanvasView` 동적 HDR/SDR(`FR-011`), 압축 파일 제외 |

---

## 2. 병합 뒤 수동 확인이 남은 마일스톤

### `017-flowvision-ui-ux-parity` (PR #21 병합 완료, 수동 확인 `T066` 남음)
- PR #19·#20 머지
- **클린룸 원칙**: `FlowVision` GPL 소스 코드 복제·이식 금지, 공개 UX 패턴만 재설계
- **구현 범위 (`US1`–`US4`, 작업 `T001`–`T067`)**:
  - `US4`: 폴더와 `.zip`/`.cbz`를 동등한 가상 컨테이너로 연속 순회, 뒤로/앞으로 기록(50개), 경계 정지 + `2 s` 재확인 자동 진행
  - `US2`: `Justified` 행 정렬 레이아웃, 리치 카드, 콜라주/표지 카드, 크기 슬라이더, ↑/↓ 행 이동
  - `US1`: 통합 툴바(브레드크럼·미디어 요약·폭 기반 접기), 정렬 5종(EXIF 촬영일은 XPC 파싱), 전체화면 커서 자동 숨김
  - `US3`: `[폴더 | 파일]` 사이드바 트리, 즐겨찾기(최대 20개), `⌘F` 필터와 폴더 간 유지/초기화 설정
- **성능**: 자연 정렬 비교기를 이름당 1회 토큰화하도록 개선해 10,000개 폴더 첫 화면 `2.0 s → 0.7 s`
- **보류**: `US5` / `FR-009`(길게 눌러 줌, 우클릭 제스처, 회전/줌 잠금, 다중 선택, Show Info)는 `018`로 이관
- **수동 확인 대기 (`T066`)**: 샌드박스 `.app` 북마크 크기, VoiceOver 경계 안내, 전체화면 커서 숨김, SMB 지연

### `020-two-page-spread-view` (PR #45 병합 완료, 확인 `T036`·`T041` 남음)
- **수동 확인 대기**: 패키징한 앱에서 네 가지 배치, 창 크기에 따른 전환, 화살표·가장자리 클릭·휠 이동, `⌥⌘P`, 탭별 상태, VoiceOver, 한국어·영어 표시

---

## 3. 계획된 / 미뤄진 마일스톤

> 병합된 `020-two-page-spread-view`·`021-archive-gif-and-webp-webm` 및 예약된 `022`/`023`(WebM·한국어 자막)과의 번호 충돌을 피하기 위해 기존 `020-release-hardening`·`021-perf-harness`를 각각 `024`·`025`로 재부여했습니다.

1. **`023` — 한국어 자막 처리 (예약됨)**
   - 동영상 자막 표시 및 한국어 자막 인코딩·렌더링 품질 지원 검토
2. **`024-release-hardening` — 서명·공증 및 수동 수용 검증** (구 `020-release-hardening`, `028` US3 정리 완료)
   - **완료(`1`)**: 샌드박스 `.app` 북마크 크기 확인(`017` `T066`/`H1`, `04191d7`, `Mac17,2`, `macOS 27.3.1`, `800 B` 북마크 / `settings.json` `2165 B <= 4096 B`)
   - **외부 계정·하드웨어·사람 대기(`8`)**: Developer ID 서명·Apple 공증, 실제 HDR/EDR 디스플레이 밝기 검증, 실제 `JXL`/`EXR`/`PSD`/`DDS`/`HDR`/동영상 샘플 육안 확인, 전체 화면 포인터 복귀 확인(`H3`, 자동 숨김은 확인됨), VoiceOver 낭독(`H2`, `H9`, `H10`), 실제 네트워크 볼륨(`H4`), 깨끗한 Mac 첫 실행(`H11`), Mac mini 보기 메뉴 20회 확인(`H12`)
   - **남은 작업(`1`)**: Finder `Reveal`, 샌드박스 `NSOpenPanel`, 타 앱 `Cmd+V` 수동 데스크톱 수용 기록
3. **`025-perf-harness` — Apple Silicon 실측 성능 하네스** (구 `021-perf-harness`, `028` US3 정리 완료)
   - **완료(`6`, `f13bd89`, `Macmini9,1`, `8 GB`, `macOS 27.3.1`, Swift `6.4.4`, 모두 1차 통과)**: 10,000장 첫 화면 `706 ms` (`<= 1 s`), `openFolder` 10,000장 첫 표시 `746 ms` (`<= 1 s`), 필터 키 입력 `8.23 ms` (`<= 100 ms`), 레이아웃·캐시·헤더·정보·새 폴더·선택·조회 예산, 모든 측정된 메인 액터 제어 응답 최대 `92.9 ms` (`<= 100 ms`), 무응답 100회 시도 후 메모리 증가 `0 MB` (`<= 10 MB`)
   - **남은 작업(`2`)**: 상시 최대 메모리 `<= 470 MB` 자동 게이트(현재 `limits-check.py memory` 대화형 `footprint` 조회만 존재), M1 로컬에만 남은 추가 `11`개 타이밍 행 및 대화형 2부 기록 동기화
4. **`019` 후속 — 목록을 읽는 도중 응답을 멈춘 볼륨 (`027` US1 + `028` US2 구현 완료)**
   - 폴더 목록과 파일 읽기는 읽기 전용 `FileReaderService.xpc`로, 파일 명령(이름 변경·이동·복사·휴지통·태그·새 폴더·실행 취소)은 볼륨별 잠금과 유한 워커 풀(`FileCommandExecutor`)로 분리해 모두 최대 `30 s`로 제한했습니다(`1 s` 안내·VoiceOver 공지, 미확인 타임아웃/롤백 시 `⌘Z` 초기화, `⌘Q`/`⌘W` `2 s` 대기 후 **계속 기다리기** / **그래도 종료·닫기**). 남은 한계: 응답 없는 볼륨에서 `AVFoundation` 동영상·썸네일·길이 읽기, OS 커널에 묶인 파일 호출, 외부 항목 선택 중 종료하면 볼륨 응답 전까지 즉시 재실행이 안 될 수 있습니다.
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
- **PR 검사 분담 (헌장 `v7.0.0`, `019` PR ⑧)**: 개발 Mac의 전체 검사(일반·TSan·ASan·속도·실제 텍스트 인식·패키징·앱 실행)가 병합을 결정하고, 통과하면 커밋에 `Local Full Run` 서명을 남김. GitHub는 Linux에서 저장소 검사만 하며 macOS 작업은 없음. GitHub의 macOS 작업 일부가 컴퓨터를 배정받지 못하고 취소됐고, 통과한 PR 검사도 결과까지 8–145분(중앙값 23분)이 걸렸으며, GitHub의 가상 Mac은 실제 텍스트 인식과 속도를 확인하지 못했기 때문임. 방법은 `CONTRIBUTING.md`에 있음.
- **GitHub Ruleset**: 저장소 Ruleset은 `--admin` 우회까지 차단하며, 필수 체크 `Local Full Run`과 `Governance Audit`가 `SUCCESS`여야 머지 가능(PR ⑧ 전에는 `Build, Test & Package`와 `Governance Audit`).
- **파일 정렬 5원칙 (`012`)**: CP949/CP932 폴백 → NFC/전각→반각(한글 자소 분해 방지 위해 순수 Swift ASCII 매핑) → 경로 세그먼트 분리 → 본문/확장자 분리 → 숫자 토큰 + 지연 선행 0 타이브레이커.
