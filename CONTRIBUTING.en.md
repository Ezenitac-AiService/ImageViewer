**언어 / Language**: [한국어](CONTRIBUTING.md) | **[English](CONTRIBUTING.en.md)**

# Contributing

- Code, tests, doc comments, and Spec-Kit artifacts (`.agents/`, `.specify/`, `specs/`) are written in English.
- User-facing replies, Git commit messages, and default root docs are Korean, paired with synchronized `*.en.md` files.
- **TDD mandatory**: Write failing tests first before minimal implementation (zero external Swift packages in milestone 1).
- **Active target**: Apple Silicon `arm64` **`macOS 26+`** (CI: `macos-26`). `macOS 15 Sequoia` and earlier are not supported (Constitution `v5.0.0`). `Linux`, `Android`, Intel `x86_64`, and `Windows` are retired.
- **The full checks before a PR run locally** (Constitution `v6.0.0`). On an Apple Silicon Mac with full Xcode, pass the command below on the last commit of the PR, and paste the record that it prints (commit, versions, hardware, the result of each part, and the measured values) into the PR. It does not start with uncommitted changes. After a change of documents only, the repository checks are enough.
  ```bash
  python3 packaging/verify/local-check.py            # the full checks
  python3 packaging/verify/verify-repo-governance.py # the repository checks only
  ```
- Other work affects the text recognition tests and the timing tests, so do nothing else that is heavy on the Mac during the checks. The timing tests must pass on the development Mac, and the MacBook Neo, the daily-use device, finally decides about time and memory limits. List in the PR as unverified what was not checked there.
- **What GitHub CI checks**: Each commit of a PR once: the build, the functional tests, packaging, the launch of the app, and the repository checks. On `main` also TSan and ASan, and a release draft is created only after the commit of the tag has passed TSan and ASan. Timing tests do not run on GitHub.
- GitHub CI must pass as well before a merge. A job that was cancelled because it never received a runner is not a failure; run it again.
