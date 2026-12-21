# Feature Specification: Out-of-Process Decoder Isolation

**Feature Branch**: `009-xpc-decoder-isolation`

**Created**: 2026-12-21

**Status**: Draft

**Input**: Next security-hardening milestone following `008-core-viewer-ux`: isolate untrusted image parsing and decoding into a separate, least-privilege macOS helper process so parser crashes or memory-safety exploits cannot compromise the main viewer application or user files.

## Clarifications

### Session 2026-12-21

- Q: Which IPC transfer mechanism should deliver decoded image pixels (up to `512 MB`) from the isolated helper back to the main viewer? → A: Use `IOSurface`-backed zero-copy frame transfer paired with compact color-space/metadata IPC messages (Option A).
- Q: What should the default per-request decode timeout be before terminating an unresponsive helper? → A: Single `15 s` default timeout (with immediate cancellation when switching images) (Option A).
- Q: How should the isolated decoder helper process lifecycle be managed? → A: Reusable persistent worker during normal browsing, immediately invalidated and respawned on crash, timeout, malformed response, or fatal error (Option A).
- Q: When a helper crashes or times out on a corrupt/malicious image, should the viewer automatically retry the same file? → A: Zero automatic retries on the same file (fail closed immediately with diagnostic); respawn a fresh helper only when the user selects another image (Option A).
- Q: Which pixel precision policy should `IOSurface` transfers use across the helper boundary? → A: Adaptive precision: `8-bit` for standard sRGB images, and `rgba16Float` / `10-bit` for wide-gamut `Display P3` or high-bit-depth (`>= 10-bit`) images, strictly bounded within `<= 512 MB` (Option A).

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Crash-Resilient Image Viewing (Priority: P1)

As a macOS user opening images from untrusted downloads, email attachments, or network shares, I want malformed or malicious image files to fail inside a disposable isolated helper process so the main viewer window stays open, responsive, and able to switch immediately to the next image without crashing or freezing.

**Why this priority**: In-process image decoding is the highest remaining attack surface documented in Constitution `v4.2.0` (Principle VI/VII). Isolating the parser directly eliminates single-process crash and memory-corruption blast radius.

**Independent Test**: Simulate a helper crash, hang, or unexpected exit while decoding a corrupt fixture; confirm the main viewer recovers automatically with a localized, path-redacted diagnostic message and successfully opens a valid image immediately afterward without restarting the app.

**Acceptance Scenarios**:

1. **Given** the main viewer requests decoding of an untrusted image, **When** the isolated helper encounters a fatal parser error or terminates unexpectedly, **Then** the main viewer window remains alive, displays a localized diagnostic without exposing host paths, and automatically allows opening the next valid image.
2. **Given** a decoding request takes longer than the bounded timeout (e.g., crafted decompression bomb or stalled parser), **When** the timeout elapses, **Then** the main viewer cancels the stalled operation, terminates the unresponsive helper instance cleanly, and stays responsive.
3. **Given** the user navigates rapidly across images in a folder, **When** newer selections supersede older in-flight requests, **Then** stale helper responses are discarded deterministically and never overwrite the currently selected image.

---

### User Story 2 - Least-Privilege Helper Containment (Priority: P1)

As a security-conscious macOS user, I want the image-decoding helper process to operate with strictly fewer privileges than the main viewer—receiving only read-only file access for the specific image being inspected and zero network, persistence, or broad filesystem access—so even a compromised decoder cannot exfiltrate data or modify local files.

**Why this priority**: Process separation without privilege reduction offers limited security value. Containment ensures compromise of the parser cannot pivot to user folders, settings, bookmarks, or external networks.

**Independent Test**: Inspect the packaged helper bundle entitlements and verify that it has sandboxing enabled, zero network access, zero write permissions, zero bookmark persistence, and cannot open arbitrary host paths beyond the explicitly passed read-only file handle.

**Acceptance Scenarios**:

1. **Given** the application bundle is built and verified, **When** helper entitlements and linked libraries are audited, **Then** the helper enforces sandboxing, has no network client capability, has no user-file write capability, has no folder-enumeration authority, and links zero non-system libraries.
2. **Given** the main viewer passes a single authorized image to the helper for decoding, **When** decoding finishes or is cancelled, **Then** the helper receives no persistent access to the parent directory or any sibling files.
3. **Given** the helper encounters a disguised scriptable or document payload (e.g., SVG, PDF, EPS, PS, HTML) or oversized dimensions exceeding resource limits, **When** validation runs, **Then** the request fails closed before rendering with a redacted localized error.

---

### User Story 3 - Seamless Feature Parity & Responsive Performance (Priority: P2)

As an everyday ImageViewer user, I want out-of-process decoding to preserve all existing `008-core-viewer-ux` viewing features—EXIF auto-orientation (`1`–`8`), wide-gamut color accuracy (`Display P3` / `sRGB`), animated image playback, zoom/pan, rotation, Info HUD metadata, and slideshow transitions—with imperceptible latency overhead on Apple Silicon macOS.

**Why this priority**: Security hardening must not degrade everyday viewing quality or break features users rely on.

