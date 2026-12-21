**언어 / Language**: **[한국어](SECURITY.md)** | [English](SECURITY.en.md)

# 보안 정책

- 모든 외부 이미지, 경로, 드래그 앤 드롭 입력, 북마크, 설정 파일은 신뢰할 수 없는 입력(Zero Trust)으로 취급합니다.
- **최소 권한 App Sandbox + Hardened Runtime**: `user-selected.read-only`, `bookmarks.app-scope`만 허용하며 네트워크 권한을 부여하지 않습니다.
- **`ImageIO` 심층 방어 및 잔여 리스크**: 구체적 리프 UTI 화이트리스트(`CGImageSourceSetAllowableTypes`, 추상 `public.image` 금지), `kCGImageSourceShouldCache: false`, 압축 바이트 상한(`512 MB`), 기본 픽셀 상한(`150 MP`), 스크립트 위장 차단을 적용합니다. **전용 XPC 헬퍼 프로세스 격리**는 후속 보안 강화 마일스톤으로 예정되어 있으며, 현재는 인프로세스 파싱 잔여 리스크가 존재합니다.
- **N-2 롤링 OS 보안 정책**: 2026년 12월 기준 `macOS 15 (Sequoia)+`를 최소 지원 버전으로 유지하며 매년 재평가합니다.
- 보안 취약점은 공개 이슈 대신 저장소 비공개 보안 채널을 통해 제보해 주세요.
