**언어 / Language**: **[한국어](SECURITY.md)** | [English](SECURITY.en.md)

# 보안 정책

- 모든 외부 이미지, 동영상, 압축 파일, 경로, 드래그 앤 드롭 입력, 북마크, 설정 파일은 신뢰할 수 없는 입력(Zero Trust)으로 취급합니다.
- **최소 권한 App Sandbox + Hardened Runtime (`v4.4.0`)**:
  - 메인 앱(`ImageViewerMacApp`): `user-selected.read-write`는 **사용자의 명시적 요청에 의한 작업(휴지통 이동 삭제, 이름 변경·동일 볼륨 이동·복사, 새 폴더 만들기, Finder 컬러 태그 쓰기)**에만 사용하며, 영구 삭제(`unlink`)와 백그라운드 자동 수정은 금지합니다. `bookmarks.app-scope` 외에 네트워크 권한은 부여하지 않습니다.
  - 격리 디코더(`DecoderService.xpc`) 및 격리 파일 리더(`FileReaderService.xpc`): 독립 최소 샌드박스(`app-sandbox` 단독, `inherit` 없음)로 동작하며 **사용자의 파일에 쓸 권한이 전혀 없습니다**.
- **격리 XPC 디코더(`DecoderService.xpc`) 및 리더(`FileReaderService.xpc`)**: 모든 이미지·압축 파일 디코딩은 `DecoderService.xpc`로 격리되며, `IOSurface` 제로 CPU 복사와 커널 속성 교차 검증, `15s` 타임아웃, 동일 파일 `0`회 재시도를 강제합니다. 폴더 목록과 파일 읽기는 읽기 전용 `FileReaderService.xpc`로 격리해 응답 없는 볼륨 읽기를 최대 `30s`로 제한하고, 파일 명령은 메인 액터 밖의 볼륨별 잠금과 유한 워커 풀(`FileCommandExecutor`: 볼륨당 `8`·전체 `16`)에서 `30s`로 제한해 자원 고갈을 막습니다(OS 커널에 묶인 호출이나 동영상·외부 항목 선택 중 종료하면 볼륨 응답 전까지 즉시 재실행이 안 될 수 있습니다).
- **텍스트·QR 인식**: macOS `Vision`은 격리 디코더 안에서만 실행됩니다. 앱과 디코더 모두 네트워크 권한이 없습니다. 인식한 내용은 신뢰할 수 없는 입력으로 보고 크기와 형식을 검증하며, 로그·설정·오류 메시지에 남기지 않습니다. QR 코드의 주소는 `http`·`https`만, 전체 주소를 보여 주는 확인 뒤에 기본 브라우저로 넘깁니다.
- **`ImageIO` 심층 방어**: 시작 시 `CGImageSourceSetAllowableTypes` 구체적 리프 UTI 화이트리스트 1회 고정(추상 `public.image` 금지), `kCGImageSourceShouldCache: false`, 압축 바이트 상한(`512 MB`), 기본 픽셀 상한(`150 MP`), 스크립트/문서 위장 차단(`SVG`, `MVG`, `PDF`, `EPS`, `PS`, `HTML`), WebP 컨테이너 헤더 엄격 검증(`021`)을 적용합니다.
- **압축 파일·동영상·경로 안전**: `.zip`/`.cbz`는 읽기 전용 랜덤 액세스 스트리밍(`64 KB` raw DEFLATE, `CWE-409` 방어)만 허용하며 내부 동영상·쓰기 작업을 차단합니다. `.mp4`/`.mov`/`.m4v`는 스크립트 거부 우선 ISO BMFF `ftyp` 매직 바이트 스니핑과 로컬 정규 파일 검증을 거칩니다. 직접 여는 이미지·동영상과 재귀 열거·폴더 점프·파일 정리는 심볼릭 링크를 거부(`O_NOFOLLOW`, `CWE-22`)하고 승인된 루트 범위 내부에서만 수행합니다.
- **색 프로필 잔여 위험 (`027` `T048`)**: 광색역·CMYK·HDR 색 정확도를 유지하기 위해 `DecoderService.xpc`가 원본 ICC 프로필(최대 `1 MB`)을 메인 앱으로 전달하고 메인 앱이 `CGColorSpace`를 생성합니다(`ImageCanvasView`, `MetalImageRenderer`). 헬퍼 내부에서 고정 색공간으로 변환하면 `DisplayP3` 8비트는 색이 잘리고(`Adobe RGB`·`ProPhoto`·`CMYK`·`HDR`), `ExtendedLinearP3` 16비트는 M1 `150 MP` 기준 `563–1978 ms`가 추가되므로, `1 MB` 상한을 둔 현재 방식을 잔여 위험으로 수용하고 유지합니다.
- **설정 저장소**: 컨테이너 내 `Application Support/ImageViewer/settings.json` (원자적 저장, `64 KB` 상한, 심볼릭 링크 거부).
- **최신 OS 지원 정책**: 최신 `macOS` 메이저 버전만, `macOS 27.3`부터 지원합니다(2026년 12월 기준, `arm64`). Apple이 27.2와 27.3에서 이미지 해석 취약점을 고쳤기 때문입니다. 보안 업데이트가 끝난 OS는 지원하지 않습니다. 새 메이저 버전이 나오면 다시 평가합니다. `macOS 27.2` 이하는 지원하지 않습니다.
- **확인하는 Mac**: MacBook Pro 14형(M5)과 Mac mini(M1)에서 확인합니다. MacBook Neo도 대상이지만 가능할 때만 확인하고, MacBook Air(M5)도 대상이지만 확인하지 않으며, 다른 Apple Silicon Mac에서도 확인하지 않습니다. 그래도 보안 제보는 **어느 Mac에서 왔든** 코드를 기준으로 판단하며, 확인하지 않는 Mac이라는 이유로 닫지 않습니다.
- 보안 취약점은 공개 이슈 대신 [비공개 제보 양식](https://github.com/Ezenitac-AiService/ImageViewer/security/advisories/new)으로 알려 주세요. GitHub 계정이 필요하며, 내용은 제보한 사람과 저장소 관리자만 볼 수 있습니다.
