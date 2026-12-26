# ImageViewer Constitution

The key words `MUST`, `MUST NOT`, `REQUIRED`, `SHALL`, `SHALL NOT`, `SHOULD`, `SHOULD NOT`,
`RECOMMENDED`, `MAY`, and `OPTIONAL` in this document are to be interpreted as described in
RFC 2119 and RFC 8174 when written in ALL CAPS.

## Core Principles

### I. Korean Communication, Commit & GitHub Documentation Policy

All user-facing questions, clarification prompts, answers, status summaries, review reports,
and Git commit messages MUST be written in Korean. In addition, all public-facing GitHub
repository documents (`README.md`, `CONTRIBUTING.md`, `SECURITY.md`, `CHANGELOG.md`,
`THIRD_PARTY_NOTICES.md`, and `NOTICE`) MUST be authored in **Korean as the default landing
page (`*.md`)**, paired with a synchronized **English counterpart (`*.en.md`)** (`README.en.md`,
`CONTRIBUTING.en.md`, `SECURITY.en.md`, `CHANGELOG.en.md`, `THIRD_PARTY_NOTICES.en.md`, and
`NOTICE.en.md`).

- **Bidirectional Language Switching & Issue Templates**: Every root GitHub document (`*.md`)
  and its English counterpart (`*.en.md`) MUST include a top-level bidirectional language
  switcher link (`**언어 / Language**: **[한국어](...)** | [English](*.en.md)`), and
  `.github/ISSUE_TEMPLATE/` forms MUST provide bilingual (`한국어 / English`) labels and prompts.
- **Exclusion of Internal Agent & Spec Directories**: Internal agent, governance, and
  specification directories (`.agents/`, `.specify/`, and `specs/`) are explicitly excluded
  from Korean document pairing and remain governed by Principle II (English).
- **Compliance Check**: Every user-facing message and Git commit message is written in Korean,
  and any update to a root GitHub document updates both the Korean default (`*.md`) and English
  counterpart (`*.en.md`) in lockstep with working cross-links.

### II. English-First Reasoning, Specs & Code Implementation

Internal reasoning, technical analysis, architectural design thought, Spec-Kit artifacts under
`.agents/`, `.specify/`, and `specs/`, and all new or modified code implementation MUST default
to English. All Swift package names, targets, modules, structs, classes, actors, enums,
protocols, functions, parameters, locals, test names, DocC/documentation comments (`///`), and
inline implementation comments MUST be written in English.

- **Localization & Documentation Boundary**: Root GitHub-facing documents follow Principle I's
  Korean-default (`*.md`) + English-counterpart (`*.en.md`) policy; user-facing UI strings,
  localized error messages, and string catalogs MUST preserve complete Korean (`ko`) and
  English (`en`) localization. Every new control, indicator, and transient notice MUST also
  expose its localized text to VoiceOver.
- **Compliance Check**: Diffs across source packages, app targets, packaging scripts, and
  Spec-Kit directories (`.agents/`, `.specify/`, `specs/`) contain English identifiers, specs,
  tests, doc comments, and inline comments across all added or modified lines.

### III. Test-Driven Development (NON-NEGOTIABLE)

All new features, bug fixes, and architectural modules MUST follow Classical (Detroit-school)
Test-Driven Development (TDD) using native Swift unit, component, contract, integration,
parameterized property/fuzz, negative security, concurrency/sanitizer, pixel-invariant,
fault-injection, and regression test suites (**Swift Testing** `import Testing` by default;
**`Swift Testing` + `ContinuousClock`** by default for portability on Command Line Tools-only
hosts, with optional **`XCTest`** / `XCTMetric` when running inside full Xcode). This principle explicitly
supersedes any downstream Spec Kit template default marking tests as optional.

- **Red-Green-Refactor**: Contributors MUST write failing unit or integration tests first,
  observe the failure for the expected reason, implement the minimal authentic production
  code required to pass, and refactor only while keeping the entire test suite green.
- **State Over Interaction**: Tests MUST assert observable state, outputs, decoded pixels,
  rendered geometry invariants, sandbox/bookmark fallbacks, and security rejections against
  real fixtures rather than brittle internal call-order expectations.
- **Sanitizer Isolation**: Thread Sanitizer (`--sanitize=thread`) and Address Sanitizer
  (`--sanitize=address`) runs on Apple Silicon `macOS` MUST use isolated `--scratch-path`
  directories (or a clean build between modes) to prevent `swiftpm-xctest-helper` hangs.
- **UI Layout-Bounds Verification**: User-facing SwiftUI panes (such as `Settings`, Info HUD,
  and sidebars) MUST include automated `NSHostingView` checks calling `layoutSubtreeIfNeeded()`
  before reading `fittingSize` to catch horizontal/vertical clipping and missing localized keys
  headlessly without requiring `XCUITest` or TCC permissions. Views that render a changing
  collection MUST also be rendered across its transitions (grow, shrink, and empty at once),
  because a view can crash on a transition while every static state passes.
