---

description: "Actionable TDD-ordered task list for 016-video-media"
---

# Tasks: Native Video Thumbnails & Playback (`016-video-media`)

**Input**: Design documents from `specs/016-video-media/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/video-media-contracts.md`, `quickstart.md`, Constitution `v4.4.0`

**Tests**: **MANDATORY** per Constitution Principle III (Red-Green-Refactor TDD).

---

## Phase 1: Core Video Models, Magic Byte Sniffer & Settings (TDD)

### Tests (Red — Write First)

- [X] T001 [P] Write unit and negative security tests for `VideoMagicByteSniffer` (`isom`/`mp42`/`qt  `/`M4V ` accepted; SVG/HTML/PDF and `heic`/`avif` image brands rejected, `V3`), `DirectoryEnumerator.videoExtensions` separation from `candidateExtensions` (`V4`, `Q3: A`), `ImageEntry.mediaKind` default `.image` (`W3`), and `AppSettings` legacy fallback (`true`/`true`/`true`, `Q2: A`) in `Tests/ImageViewerCoreTests/Domain/VideoMediaModelsTests.swift`

### Implementation (Green)

- [X] T002 Create `MediaKind` (`data-model.md`: `.image`, `.video`), `VideoFormat` (`data-model.md`: `mp4`, `mov`, `m4v`), and `VideoMagicByteSniffer` (`V3`) in `Sources/ImageViewerCore/Domain/VideoMediaModels.swift` (depends on T001)
- [X] T003 Add `mediaKind: MediaKind = .image` (`W3`) to `ImageEntry` in `Sources/ImageViewerCore/Session/ViewerSession.swift` and separate `videoExtensions: Set<String> = ["mp4", "mov", "m4v"]` (`V4`) in `Sources/ImageViewerCore/Session/DirectoryEnumerator.swift` (depends on T002)
- [X] T004 Add backward-compatible `videoAutoplayEnabled`, `videoMutedByDefault`, `videoLoopEnabled` (all default `true`, `Q2: A`, `schemaVersion = 1`) to `Sources/ImageViewerCore/Persistence/SettingsStore.swift` (depends on T001)

---

## Phase 2: User Story 1 — Inline Video Playback, `⌘O` Archive Fix & `Space` Dispatch (Priority: P1) 🎯 MVP

### Tests (Red — Write First)

- [X] T005 [P] [US1] Write flow tests for `openSelectedURL` routing `.zip`/`.cbz` → `openArchive` (`FR-008`, `Q4`), video URL validation, explicit `teardown()` on navigation/modals, and context-sensitive `Space` dispatch (`Q5: A`, `W2`) in `Tests/ImageViewerMacAppTests/VideoMediaFlowTests.swift`

### Implementation (Green)

- [X] T006 [US1] Implement `@MainActor VideoPlayerController` (`AVQueuePlayer` + `AVPlayerLooper` + strict `teardown()` order, `V2`) in `Sources/ImageViewerMacApp/Rendering/VideoPlayerController.swift` and `VideoCanvasView` (`AVPlayerView` + `dismantleNSView` `nsView.player = nil`, `V2`, clean-room `IINA`-inspired inline/floating controls `Q6`) in `Sources/ImageViewerMacApp/Rendering/VideoCanvasView.swift`
- [X] T007 [US1] Wire unified `openSelectedURL` (`FR-008`, fixing `⌘O` archive bug), `openSingleVideo`, context-sensitive `Space` handler (`Q5: A`, `W2`), and `videoController.teardown()` on entry switch/modal/terminate in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (keeping any new `@MainActor` init parameter optional `= nil`, `V5`)

---

## Phase 3: User Story 2 — Video Thumbnails & Play Badge (Priority: P2)

- [X] T008 [US2] Support async `AVAssetImageGenerator.image(at:)` (avoiding `macOS 15`-deprecated `copyCGImage`, `V1`) with `appliesPreferredTrackTransform = true` and `maximumSize = 256×256` inside `Sources/ImageViewerMacApp/Rendering/ThumbnailCoordinator.swift`
- [X] T009 [P] [US2] Add subtle video play badge overlay on `entry.mediaKind == .video` items in `Sources/ImageViewerMacApp/App/ThumbnailStripView.swift` and `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift`

---

## Phase 4: User Story 3 — Settings, `Info.plist.in` & Localization (Priority: P3)

- [X] T010 [P] [US3] Add `videoAutoplayEnabled`, `videoMutedByDefault`, `videoLoopEnabled` toggles in `SettingsView` (`Sources/ImageViewerMacApp/App/ImageViewerApp.swift`), register `public.mpeg-4`, `com.apple.quicktime-movie`, and `com.apple.m4v-video` (`Alternate`) in `packaging/macos/Info.plist.in`, and add synchronized `ko`/`en` keys in `Localizable.strings`

---

## Phase 5: Verification, Governance & Docs

- [X] T011 Run `swift test`, isolated `--scratch-path .build-tsan --sanitize=thread`, and `--scratch-path .build-asan --sanitize=address` (`SC-001`–`SC-005`)
- [X] T012 Run `packaging/macos/package-macos.sh`, `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app`, `launch-check.sh`, `e2e-acceptance-check.py`, `test_verify_repo_governance.py`, and `verify-repo-governance.py`
- [X] T013 Update `docs/CAPABILITIES.md` and `docs/CAPABILITIES.en.md` to record `.mp4`/`.mov`/`.m4v` video playback & thumbnails (`Core`) and keep `.mkv`/`.avi`/`.7z`/`.rar` `Unavailable`
