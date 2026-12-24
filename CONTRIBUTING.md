**언어 / Language**: **[한국어](CONTRIBUTING.md)** | [English](CONTRIBUTING.en.md)

# 기여 가이드

- 모든 코드·테스트·문서 주석·스펙(`.agents/`, `.specify/`, `specs/`)은 영문으로 작성합니다.
- 사용자 응답·Git 커밋 메시지·루트 기본 문서는 한국어로 작성하며, 대응 영문 문서(`*.en.md`)를 함께 동기화합니다.
- **TDD 필수**: 실패하는 테스트를 먼저 작성한 뒤 최소 구현으로 통과시킵니다(외부 Swift 패키지 `0개` 유지).
- **지원 타깃**: Apple Silicon `arm64` **`macOS 26+`** 전용 (CI: `macos-26`). `macOS 15 Sequoia` 이하는 지원하지 않습니다(헌장 `v5.0.0`). `Linux`, `Android`, Intel `x86_64`, `Windows` 지원은 은퇴했습니다.
- PR 전 실행 항목:
  ```bash
  swift test --no-parallel -Xswiftc -swift-version -Xswiftc 6
  swift test --no-parallel --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
  swift test --no-parallel --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
  python3 packaging/verify/verify-repo-governance.py
  ```
