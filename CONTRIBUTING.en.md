**언어 / Language**: [한국어](CONTRIBUTING.md) | **[English](CONTRIBUTING.en.md)**

# Contributing

- Code, tests, doc comments, and Spec-Kit artifacts (`.agents/`, `.specify/`, `specs/`) are written in English.
- User-facing replies, Git commit messages, and default root docs are Korean, paired with synchronized `*.en.md` files.
- **TDD mandatory**: Write failing tests first before minimal implementation (zero external Swift packages in milestone 1).
- **Active target**: Apple Silicon `arm64` **`macOS 26+`** (CI: `macos-26`). `macOS 15 Sequoia` and earlier are not supported (Constitution `v5.0.0`). `Linux`, `Android`, Intel `x86_64`, and `Windows` are retired.
- Pre-PR checks:
  ```bash
  swift test --no-parallel -Xswiftc -swift-version -Xswiftc 6
  swift test --no-parallel --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
  swift test --no-parallel --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
  python3 packaging/verify/verify-repo-governance.py
  ```
