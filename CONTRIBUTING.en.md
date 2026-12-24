**언어 / Language**: [한국어](CONTRIBUTING.md) | **[English](CONTRIBUTING.en.md)**

# Contributing

- Code, tests, doc comments, and Spec-Kit artifacts (`.agents/`, `.specify/`, `specs/`) are written in English.
- User-facing replies, Git commit messages, and default root docs are Korean, paired with synchronized `*.en.md` files.
- **TDD mandatory**: Write failing tests first before minimal implementation (zero external Swift packages in milestone 1).
- **Active target**: Apple Silicon `arm64` **`macOS 26+`** (CI: `macos-26`). `macOS 15 Sequoia` and earlier are not supported (Constitution `v5.0.0`). `Linux`, `Android`, Intel `x86_64`, and `Windows` are retired.
- **The full checks before a PR run locally** (Constitution `v6.0.0`). On an Apple Silicon Mac with full Xcode, pass everything below on the last commit of the PR, and write the commit, the `macOS`, Xcode, and Swift versions, the hardware, and the result of each item into the PR. After a change of documents only, the repository checks are enough.
- Do not run the text recognition tests or the timing tests at the same time as other tests. One after another, as below, is safe. The timing tests must pass on the development Mac, and the MacBook Neo, the daily-use device, finally decides about time and memory limits. List in the PR as unverified what was not checked there.
- GitHub CI must pass as well before a merge. A job that was cancelled because it never received a runner is not a failure; run it again.
- Pre-PR checks:
  ```bash
  swift test --no-parallel -Xswiftc -swift-version -Xswiftc 6
  swift test --no-parallel --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
  swift test --no-parallel --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
  python3 packaging/verify/verify-repo-governance.py
  ```