- **Compliance Check**: Task lists order test tasks prior to implementation tasks, and final
  verification runs the full test suite (including isolated TSan/ASan passes) after the last
  edit of code, tests, or packaging, with zero skipped/disabled tests or weakened assertions.

### IV. Zero Hardcoding, Mocking, or Test-Bypass Logic (NON-NEGOTIABLE)

Hardcoded outputs, mock objects or mocking frameworks substituting for real domain behavior,
stubbed production paths, and conditional compilation or environment bypass logic written
solely to pass tests MUST NOT be introduced anywhere in production targets.

- **Prohibited Practices**: Hardcoded test-matching return values in production code,
  interaction-scripted mocks substituting for owned decoders/caches/settings/state machines,
  `#if DEBUG`, compiler flags, or environment variables inside production code that weaken
  security checks (such as disabling App Sandbox rules, format allowlists, or limits), and
  skipped tests or loosened tolerances added to force a passing test run.
- **Memory/Concurrency Safety & Authentic OS Boundaries**: Core security validation, path
  canonicalization, settings normalization, and state orchestration MUST enforce Swift 6 strict
  concurrency (`-swift-version 6`, `Sendable`, actor isolation, `@MainActor` on UI/AppKit
  bridges), guard APIs newer than the minimum supported `macOS` with explicit `#available` checks to prevent drift from
  newer local toolchains, and avoid unsafe pointer APIs or unreviewed `@unchecked Sendable`
  suppressions. External OS boundaries that cannot execute identically across all headless test
  hosts (modal file panels, Security-Scoped Bookmark persistence, clock/timers, Launch Services
  hooks) MAY sit behind narrow, domain-owned protocols backed by contract-faithful
  implementations.
- **Compliance Check**: Diff inspection confirms zero test-only production behavior flags, zero
  disabled tests, zero unreviewed `@unchecked Sendable` or unsafe pointer bypasses, and
  authentic input-to-output assertions.

### V. Evidence-Based Research & Verification (NON-NEGOTIABLE)

During code review, verification, evaluation, benchmarking, architectural planning, and
root-cause analysis, contributors MUST NOT rely solely on unaided intuition, memory, or
unverified assumptions. Following Evidence-Based Software Engineering (EBSE) discipline,
every technical claim, framework/API choice, OS deployment target, performance benchmark claim,
and evaluation verdict MUST be grounded in evidence actively retrieved via research tools or
direct codebase/runtime inspection.

- **Mandatory Source Hierarchy**: Every architectural decision, Apple framework integration
  (SwiftUI, AppKit, CoreAnimation, `ImageIO`, App Sandbox, Hardened Runtime), OS support /
  security lifecycle policy, CI runner selection, security control, and performance claim MUST cite
  primary evidence from official Apple/GitHub documentation, authoritative benchmarks,
  peer-reviewed guidance, or industry standards.
- **Traceable Reporting**: Research artifacts (`research.md`), design plans (`plan.md`), and
  review evaluations MUST cite exact sources or measured tool outputs and MUST separate
  directly observed facts on the current host OS from inferences or unverified target gaps.
- **Measurements Belong to a Machine**: A recorded measurement MUST name the hardware, `macOS`, and
  toolchain it comes from. When a target device or its toolchain changes, `research.md` and `plan.md`
  of the active feature MUST name the new one, and older numbers MUST be marked with the device they
  come from. A number from the development Mac MUST NOT be cited as proof of a
  limit, and a number from one Mac MUST NOT be reported as measured on another one.
- **Compliance Check**: Every research artifact, plan, and review evaluation lists traceable
  external citations or empirical command outputs backing each technical judgment.

### VI. Skeptical Verification & Fallibility Awareness (NON-NEGOTIABLE)

No implementation, passing test suite, system framework, specification, or AI-generated output
MAY ever be assumed complete, bug-free, or infallible ("nothing is perfect; always question").
Grounded in Edsger W. Dijkstra's falsification principle and reliability engineering ("hope is
not a strategy"), every artifact MUST be treated as a fallible hypothesis subject to
adversarial scrutiny and defense-in-depth safeguards.

- **Reliability & Concurrency Scrutiny**: Contributors MUST actively seek counter-examples
  across async `Task` cancellation races, out-of-order decode completions, ARC retain cycles,
  transient decoding memory spikes (`autoreleasepool`), `CALayer`/`CAMetalLayer` cleanup,
  bounded-cache eviction edges, high-DPI Retina scaling, App Sandbox single-file vs. folder
  access, Security-Scoped Bookmark staleness/ad-hoc invalidation, and `ImageIO` frame-timing
  quirks (`WebP`, `public.heics`, `AVIF`) rather than validating happy paths alone.
- **Defense in Depth & Fail-Safe Defaults**: Critical invariants (cancellation versioning,
  pixel/memory budgets, atomic settings recovery, bounded caches, graceful shutdown) MUST
  enforce fail-safe defaults and independent guards instead of assuming upstream callers or
  system frameworks behave safely.