**Independent Test**: Open reference static, animated, EXIF-rotated (`1`–`8`), and wide-gamut `Display P3` fixtures through the isolated decoder path; confirm identical visual orientation, color accuracy, metadata snapshots, and smooth folder navigation.

**Acceptance Scenarios**:

1. **Given** static, animated, EXIF-rotated (`1`–`8`), and wide-gamut images are viewed, **When** decoding completes via the helper process, **Then** orientation, frame counts, color profiles, and pixel dimensions match the `008` baseline accurately.
2. **Given** a user opens a valid reference image from a local folder, **When** the isolated decode round-trips to the main viewer, **Then** the image renders smoothly without unnecessary extra copies or noticeable frame stutter on Apple Silicon macOS.

---

### User Story 4 - Safe Fallback & Honest Diagnostics in Constrained Environments (Priority: P3)

As a developer or automated CI verifier running in environments where helper connection or XPC launch is unavailable, I want deterministic testability and explicit failure/diagnostic reporting—never silently weakening production security guarantees.

**Why this priority**: Automated verification and clean-Mac troubleshooting require clear distinction between isolated execution, helper failure recovery, and test doubles.

**Independent Test**: Run automated contract tests injecting simulated helper faults (disconnect, invalid payload, oversized transfer, timeout) and verify fail-closed recovery, path redaction, and accurate localized diagnostics in both Korean and English.

**Acceptance Scenarios**:

1. **Given** helper connection fails or returns malformed data, **When** the viewer handles the failure, **Then** it fails closed with a clear localized Korean/English diagnostic (never silently falling back to insecure unrestricted in-process parsing in production builds).
2. **Given** an automated test suite exercises the decoder boundary, **When** fault scenarios are injected, **Then** recovery state transitions, cancellation tokens, and resource limits are verified deterministically without crashing or leaking resources.

---

### Edge Cases

- **Helper crash loop / repeated hostile files**: A file that triggers a helper crash or timeout MUST NOT be automatically retried (`0` retries on the same file; fail closed immediately with a redacted diagnostic). Selecting another image respawns a fresh helper cleanly without leaving orphaned zombie processes or exhausting system resources.
- **Oversized decoded frame transfer**: A crafted image whose compressed file size is small but decoded pixel buffer exceeds the `150 MP` / `512 MB` ceiling must be rejected inside the helper before allocating or transferring oversized buffers back to the main app.
- **Caller-scoped temporary revocation / stale file handle**: If a file is moved, deleted, or loses read permission mid-decode (especially on removable or network SMB/NAS folders), the helper and main app must fail closed with a safe redacted diagnostic.
- **Animated images (GIF/APNG/WebP/HEICS)**: Frame decoding and timing extraction must respect the `512 MB` stream cap and `0.1 s` safe delay fallback across the process boundary without leaking memory or stalling the UI.
- **Embedded ICC / Display P3 preservation**: Pixel data transferred from the helper to the main viewer must preserve color profile metadata so wide-gamut displays remain accurate and untagged RGB images still avoid P3 oversaturation.
- **Malformed IPC response / mismatched request ID**: Any response that fails schema/bounds validation or carries a superseded generation identifier must be dropped safely.
- **Path redaction across process boundaries**: Error strings, diagnostics, and logs returned from the helper must never include raw host directory paths, usernames, or control characters (`CR`/`LF`/ANSI).
- **Local ad-hoc signing vs distributed signing**: Embedded helper launch, sandboxing, and peer code-signing requirement checks (`Developer ID` Team ID vs local `ad-hoc` builds lacking a Team ID) MUST NOT use `#if DEBUG` security bypasses (Constitution Principle IV); any ad-hoc signing verification limitation must be explicitly documented and disclosed per Constitution Principle VI.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The application MUST isolate untrusted image metadata inspection and pixel decoding into a separate, embedded macOS helper process communicating with the main viewer over a strictly typed, bounded local IPC boundary using `IOSurface`-backed zero-copy frame transfer paired with compact metadata/error messages.
- **FR-002**: The helper process MUST run in its own **standalone** least-privilege sandbox (`app-sandbox = true` **only**, **without** `com.apple.security.inherit`, which would inherit parent `user-selected.read-only` / `bookmarks.app-scope` rights): zero network access, zero file write access, zero persistent bookmark storage, zero directory enumeration authority, and read access limited solely to the specific read-only file handle passed for each request.
- **FR-003**: The main viewer MUST treat every helper response as untrusted input—validating request/generation identity, pixel dimensions, byte counts, color-space metadata, frame counts, and error codes against `ResourceLimits` (`150 MP` default / `1000 MP` hard max, `512 MB` cap) **and** cross-checking actual `IOSurface` kernel properties (`IOSurfaceGetWidth`, `IOSurfaceGetHeight`, `IOSurfaceGetAllocSize <= 512 MB`, and allowlisted `IOSurfaceGetPixelFormat` values) before creating any texture or rendering frames.
- **FR-004**: If the helper process crashes, terminates unexpectedly, returns malformed data, or exceeds the bounded per-request timeout (`15 s` default, cancelled immediately on image switch), the main viewer MUST immediately invalidate/discard that helper instance, remain responsive, surface a safe path-redacted Korean/English diagnostic, and transparently respawn a fresh helper process on the next valid image selection (reusing a healthy worker during normal browsing).
- **FR-005**: The helper MUST enforce the existing concrete leaf-UTI format allowlist, header-signature validation, cache-disabled decoding, and overflow-safe dimension math before decoding any frame.
- **FR-006**: The isolated decoding pipeline MUST preserve full functional parity with `008-core-viewer-ux`, including EXIF auto-orientation (`1`–`8` with `.up` fallback), wide-gamut color-profile preservation (`Display P3` / `sRGB` carried explicitly as canonical color-space identifier or bounded ICC profile `<= 1 MB` alongside the raw `IOSurface`), adaptive `IOSurface` pixel precision (`8-bit` `4 B/px` for standard sRGB; packed `10-bit` `bgr10a2Unorm` `4 B/px` as default for wide-gamut `Display P3` or `>= 10-bit` sources; `rgba16Float` `8 B/px` only when total allocation fits `<= 512 MB`, i.e., `<= ~67 MP`; fail closed if exceeding `512 MB`), animated frame playback timing, sanitized Info HUD metadata, and Metal/fallback canvas rendering (zero-CPU-copy `IOSurface` IPC handoff followed by GPU-side mipmap generation + anisotropic/Lanczos filtering).
- **FR-007**: Production builds MUST NOT silently fall back to unrestricted in-process decoding when the isolated helper fails or rejects a payload; any failure must fail closed with a clear diagnostic.
- **FR-008**: All IPC error payloads, diagnostic strings, and logs MUST redact full host paths, usernames, and control characters (`CR`/`LF`/ANSI) and remain localized in both Korean and English with 100% key parity.
- **FR-009**: Packaging and verification scripts MUST bundle, codesign (Hardened Runtime + least-privilege entitlements), and verify the embedded helper executable alongside the main app, confirming Apple Silicon (`arm64`) `macOS 15.0+` targeting and zero non-system dynamic libraries.
- **FR-010**: All new code and boundaries MUST maintain zero external Swift package dependencies, strict Swift 6 concurrency safety, TDD (Red-Green-Refactor) with Swift Testing, and passing isolated `TSan` and `ASan` verification runs.

