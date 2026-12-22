**언어 / Language**: **[한국어](CAPABILITIES.md)** | [English](CAPABILITIES.en.md)

# 지원 기능 및 등급

| 기능 / 포맷 | 등급 | 비고 |
|-------------|------|------|
| JPEG, PNG/APNG, GIF, BMP, TIFF, WebP, ICO, HEIC, HEICS, AVIF | **Core** | Apple `ImageIO` 구체적 리프 UTI 기반 (`macOS 26+`, `arm64`) |
| 단일 파일 실행 / 폴더 탐색 / 그리드·폭포수 브라우저(`⌘G`) / 이전·다음 폴더(`⌥←`/`⌥→`·마우스 사이드 버튼) / 하위 폴더 재귀 열람 / 확대·축소·이동 / 드래그 앤 드롭 / EXIF 자동 회전·보기 회전 / 정보 HUD·사이드바·하단 고정 썸네일 바(`alwaysShow` 기본) / 휴지통 이동 삭제(`Delete`/`⌘⌫`, `←`/`→` 확인 창, `⌘Z` 복원) / 슬라이드쇼 전환 / 몰입형 전체화면 / 광색역 색 관리 / `ko`·`en` UI | **Core** | 최소 권한 App Sandbox (`user-selected.read-write` 헌장 `v4.4.0`: 사용자 명시 요청 작업 전용, `bookmarks.app-scope`), Mos 호환 휠 디바운스, Metal 선형 광원 밉맵, `⌥⌘T` 썸네일 모드 순환, 다중 컬럼 `LazyVStack` 메이슨리 |
| `iOS` | **Unavailable** | 현재 미지원 (`macOS 26+ arm64` 전용) |
| 통합 상단 툴바(브레드크럼·뒤로/앞으로 `⌘[`/`⌘]`·상위 `⌘↑`·미디어 요약 카운트·폭 기반 단계적 접기) / 그리드·`Justified` 행 정렬·워터폴 브라우저 + 썸네일 크기 슬라이더(`160`–`768` px 버킷) / 리치 카드(Finder 태그 점·`ZIP`/`CBZ`/잠금 배지·해상도·재생 시간) / 하위 폴더 콜라주·압축 파일 표지 카드 / `[폴더 \| 파일]` 사이드바(지연 로딩 폴더 트리·즐겨찾기 최대 `20`개·태그 필터) / `⌘F` 실시간 필터(이름·태그·종류, `50 ms` 디바운스) / 이름·수정일·EXIF 촬영일·크기·태그 정렬 / 폴더와 `.zip`·`.cbz`를 동등하게 다루는 가상 컨테이너 연속 순회(`⌥←`/`⌥→`, 경계 `2 s` 재확인) / 전체화면 커서 자동 숨김 | **Core** | `017` 클린룸 재설계(외부 GPL 코드 0), 압축 파일 색인·표지·EXIF 날짜 파싱은 `DecoderService.xpc` 내부 전용, 심볼릭 링크 미추적·인가 루트 밖 접근 0(`CWE-22`), 즐겨찾기는 `settings.json` 내 Security-Scoped Bookmark(접근 불가 항목은 삭제 없이 재허용 안내), 10,000개 폴더 첫 화면 `≤ 1 s`·필터 `≤ 100 ms` 성능 테스트 |
| 좌클릭 길게 `100%` 확대·우클릭 길게 창 맞춤(놓으면 복원) / 회전 잠금(`⌥⌘R`)·줌 잠금(`⌥⌘Z`, 다음 이미지에도 유지·저장) / 우클릭 드래그 제스처(←/→ 이전·다음 폴더, ↑ 상위, ↓ 뒤로, 기본 OFF)와 `W`/`S` 키 / 마우스 휠 동작(이미지 전환 vs 포인터 기준 확대)·감도 `1`–`5`·`⌥` 반전 / 가장자리 클릭 이동(기본 OFF) / 호버 툴팁 끄기 / 브라우저 다중 선택(`⌘`·`Shift` 클릭, `⌘A`, `Esc`)·일괄 휴지통·이동·복사·태그(한 번 확인, `⌘Z` 한 번에 복원) / 선택 항목으로 새 폴더(실패·취소 시 전체 되돌림) / 정보 보기(개수·용량·종류, 폴더 크기는 백그라운드 계산) | **Core** | `018` 입력 옵션은 모두 기본 OFF 또는 기존 동작 유지, 트랙패드 제스처 불변, 모든 단축키는 `ShortcutGate` 경유(텍스트 입력·오버레이 중 차단), 영구 삭제 명령 없음(휴지통만, 헌장 VII), `1 s` 넘는 일괄 작업은 진행률·취소 표시 후 전체 롤백, 압축 파일 안에서는 변경 작업 비활성 |
| `.zip`, `.cbz` 읽기 전용 압축 파일 뷰어 | **Core** | `DecoderService.xpc` 내부 랜덤 액세스 스트리밍, `64 KB` raw DEFLATE(`CWE-409` 방어), `ZipCrypto` + WinZip `AES` `AE-2`, `CP949`/`CP932` 폴백 + 5원칙 자연 정렬 기본 |
| JXL, EXR, PSD, DDS, HDR/Radiance (확장 포맷) 및 Metal HDR/EDR 표시 | **Extended** | 시스템 `CGImageSourceCopyTypeIdentifiers()` 동적 교차 검증, 스크립트 거부 우선 매직 바이트 스니핑, EDR 토글 기본 ON(`.rgba16Float` + 확장 선형 색공간 동시 활성화) |
| Finder에서 보기 / 파일·이미지 복사(PNG) / 이름 변경(확장자 보존·APFS 대소문자 2단계 롤백) / 이동(동일 볼륨 원자적)·복사 / 통합 단일 슬롯 `⌘Z` Undo / Finder 7색 컬러 태그(커스텀 보존·OR 필터) | **Core** | 헌장 `v4.4.0` 기반 사용자 명시적 작업 전용(`DecoderService.xpc` 쓰기 0), 압축 파일 내부는 이미지 복사·상위 압축 파일 Reveal만 허용 |
| `.mp4`, `.mov`, `.m4v` 네이티브 동영상 썸네일 및 인라인 재생 | **Core** | 무외부 의존성 Apple `AVFoundation`/`AVKit`(비동기 `image(at:)`, `AVQueuePlayer`/`AVPlayerLooper` 명시적 `teardown()`), 음소거 자동 재생·반복 기본, `Space` 재생/일시정지, 압축 파일 내부 제외 |
| PCX, `.mkv`, `.avi`, `.7z`, `.rar` | **Unavailable** | 후속 마일스톤으로 이관 |
| 자동 업데이터 | **Unavailable** | 외부 네트워크 클라이언트 `0개` |
| XPC 디코더 헬퍼 격리 (`DecoderService.xpc`) | **Core** | 독립 최소 샌드박스 (`app-sandbox` 단독, `inherit` 없음), `IOSurface` 제로 CPU 복사 + 커널 속성 교차 검증, `15 s` 타임아웃, 동일 파일 `0`회 재시도 |