- **No False Confidence from Green Runs**: Passing tests on a single local host or simulator
  MUST NOT be cited as proof that packaged release artifacts launch, passing pure core tests
  MUST NOT be cited as proof that sandboxed `.app` bundles work, and headless-CI-blocked
  interactive `AXUIElement`/VoiceOver/`XCUITest` checks (macOS TCC
  `kTCCServiceAccessibility`), physical dual-monitor (landscape + portrait) display checks
  beyond deterministic viewport-geometry unit tests, or unmeasured performance paths MUST be
  disclosed explicitly as pending/unverified.
- **Packaged-App Check Before Merge**: A change to user-visible input, file operations, or the
  XPC boundary MUST be exercised in the packaged, sandboxed `.app` on disposable fixtures before
  it merges. Any step that could not be exercised MUST be listed as unverified in the pull
  request.
- **Compliance Check**: Specifications, plans, and reviews document explicit failure-mode
  analyses, negative/boundary test coverage, and residual risks (including Trash restoration
  restrictions under App Sandbox and network/SMB volume limitations).

### VII. Zero Trust Security & Untrusted Input Stance (NON-NEGOTIABLE)

Contributors MUST NEVER assume users are rational, benign, or operating within normal usage
patterns; the first principle of security is Zero Trust ("never trust, always verify" and
"assume breach", per NIST SP 800-207 and OWASP Input Validation guidance). Every external
input, user action, file, archive, URL, drag-and-drop payload, and OS boundary MUST be treated
as potentially malformed, hostile, or compromised.

- **Never Trust User or File Metadata**: Launch arguments, AppleEvents/Launch Services URLs,
  drag-and-drop payloads, directory entries, image headers/payloads, EXIF/ICC tags, Security-
  Scoped Bookmarks, and persisted settings files MUST be validated as untrusted data. Formats
  MUST be verified via leading binary magic bytes and strict UTI allowlisting before decoding,
  explicitly rejecting scriptable/document payloads (`SVG`, `MVG`, `PDF`, `EPS`, `PS`, `HTML`).
- **Process, Sandbox, Resource, Path & Log Boundaries**:
  - **Least-Privilege App Sandbox & Hardened Runtime**: macOS builds MUST enable
    `com.apple.security.app-sandbox`, `com.apple.security.files.user-selected.read-write`
    (solely to support the explicit user-initiated actions listed under **Reversible File
    Operations** below; permanent unlinking, silent background modification, and writes outside
    user-selected locations remain strictly prohibited), and
    `com.apple.security.files.bookmarks.app-scope`, and MUST omit
    `com.apple.security.network.client` while no network feature ships.
  - **`ImageIO` Defense in Depth**: Apps MUST invoke `CGImageSourceSetAllowableTypes` (natively
    available on `macOS 14.2+` / `iOS 17.2+`) exactly once at earliest startup (or once per test
    process bootstrap) using **concrete leaf UTIs only** (never abstract types such as
    `public.image`), set `kCGImageSourceShouldCache: false`, enforce a compressed input byte cap
    prior to decoding, and use overflow-safe checked dimension/stride arithmetic (CWE-190)
    alongside pre-allocation pixel-count and byte caps (CWE-400 / CWE-409 decompression bombs).
    Bundle metadata and allowed file associations MUST maintain a single source of truth
    (`packaging/macos/Info.plist.in`). Out-of-process XPC decoder helpers MUST run in their own
    **standalone** minimal sandbox (`com.apple.security.app-sandbox = true` only, **never**
    `com.apple.security.inherit`, zero network/write/bookmark entitlements), receive only
    per-request read-only file handles, cross-validate actual `IOSurface` kernel properties
    (`IOSurfaceGetWidth`, `IOSurfaceGetHeight`, `IOSurfaceGetAllocSize <= 512 MB`, allowlisted
    `IOSurfaceGetPixelFormat`) before texture creation, perform zero automatic retries on the
    same crashing/timed-out file, and MUST NOT silently fall back to unrestricted in-process
    parsing in production builds. Metadata taken from file contents (such as EXIF) MUST be parsed
    in the helper and returned as optional, length- and range-bounded, sanitized fields.
  - **Path, Persistence & Diagnostic Safety**: Path canonicalization MUST enforce root-boundary
    delimiter checks and safely reject or skip symlinks (CWE-22). Settings MUST be stored
    atomically as a validated JSON file inside the sandbox container's Application Support
    directory (not `UserDefaults`) enforcing the `64 KB` cap and symlink rejection. Logs and UI
    error prompts MUST redact full host directory paths and strip CR/LF control characters
    (CWE-532 / CWE-117).
- **Reversible File Operations**: The app MAY change user files only through system Trash
  movement, Rename, Move, Copy, creating a folder, and Finder color tag writes, on regular files
  and real folders inside user-selected locations.
  - **No loss**: An operation MUST NOT permanently delete or overwrite user content, follow a
    symlink, or move across volumes. Cleanup of the app's own partial results MUST use the Trash.
  - **All or nothing**: A multi-item Trash, Move, Copy, or grouping MUST either complete or roll
    back every item, including the one in progress. If rollback itself fails, it MUST stop and
    report both errors. Undo MUST restore every item it can and report the rest.
  - **Clear intent**: A file command MUST act only on the items the UI shows as selected, or on
    the current item when nothing is selected. Moving two or more items to the Trash MUST always
    be confirmed. File commands MUST be blocked while a modal overlay is open, and MUST NOT take
    editing keys from a focused text field.
