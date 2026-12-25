**언어 / Language**: **[한국어](CONTRIBUTING.md)** | [English](CONTRIBUTING.en.md)

# 기여 가이드

- 모든 코드·테스트·문서 주석·스펙(`.agents/`, `.specify/`, `specs/`)은 영문으로 작성합니다.
- 사용자 응답·Git 커밋 메시지·루트 기본 문서는 한국어로 작성하며, 대응 영문 문서(`*.en.md`)를 함께 동기화합니다.
- **TDD 필수**: 실패하는 테스트를 먼저 작성한 뒤 최소 구현으로 통과시킵니다(외부 Swift 패키지 `0개` 유지).
- **지원 타깃**: Apple Silicon `arm64` **`macOS 27+`** 전용 (CI: `xcode-27`). `macOS 26 Tahoe` 이하는 지원하지 않습니다(헌장 `v6.0.0`). `Linux`, `Android`, Intel `x86_64`, `Windows` 지원은 은퇴했습니다.
- **PR 전 전체 검사는 로컬에서 실행합니다**(헌장 `v6.0.0`). 전체 Xcode가 설치된 Apple Silicon Mac에서 PR의 마지막 커밋으로 아래 명령을 통과시키고, 명령이 출력한 기록(커밋, 버전, 기기, 항목별 결과, 측정값)을 PR에 붙입니다. 커밋하지 않은 변경이 있으면 시작하지 않습니다. 문서만 바꾼 뒤에는 저장소 검사만 다시 실행하면 됩니다.
  ```bash
  python3 packaging/verify/local-check.py            # 전체 검사
  python3 packaging/verify/verify-repo-governance.py # 저장소 검사만
  ```
- 글자 인식 테스트와 속도 테스트는 다른 작업의 영향을 받으므로, 검사하는 동안 Mac에서 다른 무거운 작업을 하지 않습니다. 개발 Mac에서 속도 테스트를 통과해야 하며, 속도와 메모리 기준의 최종 판단은 주 사용 기기인 MacBook Neo의 결과로 합니다. 거기서 확인하지 못한 항목은 PR에 "미확인"으로 적습니다.
- **GitHub CI가 하는 검사**: PR은 커밋마다 한 번 빌드, 기능 테스트, 패키징, 앱 실행, 저장소 검사를 합니다. `main`에서는 TSan과 ASan도 실행하며, 릴리스 초안은 태그의 커밋이 TSan과 ASan을 통과해야 만들어집니다. 속도 테스트와, 실제 텍스트 인식이 필요한 테스트(`AccurateImageRecognizerTests`)는 GitHub에서 실행하지 않습니다. GitHub의 `macOS 27` 이미지에서는 macOS가 정확한 텍스트 인식을 준비하지 못하기 때문이며, 이 테스트는 로컬 전체 검사에서 반드시 통과해야 합니다(헌장 `v6.1.0`).
- GitHub CI도 통과해야 병합할 수 있습니다. 장비를 배정받지 못해 취소된 작업은 실패가 아니므로 다시 실행합니다.
