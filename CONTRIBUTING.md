**언어 / Language**: **[한국어](CONTRIBUTING.md)** | [English](CONTRIBUTING.en.md)

# 기여 가이드

- 모든 코드·테스트·문서 주석·스펙(`.agents/`, `.specify/`, `specs/`)은 영문으로 작성합니다.
- 사용자 응답·Git 커밋 메시지·루트 기본 문서는 한국어로 작성하며, 대응 영문 문서(`*.en.md`)를 함께 동기화합니다.
- **TDD 필수**: 실패하는 테스트를 먼저 작성한 뒤 최소 구현으로 통과시킵니다(외부 Swift 패키지 `0개` 유지).
- **지원 타깃**: Apple Silicon `arm64` **`macOS 26+`** 전용 (CI: `macos-26`). `macOS 15 Sequoia` 이하는 지원하지 않습니다(헌장 `v5.0.0`). `Linux`, `Android`, Intel `x86_64`, `Windows` 지원은 은퇴했습니다.
- **PR 전 전체 검사는 로컬에서 실행합니다**(헌장 `v6.0.0`). 전체 Xcode가 설치된 Apple Silicon Mac에서 PR의 마지막 커밋으로 아래 항목을 모두 통과시키고, PR에 커밋, `macOS`·Xcode·Swift 버전, 기기, 항목별 결과를 적습니다. 문서만 바꾼 뒤에는 저장소 검사만 다시 실행하면 됩니다.
- 글자 인식 테스트와 속도 테스트는 다른 테스트와 동시에 돌리지 않습니다. 아래처럼 차례로 실행하면 안전합니다. 개발 Mac에서 속도 테스트를 통과해야 하며, 속도와 메모리 기준의 최종 판단은 주 사용 기기인 MacBook Neo의 결과로 합니다. 거기서 확인하지 못한 항목은 PR에 "미확인"으로 적습니다.
- GitHub CI도 통과해야 병합할 수 있습니다. 장비를 배정받지 못해 취소된 작업은 실패가 아니므로 다시 실행합니다.
- PR 전 실행 항목:
  ```bash
  swift test --no-parallel -Xswiftc -swift-version -Xswiftc 6
  swift test --no-parallel --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
  swift test --no-parallel --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
  python3 packaging/verify/verify-repo-governance.py
  ```