- **Fail Closed & Safe Recovery**: Malformed inputs, spoofed headers, stale or ad-hoc-
  invalidated bookmarks, corrupted/oversized settings (`> 64 KB`), and ambiguous trust checks
  MUST fail closed with safe localized diagnostics or secure finite defaults without crashing.
  In settings, a missing, unreadable, or unknown value MUST become the default, and a readable
  number outside its range MUST clamp to the nearest limit.
- **Honest Outcomes**: The app MUST NOT report content that it found but could not read as absent or
  empty, and MUST NOT guess it. When the shown item or location changes, a result that belongs to the
  earlier one MUST NOT stay visible or usable.
- **Compliance Check**: Every specification, plan, and change touching inputs, files, decoders,
  bookmarks, or persistence documents trust boundaries and includes automated negative security
  tests, including one for input that exists but cannot be read. Every multi-item file operation has
  a test that injects a failure midway and proves that no file is lost, displaced, or left partially
  written.

### VIII. License Compliance, Attribution & Independent Stewardship (NON-NEGOTIABLE)

`Ezenitac-AiService/ImageViewer` operates as an independent, detached fork of
`edith2580/ImageViewer` (`v1.0.6`). Contributors MUST uphold legal copyleft compliance, full
third-party attribution, and courteous upstream boundaries at all times.

- **GPLv3 Continuity & §5 Notices**: The repository root `LICENSE` (`GNU GPLv3`) MUST remain
  intact. Original `edith2580` copyright notices MUST be preserved alongside
  `Ezenitac-AiService` notices and prominent GPLv3 §5(a)/(d) modification and date notices
  (`NOTICE` / `NOTICE.en.md`, `CHANGELOG.md` / `CHANGELOG.en.md`, `README.md` /
  `README.en.md`, and the in-app `About` dialog).
- **Zero-Dependency Default & License Gate**: Milestone 1 of the native Apple-platform
  architecture ships with **zero external Swift package dependencies** (Apple system frameworks
  only), enforced automatically by the governance checks. Any future third-party dependency MUST be compatible
  with `GPL-3.0-only`, pinned, audited before merge, and documented in both
  `THIRD_PARTY_NOTICES.md` and `THIRD_PARTY_NOTICES.en.md`.
- **Detached Identity & Courteous Boundaries**: Bundle identifiers
  (`com.ezenitac.imageviewer`), repository links, and releases MUST target exclusively
  `Ezenitac-AiService/ImageViewer`. Direct `git merge upstream` synchronization is prohibited;
  desired upstream or peer-project ideas (such as `FlowVision`) MUST be studied strictly for
  **features and methodology** and re-implemented **clean-room** (zero verbatim third-party
  source code copied), and
  `README.md` / `.github/ISSUE_TEMPLATE/` MUST courteously route fork issues away from the
  upstream maintainer.
- **Compliance Check**: Audits confirm `GPL-3.0-only` consistency, zero unauthorized external
  dependencies, intact attribution/modification notices, and zero stray upstream endpoints.

## Technical Stack & Architectural Constraints