### Key Entities

- **DecodeRequest**: Immutable, bounded request handed from the main viewer to the helper containing a generation identifier, authorized read-only file handle, requested frame index, and effective resource limits.
- **DecodeResult**: Validated response carrying either bounded `IOSurface`-backed pixel data (adaptive `8-bit` / `10-bit` / `rgba16Float`) plus sanitized image metadata (dimensions, concrete format, frame count, duration, EXIF orientation, canonical color-space identifier or bounded ICC data `<= 1 MB`) or a structured, redacted failure code.
- **HelperHealthState**: State tracking whether the isolated helper is idle, decoding, recovering from crash/timeout, or unavailable, preventing runaway restart loops.
- **DecoderBoundaryMetrics**: Non-PII operational measurements (round-trip duration, frame transfer size, timeout/crash recovery counts) used for verification and responsiveness checks.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 100% of simulated helper crash, disconnect, malformed-response, and timeout test scenarios leave the main viewer alive, show a redacted localized diagnostic, and succeed immediately on the subsequent valid image request.
- **SC-002**: Bundle audit confirms the embedded helper is strictly sandboxed, lacks network and write entitlements, passes strict code signing, targets `arm64` `macOS 15.0+`, and links 0 non-system dynamic libraries.
- **SC-003**: 100% of `008` image-decoding parity checks (EXIF `1`–`8`, wide-gamut `Display P3` / untagged `sRGB`, disguised scriptable payload rejection, animated frame fallback timing, and `<= 512 MB` caps) pass identically through the isolated boundary.
- **SC-004**: Rapid folder navigation discards 100% of superseded out-of-order helper responses without displaying stale frames or leaking helper processes.
- **SC-005**: `swift test`, isolated `TSan`/`ASan` runs, packaging verification, Launch Services E2E launch check, and bilingual governance checks pass cleanly with 0 external Swift packages and 100% `ko`/`en` key parity.

## Assumptions

- Built on top of `008-core-viewer-ux` (Constitution `v4.2.0`; **no constitution amendment required** because `009` strengthens Principle VII read-only Zero Trust isolation).
- Target platform remains Apple Silicon (`arm64`) `macOS 15 (Sequoia)+`; `iOS` remains lower priority / pending verification.
- The local machine environment is Command Line Tools only (no full Xcode / `xcodebuild`), so packaging and verification scripts must support building, embedding, signing, and verifying the helper bundle cleanly using SwiftPM + macOS CLI tools (and GitHub Actions `macos-15`/`macos-26`).
- Deferred user-feedback backlog items remain out of scope for `009`: trash deletion + Del dialog arrow keys (`U7`/`U10b` — requires Constitution `v4.2.0`), `.zip`/`7z` archives (`U1`/`U10a`), and persistent bottom thumbnail strip (`U8`).
