**언어 / Language**: **[한국어](CAPABILITIES.md)** | [English](CAPABILITIES.en.md)

# 지원 기능 및 등급

| 기능 / 포맷 | 등급 | 비고 |
|-------------|------|------|
| JPEG, PNG/APNG, GIF, BMP, TIFF, WebP, ICO, HEIC, HEICS, AVIF | **Core** | Apple `ImageIO` 구체적 리프 UTI 기반 (`macOS 15+`, `arm64`) |
| 단일 파일 실행 / 폴더 탐색 / 그리드·폭포수 브라우저(`⌘G`) / 이전·다음 폴더(`⌥←`/`⌥→`·마우스 사이드 버튼) / 하위 폴더 재귀 열람 / 확대·축소·이동 / 드래그 앤 드롭 / EXIF 자동 회전·보기 회전 / 정보 HUD·사이드바·하단 고정 썸네일 바(`alwaysShow` 기본) / 휴지통 이동 삭제(`Delete`/`⌘⌫`, `←`/`→` 확인 창, `⌘Z` 복원) / 슬라이드쇼 전환 / 몰입형 전체화면 / 광색역 색 관리 / `ko`·`en` UI | **Core** | 최소 권한 App Sandbox (`user-selected.read-write` 휴지통 전용, `bookmarks.app-scope`), Mos 호환 휠 디바운스, Metal 선형 광원 밉맵, `⌥⌘T` 썸네일 모드 순환, 다중 컬럼 `LazyVStack` 메이슨리 |
| `iOS` | **Unavailable** | 현재 미지원 (`macOS 15+ arm64` 전용) |
| `.zip`, `.cbz` 읽기 전용 압축 파일 뷰어 | **Core** | `DecoderService.xpc` 내부 랜덤 액세스 스트리밍, `64 KB` raw DEFLATE(`CWE-409` 방어), `ZipCrypto` + WinZip `AES` `AE-2`, `CP949`/`CP932` 폴백 + 5원칙 자연 정렬 기본 |
| JXL, EXR, PSD, DDS, HDR/Radiance (확장 포맷) 및 Metal HDR/EDR 표시 | **Extended** | 시스템 `CGImageSourceCopyTypeIdentifiers()` 동적 교차 검증, 스크립트 거부 우선 매직 바이트 스니핑, EDR 토글 기본 ON(`.rgba16Float` + 확장 선형 색공간 동시 활성화) |
| Finder에서 보기 / 파일·이미지 복사(PNG) / 이름 변경(확장자 보존·APFS 대소문자 2단계 롤백) / 이동(동일 볼륨 원자적)·복사 / 통합 단일 슬롯 `⌘Z` Undo / Finder 7색 컬러 태그(커스텀 보존·OR 필터) | **Core** | 헌장 `v4.4.0` 기반 사용자 명시적 작업 전용(`DecoderService.xpc` 쓰기 0), 압축 파일 내부는 이미지 복사·상위 압축 파일 Reveal만 허용 |
| `.mp4`, `.mov`, `.m4v` 네이티브 동영상 썸네일 및 인라인 재생 | **Core** | 무외부 의존성 Apple `AVFoundation`/`AVKit`(비동기 `image(at:)`, `AVQueuePlayer`/`AVPlayerLooper` 명시적 `teardown()`), 음소거 자동 재생·반복 기본, `Space` 재생/일시정지, 압축 파일 내부 제외 |
| PCX, `.mkv`, `.avi`, `.7z`, `.rar` | **Unavailable** | 후속 마일스톤으로 이관 |
| 자동 업데이터 | **Unavailable** | 외부 네트워크 클라이언트 `0개` |
| XPC 디코더 헬퍼 격리 (`DecoderService.xpc`) | **Core** | 독립 최소 샌드박스 (`app-sandbox` 단독, `inherit` 없음), `IOSurface` 제로 CPU 복사 + 커널 속성 교차 검증, `15 s` 타임아웃, 동일 파일 `0`회 재시도 |