- **Target Platforms (macOS Native, Apple Silicon `arm64`)**:
  - **Supported (Build & Verification)**: **`macOS` (Apple Silicon `arm64`, `macOS 27.3` or
    later)** on the Macs named under "Target Devices". Every release artifact MUST build AND pass Launch Services / launch verification
    (starts, displays UI window, renders reference image, exits cleanly) before publication; any
    failure blocks publication.
  - **Target Devices**: The app is made for exactly four Macs: the **MacBook Pro 14-inch (M5)**, the
    **MacBook Air (M5)**, the **MacBook Neo (A18 Pro)**, and the **Mac mini (M1)**. Every release is
    checked on two of them, the MacBook Pro and the Mac mini, called the *checked Macs*. Both MUST run
    the newest generally available `macOS` release before a release of the app is verified on them.
    - **Development Mac: MacBook Pro 14-inch** (M5, 32 GB), since 2026-12-24. It shortens builds and
      tests, runs the local full run, and decides whether a function works. It is faster than the
      measuring Mac, so its results do not prove a time or memory limit.
    - **Measuring Mac: Mac mini** (M1, 8 GB memory; [Apple
      specifications](https://support.apple.com/en-us/111894)), since 2026-12-26. It decides whether the
      app is fast and small enough, because it stays in one place, has the oldest chip of the four, and
      has no more memory than any of them.
    - **Daily-use Mac: MacBook Neo** (A18 Pro, 8 GB memory; [Apple
      specifications](https://support.apple.com/en-us/126322)). The app is used most on it, but it is
      often taken along and cannot be counted on for checks. It is checked when it is available, and no
      release waits for it. Without a check its functions are judged by the development Mac and its limits
      by the measuring Mac, which is a conclusion and no measurement. A release that was not checked on it MUST say so, and no result of the Mac
      mini MAY be reported as one of the MacBook Neo. A check that was made there and failed MUST be
      explained and corrected before the release, as on a checked Mac.
    - **MacBook Air** ([M5, 16 GB or more](https://support.apple.com/en-us/126320)): Nothing is checked on
      it. Its functions are judged by the development Mac, which has the same chip, and its time and
      memory limits by the measuring Mac, which has a slower chip and less memory. The Air has no fan, so a long load on it
      stays unverified. A release MUST say that it was not checked on an Air, and no result of another
      Mac MAY be reported as one of the Air.
    - **Every other Mac**: `macOS 27` also runs on [older Apple Silicon
      Macs](https://support.apple.com/en-us/127255), so the app can be installed there. It is not checked
      there, and public documents MUST say so. A function that passed on the development Mac counts as
      working. A fault reported from another Mac is handled only when it also appears on a target device;
      otherwise it is answered and closed. A report about security is the exception: it MUST be judged
      by the code, whatever Mac it comes from, because the target devices run the same code. Code only
      for another Mac MUST NOT be added.
    - A pass on the development Mac does not settle a fault that appears on another target device.
  - **OS Support Policy**: The minimum supported `macOS` is **`macOS 27.3`**, a release of the
    **newest generally available major** that both checked Macs have reached.
    - **Why not `27.0`**: The app opens images from strangers with `ImageIO`, and Apple corrected 31
      vulnerabilities of `ImageIO` in [27.2](https://support.apple.com/en-us/149521) and
      [27.3](https://support.apple.com/en-us/150143). Nobody tests the app on an older release.
    - **When it rises**: Only by a reviewed change with evidence (Principle V): a security fix that
      matters for what the app reads, a needed function, or a new major. It MUST NOT follow every
      update of a Mac, and it names a minor release, not a patch such as `27.3.1`.
    - **New major**: The target moves only after both checked Macs run it and the development Mac
      has the Xcode for it. When Apple no longer supports a checked Mac with the new major, an amendment
      MUST name another one before the target moves. Older majors are deliberately **excluded**, also
      while Apple still updates them (currently `macOS 26 Tahoe` and `macOS 15 Sequoia`), because no checked Mac
      runs them and their different SDKs and toolchains cause failures that say nothing about the
      app in use. A target MUST NEVER be an OS that no longer receives Apple security updates, so
      untrusted image parsing never depends on EOL OS codecs.
    - **Honest range**: Release notes MUST name the Macs and the versions on which the release was
      tested, the minimum, and what users on excluded versions can do: update, or keep the last release that
      supported them. A release between the minimum and the tested one is supported but unverified.
  - **Excluded / Unsupported Platforms**: **`iOS`** (currently unsupported; no active target or CI),
    **`Linux Ubuntu Desktop`**, **`Android`**, **Intel `x86_64` `macOS`**,
    **`macOS 27.2` and earlier**, and **`Windows`** are excluded from active
    code, packaging, CI, and releases. A Linux runner that only checks text or publishes files is a
    tool and does not make Linux a supported platform. Historical implementations remain
    preserved strictly under immutable Git archive tags (`legacy-v1.0.6` for C#/.NET `v1.0.6`;
    `legacy-rust-*` for the retired Rust workspace and Linux assets) and archived specs
    (`specs/001-*`–`specs/006-*`).
- **Language & Project Architecture**: Native **Swift 6+** with strict concurrency
  (`-swift-version 6`, `Sendable`, `@MainActor`), cleanly separating a platform-independent
  **shared Apple-platform core module** (domain models, security guards, resource caps,
  settings, localization keys) from native presentation layers (**SwiftUI** for app shell,
  chrome, settings, and dialogs; **AppKit/CoreAnimation** `CALayer`/`CAMetalLayer` hybrid
  canvas for image/animation rendering to avoid per-frame SwiftUI view invalidation; Apple
  `Metal` / `MetalKit` / `MetalPerformanceShaders` on-demand rendering (`isPaused = true`,
  `enableSetNeedsDisplay = true`, `framebufferOnly = false`, linear-light mipmapping,
  `MPSImageLanczosScale`, adaptive `8-bit` / `bgr10a2Unorm` / `rgba16Float` within `<= 512 MB`,
  preserving embedded ICC / `Display P3`, with safe `CALayer` fallback when Metal/MPS is
  unavailable on headless hosts)).
  Localization resources MUST NOT require third-party compiler tools (preferring plain
  `.lproj/*.strings` so milestone 1 preserves zero external dependencies).
- **Media Decoding Strategy (`ImageIO` Core First, Capability Tiers)**:
  - **Baseline**: Core formats decoded through Apple **`ImageIO`** (`JPEG`, `PNG`/`APNG`, `GIF`,
    `BMP`, `TIFF`, `WebP`, `ICO`, `HEIC`/`HEICS`, `AVIF`, respecting EXIF orientation and ICC/
    wide-gamut color profiles, distinguishing `public.heics` from static `public.heic`, and
    applying safe zero-delta frame-duration fallbacks such as `0.1 s` for animated `WebP`).
  - **Tiers**: Every user-facing format/capability is classified **Core** (verified on shipped
    `macOS 27.3+ arm64`), **Extended** (verified individually), or **Unavailable** in a
    published bilingual capability register. Read-only **`.zip`/`.cbz` archives** are **Core**
    (parsed, decompressed, and decrypted strictly inside `DecoderService.xpc` with zero external
    dependencies). `JXL`, `EXR`, `PSD`, `DDS`, and Radiance `HDR` are **Extended**: `ImageIO` decodes
    them, and the app MUST allow each only when the running system lists its type
    (`CGImageSourceCopyTypeIdentifiers()`). `PCX`, which `ImageIO` does not list, and `.7z`/`.rar`
    archives are **Unavailable**. A format MUST NOT become **Core** without real fixtures,
    hostile-input tests, launch verification, and Korean/English docs.
  - **Auto-Updater**: Retired/`Unavailable` in milestone 1; zero bundled network clients ship.
- **App Sandbox, Signing & Bookmark Persistence**: macOS releases MUST embed least-privilege
  App Sandbox entitlements (`user-selected.read-write` in the main app solely for the
  **Reversible File Operations** of Principle VII; `bookmarks.app-scope`, no `network.client`,
  and strictly read-only `DecoderService.xpc` with zero write/trash entitlements) and
  **Hardened Runtime**. Single-file Finder/Dock launches MUST start in single-file mode
  until explicit user folder consent enables sibling browsing via Security-
  Scoped Bookmarks. Unsigned/ad-hoc builds MUST disclose that bookmarks do not persist
  across ad-hoc rebuilds (CDHash change); persistent cross-update bookmarks require a stable
  Developer ID signing identity.
- **Safety Caps (Mandatory) & Performance Baseline**:
  - **Safety caps, mandatory now**: Every release MUST enforce the `150 MP` default pre-decode
    pixel cap (`10–1000 MP` clamp), `512 MB` stream/animation cap, `<= 8` decoded LRU cache,
    `64 KB` validated JSON settings cap (in Application Support), compressed input file size cap
    prior to `ImageIO`, and `ko`/`en` bilingual localization.
  - **Responsiveness floor & performance targets**: Releases MUST meet the interim responsiveness
    floor (`<= 100 ms` on-screen control response; `<= 1 s` first image in a 10,000-file
    folder). Historical `v1.0.6` figures (`<= 36 ms` windowed, `<= 49 ms` fullscreen
    `2560x1440`, `<= 22 ms` rapid navigation, `<= 16 ms` slideshow, `<= 470 MB` RAM) remain
    aspirational targets and MUST NOT be claimed as met until measured by an automated native
    end-to-end harness on Apple Silicon hardware.
  - **Responsiveness at scale**: The `<= 100 ms` floor applies to folders and selections of up to
    `10,000` items. File operations and per-item metadata reads over a selection MUST run off the
    main actor. Work still running after `1 s` MUST show localized progress, with Cancel unless
    stopping midway would leave files in a mixed state. A budgeted test MUST cover each such
    operation.
- **Default Behavior Stability**: A new input or viewing option MUST default to the existing
  behavior, so users who change no setting see no change.
- **Legacy Reference Boundary**: Historical C#/.NET (`legacy-v1.0.6`) and Rust/Linux
  (`legacy-rust-*`) implementations remain immutable in Git history and tags only and MUST NOT
  remain active on `main` after cutover.

## Development Workflow & Quality Gates

- **Phase 0 Research Gate (`/speckit-plan`)**: Every architectural choice, Apple API/framework,
  deployment target, security control, and performance claim MUST cite verified official
  references or empirical measurements (Principle V).
- **TDD & Task Ordering Gate (`/speckit-tasks`, `/speckit-implement`)**: Test tasks MUST
  precede production implementation tasks per story, enforcing Red-Green-Refactor without
  disabled tests or weakened assertions (Principle III).
- **Traceability & Convergence Gate (`/speckit-converge`, `/speckit-implement`)**: Every behavior
  change, including a fix found during verification, MUST map to a task that names its requirement
  and test. When tasks are added after a verification task was completed, the open tasks MUST end with
  a new full verification task.
- **Re-Analysis Gate (`/speckit-analyze`)**: After a change of the constitution, or of the spec, plan,
  tasks, or design documents of the active feature, the analysis MUST be repeated on the changed
  parts and on what depends on them, before implementation continues and before the change is reported
  as finished. The whole documents are analyzed only for a new feature or when the user asks for it.
  - **End**: The analysis is finished when no finding is left that violates this constitution or blocks
    the implementation. Only the correction of such a finding requires another round. Every other
    finding is corrected without one or becomes a task.
  - Checking a completed task off and recording verification results do not require an analysis. An
    analysis without the scripts of Spec Kit counts in the same way.
- **Anti-Bypass & Concurrency Safety Gate (`/speckit-analyze`, Review)**: All diffs MUST
  confirm zero hardcoding, zero mocking of owned logic, zero `#if DEBUG`/env security bypasses,
  strict Swift 6 concurrency compliance, and authentic assertions (Principle IV).
- **Skeptical & Adversarial Review Gate (`/speckit-analyze`, Review)**: Every design, diff,
  and test suite MUST be challenged for cancellation races, ARC/memory spikes, sandbox/bookmark
  edge cases, `ImageIO` quirks, and residual in-process parsing risk (Principle VI).
- **Zero Trust Security Gate (`/speckit-specify`, `/speckit-plan`, Review)**: All inputs,
  launch URLs, bookmarks, decoders, and settings persistence MUST document trust boundaries,
  enforce least-privilege sandbox entitlements + one-shot `CGImageSourceSetAllowableTypes` +
  resource/path caps, fail closed, and include negative security tests (Principle VII).
- **Apple Silicon Build, Lint & Test Gate**: Build, Swift 6 strict concurrency checks
  (`-swift-version 6`), linting, the full automated test suites, isolated `--scratch-path`
  TSan/ASan sanitizer passes, packaging, and the launch check MUST pass cleanly before a merge. The
  development Mac does this work, and GitHub keeps only the safeguards that a Mac of the author
  cannot give. The checks are divided as follows:
  - **Local full run (merge gate)**: Everything above, including the timing tests and the tests of the
    real text recognition, MUST pass on the development Mac, on the last commit of the pull request.
    - It MUST build from a new copy of the commit without files or results of earlier builds, so that
      a missing file or an old result cannot hide a fault. The packaged app of a passed run MUST be kept with
      the number of its commit, and the checks by hand MUST use this app.
    - The pull request MUST record the commit, the `macOS`, Xcode, and Swift versions, the hardware,
      and the result of each part.
    - A later change of code, tests, or packaging, also one that comes from updating the branch with
      `main`, requires a new run. Workflows and scripts are code. A change of documents only requires
      the governance checks. Documents are texts for readers, such as `*.md` files and issue
      templates, that no build, test of the app, or package uses. The governance checks MAY read them.
    - Parts MAY run side by side only when they do not affect each other's result; every test MUST
      run in every variant, and none MAY be skipped.
  - **Signed-off commit**: The command of the local full run MUST report its result to GitHub as a
    [commit status](https://docs.github.com/en/rest/commits/statuses) of exactly the commit it checked,
    and the merge rules MUST require it. Only this command MAY set it: `success` only after
    every part has passed, and otherwise `failure`. A person or an agent MUST NOT set it in any other way. When only documents changed since a
    signed-off commit, the command MAY sign the newer one after it has compared both itself.
    Everybody with write access [can set such a status](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets),
    so it prevents a mistake and not a fraud; the record in the pull request stays the evidence.
  - **GitHub checks (merge gate)**: The governance checks MUST pass on an official GitHub Linux
    runner, once per pull request commit and on every push to `main`. A failure on `main` MUST be
    fixed or reverted before the next feature merges. Secret scanning and push protection MUST stay
    turned on.
  - **No macOS job on GitHub**: A workflow MUST NOT use a macOS runner, neither for a pull request nor
    for a release. What GitHub runs, runs on Linux. A macOS job MAY come back only by an amendment.
  - **Foreign code**: A self-hosted runner MUST NOT be connected while the repository is public ([GitHub](https://docs.github.com/en/actions/reference/security/secure-use)).
    For the same reason a pull request of somebody else MUST NOT be built or run on a Mac of the
    maintainer before the maintainer has read all of its changes.
  - **Timing tests**: The local full run MUST record each measured value with its limit and the
    attempt that met it, so that a value close to its limit is seen before it fails. They MUST NOT run
    on GitHub, whose virtual machines stall and have no Neural Engine and only a virtual GPU (`019`
    research R12, R16, R17). A wider limit for a virtual machine MUST NOT exist. A wider limit for a sanitizer MAY exist,
    because the tool itself slows the app down, but MUST NOT be cited as proof that the real one is
    met. A missed limit MUST be answered by a faster app, not by a higher limit (Principle IV).
  - **Limits check**: Every time and memory limit of a success criterion MUST be met by the
    packaged app or the timing tests on the measuring Mac before a release, and all tests of the
    normal build MUST pass there, because a slower Mac shows faults of order and time that the
    development Mac hides. A pull request that affects such a limit MUST record this check, or list it
    as unverified.
    - **How it runs**: What needs no person MUST be started from the development Mac over SSH and run
      on the checked Mac itself. A step that needs a person to look, listen, or open a downloaded
      file stays by hand there. The run starts only after the user has said that the Mac is free.
    - **Record**: A result that is kept or cited MUST come from a pushed commit that is checked out in
      a clone on the Mac that is checked, through the check command of that commit, and MUST name that
      Mac. No branch of its own is needed for it.
    - **Trial**: Uncommitted work MAY be tried there only in a folder of its own outside every
      repository. Its result MUST be called a trial and MUST NOT be cited as this check.
    - **Protected folder**: Changes reach a repository on another Mac only through Git. Files
      MUST NOT be copied or synchronized into it, because that can delete work that only exists there.
    - **Access**: Passwords, keys, and addresses of the connection MUST NOT enter the repository.
  - **Missing runner**: A GitHub job that never received a runner is neither a pass nor a failure. It
    MUST be started again and MUST NOT be reported as a defect of the code. A job that ran and failed
    MUST be explained before it is started again.
  - Hosts lacking full Xcode (Command Line Tools only) MAY verify pure core package tests, and
    MUST disclose unverified `.app`/bundle steps. Their runs do not satisfy the local full run.
- **Review & Security Review Gate**:
  - **Order**: Code review and security review of a pull request start as soon as it is pushed. Their
    findings MUST be fixed or answered before the local full run starts, because every fix of code
    requires a new full run.
  - **Security review**: A change of inputs, files, decoders, bookmarks, persistence, entitlements,
    workflows, or packaging MUST be reviewed against Principle VII before the merge, and the pull
    request MUST record the result. Code scanning MAY check workflows and scripts on Linux; it is no
    condition of a merge and does not replace the review. Code scanning of Swift [needs a macOS
    runner](https://docs.github.com/en/code-security/reference/code-scanning/workflow-configuration-options)
    and is not used.
- **Release Path Gate**: A release tag MUST be pushed only for a commit on `main` that the local full
  run has signed off itself and whose GitHub checks have passed. The published file MUST be built
  on the development Mac, from a new copy of the commit of the tag, without files or results of earlier
  builds, and with the Xcode version of the full run of that commit.
  - One command MUST do this. It MUST refuse a tag that does not meet these rules, creates only a
    draft, MAY add the records of the launch verification to this draft, and MUST NOT change a
    published release. A sign-off of a commit that changed only documents is not enough for a tag.
    Only the maintainer publishes.
  - The published file MUST NOT contain a path of the Mac that built it.
  - The release notes MUST say that the file was built on the Mac of the maintainer, and that no
    independent party proves from which commit (`019` research R19).
- **Launch Verification Gate (Release)**: Before any release is published, the packaged
  Apple Silicon (`arm64`) `.app`/`.dmg` MUST pass bundle verification (including `otool -L`
  confirming **zero non-system dynamic libraries** and least-privilege entitlements for both
  the main app and any embedded helper) plus TCC-free Launch Services (`open -a`) +
  `CGWindowListCopyWindowInfo` launch verification (starts, opens fixture safely under App
  Sandbox, displays window, renders image, exits cleanly) on the development Mac and on the measuring Mac;
  any failure blocks publication. Both checks MUST use the file downloaded from the
  draft release, with its checksum compared.
  Release notes MUST disclose interactive clean-Mac acceptance status (`AXUIElement`/VoiceOver/`XCUITest`
  where not automated), signing/notarization status (ad-hoc vs. Developer ID),
  and excluded/retired targets (including `iOS`).
- **Zero-Dependency & License Gate**: The governance checks MUST confirm zero external Swift package dependencies
  in milestone 1 (or enforce pinned `GPL-3.0-only` license/advisory checks for any future
  approved dependency) alongside `THIRD_PARTY_NOTICES.md` / `THIRD_PARTY_NOTICES.en.md` parity
  (Principle VIII).
- **Language & GitHub Documentation Gate**: User-facing Q&A and Git commit messages MUST be
  Korean; root GitHub documents MUST maintain synchronized Korean default (`*.md`) and English
  (`*.en.md`) pages with bidirectional links (Principle I); `.agents/`, `.specify/`, `specs/`,
  and Swift code/tests/doc comments MUST default to English (Principle II).

## Governance

- **Supremacy**: This constitution supersedes all informal habits, template defaults, and
  convenience shortcuts across the `ImageViewer` repository. Any conflict between this
  constitution and a spec, plan, or task list is `CRITICAL` and MUST be resolved by amending
  the downstream artifact rather than diluting a constitutional principle.
- **No Unilateral Waivers**: `NON-NEGOTIABLE` principles (`III`–`VIII`) and language mandates
  (`I`–`II`) admit no unilateral runtime exceptions; relaxing or altering any rule requires a
  formal constitution amendment.
- **Amendment Procedure**: Amendments require an explicit proposal stating the rationale,
  updating `.specify/memory/constitution.md` with a refreshed `Last Amended` ISO date, and
  recording version and section changes in a Sync Impact Report. The report is removed before the
  commit, so the commit message MUST carry the version change and its rationale.
- **Versioning Policy**: Governed by Semantic Versioning (`MAJOR.MINOR.PATCH`):
  - `MAJOR`: Backward-incompatible governance changes, principle removals, or redefinitions.
  - `MINOR`: New principle or section additions, or materially expanded mandatory rules.
  - `PATCH`: Clarifications, wording improvements, typo fixes, or non-semantic refinements.
- **Compliance Review**: Every Spec Kit command (`/speckit-specify`, `/speckit-plan`,
  `/speckit-tasks`, `/speckit-analyze`, `/speckit-implement`) and code review MUST verify
  adherence to Principles I–VIII and record verification evidence explicitly.

**Version**: 8.0.0 | **Ratified**: 2026-11-15 | **Last Amended**: 2026-12-26
