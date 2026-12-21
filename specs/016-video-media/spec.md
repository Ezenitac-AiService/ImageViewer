# Feature Specification: Native Video Thumbnails & Playback

**Feature Branch**: `016-video-media`

**Created**: 2026-12-21

**Status**: Draft

**Input**: Step 5 (final stage) of the approved 5-stage macOS-native roadmap (`main` @ `eac98c2`, Constitution `v4.4.0`). Deliver zero-dependency native video thumbnailing and inline playback alongside images in folders using Apple's built-in media capabilities (`macOS 15+ arm64`), clean-room (no copied third-party code), honoring strict input validation and sandbox safety.

## Clarifications

### Session 2026-12-21

- Q1: Which video extensions should be enabled in `016`? → A: **`.mp4`, `.mov`, `.m4v` only (Option A)** — strict Apple native zero-dependency baseline.
- Q2: What should the default playback behavior be when opening a video? → A: **Muted autoplay with looping enabled (Option A)** — `videoAutoplayEnabled = true`, `videoMutedByDefault = true`, `videoLoopEnabled = true` (configurable in Settings).
- Q3: How should video files inside `.zip`/`.cbz` archives be handled? → A: **Excluded / images only (Option A)** — prevents large streaming/temp-extraction DoS risk inside read-only archives.
- Q4: How should the discovered `⌘O` (`menu.open`) `.zip`/`.cbz` routing bug in `ImageViewerApp.swift` be fixed? → A: **Fix together inside `016-video-media` (Option 2)** — route `.zip`/`.cbz` selections from `⌘O` to `openArchive(url:acquireSecurityScope:)` via a shared helper matching drag-and-drop and Finder Open With.
- Q5: What should the `Space` key do when a video is displayed? → A: **Context-sensitive (Option A)** — toggle **Play/Pause** for videos and keep **Slideshow** toggle for still images.
- Q6: What reference should guide the video playback UX methodology? → A: **Study `https://github.com/iina/iina` strictly for methodology & macOS UX techniques (clean-room, zero code copied)** — adopt auto-hiding/clean controls, aspect-preserving inline/fullscreen viewing, Space play/pause, and immediate player teardown, while staying **100% zero-dependency native Apple `AVFoundation`/`AVKit`** (no `mpv`/`libmpv` bundled).

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Inline Video Playback in Viewer (Priority: P1)

As a macOS user browsing a mixed folder of photos and short videos (e.g., Live-style clips, MP4/MOV/M4V recordings), I want to open and play supported videos inline with standard playback controls without leaving ImageViewer.

**Why this priority**: Completes Step 5 of the roadmap so users can seamlessly step through mixed media folders with arrow keys just like photos.

**Independent Test**: Open a valid local video file inside an authorized folder; confirm playback starts/pauses cleanly, seeking/volume/mute controls work, switching to the next image immediately stops and releases the video player, and unsupported/corrupt files fail closed with a safe localized message.

**Acceptance Scenarios**:

1. **Given** a supported video file is selected in a folder or opened directly, **When** displayed in single-image mode, **Then** the video renders inline with playback controls (play/pause including context-sensitive `Space`, seek timeline, mute/volume) and respects window resizing/fullscreen.
2. **Given** a video is currently playing, **When** the user navigates to the previous/next item, closes the window, or enters Trash/Rename confirmation, **Then** playback pauses and all player resources release immediately with zero lingering audio.
3. **Given** a disguised or corrupted non-video file renamed to `.mp4`/`.mov`, **When** opened, **Then** playback fails closed with a localized diagnostic and zero crash.

---

### User Story 2 - Video Thumbnails in Strip & Browser Views (Priority: P2)

As a macOS user viewing a folder containing both images and videos in the bottom thumbnail strip or grid/waterfall browser, I want video items to display a clear preview frame thumbnail with a subtle play badge so I can distinguish videos from still photos at a glance.

**Why this priority**: Essential for mixed-media folder navigation matching modern macOS gallery viewers (`FlowVision` methodology studied clean-room).

**Independent Test**: Open a folder containing images and videos; confirm video items display generated preview thumbnails with a duration/play indicator inside the `64×64` strip and browser cards, and failed thumbnails fall back gracefully to a safe placeholder icon.

**Acceptance Scenarios**:

1. **Given** a folder contains supported video files, **When** viewed in the thumbnail strip or browser, **Then** each video shows a bounded preview thumbnail and subtle video badge without blocking folder listing.
2. **Given** a video cannot yield a thumbnail frame (corrupt or unsupported codec), **When** requested, **Then** it renders a safe placeholder icon with zero retry storm and zero crash.

---

### User Story 3 - Safe Media Discovery & Playback Preferences (Priority: P3)

As a macOS user, I want clear control over whether video files appear in folder browsing and how playback behaves (autoplay/mute/loop) so I can tailor mixed-media viewing to my workflow.

**Why this priority**: Prevents unexpected loud audio or distraction for users who primarily browse still photos.

**Independent Test**: Toggle video preferences in Settings, verify they persist atomically (`schemaVersion = 1`, legacy JSON falls back safely), and confirm switching media stops audio cleanly.

**Acceptance Scenarios**:

1. **Given** the user toggles autoplay or mute-by-default in Settings, **When** the next video opens or the app restarts, **Then** the saved preference is applied consistently.
2. **Given** a legacy `settings.json` lacks video preference fields, **When** loaded, **Then** safe defaults apply without error.

---

### Edge Cases

- **Supported container/codec boundary**: Only native Apple-supported containers (`.mp4`, `.mov`, `.m4v`) are zero-dependency; formats requiring external decoders (e.g., `.mkv`, `.avi`, `.flv`, `.webm` where unsupported) must remain clearly `Unavailable` unless verified natively.
- **No silent network streaming**: Only local regular file URLs are accepted (never remote HTTP/HLS/RTSP URLs — zero network client entitlement).
- **Symlink & path safety**: Video discovery skips symlinks inside `DirectoryEnumerator` identically to images.
- **Archive boundary**: Video files inside `.zip`/`.cbz` archives are excluded by default (avoiding large streaming/extraction risks; see Q3).
- **Resource & memory safety**: Video thumbnails respect strict size/count bounds in `ThumbnailLRUCache`, and video players release immediately when switching items or closing windows.
- **Bilingual parity**: All new labels, playback settings, badges, and errors maintain 100% Korean and English parity.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: `016` MUST support **`.mp4`, `.mov`, and `.m4v` only** (**Q1: A**), verified strictly via Apple native media APIs with zero external dependencies, keeping `videoExtensions` strictly separate from `candidateExtensions` so `.zip`/`.cbz` archives remain images only (**V4**).
- **FR-002**: Default video playback behavior (**Q2: A**) MUST be **muted autoplay with looping enabled** (`videoAutoplayEnabled = true`, `videoMutedByDefault = true`, `videoLoopEnabled = true`), user-configurable in Settings and persisted atomically in `AppSettings` (`schemaVersion = 1`, legacy JSON defaults to `true`/`true`/`true`).
- **FR-003**: Videos inside `.zip`/`.cbz` archives (**Q3: A**) MUST be **excluded** from archive indexing (read-only archives remain images only, enforced by keeping `videoExtensions` separate from `candidateExtensions`, **V4**).
- **FR-004**: Video files MUST be accepted strictly as local regular file URLs inside authorized scope (no remote streams, no network entitlements, symlinks rejected), verified by scriptable-first magic byte sniffing allowing only video ISO BMFF `ftyp` brands (`isom`, `iso2`, `iso6`, `mp41`, `mp42`, `mmp4`, `avc1`, `qt  `, `M4V `, `M4VH`, `M4VP`, `3gp4`, `3gp5`) (**V3**).
- **FR-005**: Switching away from a video, entering Trash/Rename modals, or closing the app MUST immediately run explicit teardown (`pause()` → `disableLooping()` → `removeAllItems()` → `player = nil`, plus `dismantleNSView` detaching `nsView.player = nil`) so zero audio, retain cycles, or frame callbacks leak (**V2**).
- **FR-006**: Video items MUST display preview thumbnails generated via modern async `image(at:)` (avoiding `macOS 15`-deprecated synchronous `copyCGImage`, **V1**) with play/video badge and safe placeholder fallback without blocking initial folder listing.
- **FR-007**: All new video UI labels, preferences, and diagnostics MUST maintain 100% Korean and English parity, zero external package dependencies, clean-room implementation, backward-compatible `AppSettings` (`schemaVersion = 1`), and optional `= nil` defaults for `@MainActor` initializer parameters (**V5**, Xcode 16.4 SILGen safety).
- **FR-008**: Opening a `.zip`/`.cbz` archive via **`⌘O` (`menu.open`)** MUST route to `openArchive(url:acquireSecurityScope:)` identically to drag-and-drop and Finder Open With (**Q4**).

### Key Entities

- **MediaEntryKind**: Distinguishes `.image` vs `.video` (plus optional duration metadata for video preview badges).
- **VideoPlaybackSettings**: `videoAutoplayEnabled: Bool`, `videoMutedByDefault: Bool`, `videoLoopEnabled: Bool` (defaults set per Q2, persisted in `AppSettings`).

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Users can open and play valid local `.mp4`/`.mov`/`.m4v` files inline with working play/pause, seek, and mute/volume controls and zero lingering audio on navigation.
- **SC-002**: Video preview thumbnails render in the strip and browser with a clear play badge, and corrupt/disguised files fail closed with zero crashes.
- **SC-003**: Zero remote URLs, symlinks, or archive-embedded videos execute unintended playback or bypass sandbox rules.
- **SC-004**: 100% of new strings, settings, and capability docs exist in both Korean and English with zero external dependencies added.
- **SC-005**: All automated tests, isolated `TSan`/`ASan`, bundle/entitlement checks, Launch Services E2E, and governance checks pass cleanly.

## Assumptions

- Built on top of merged `main` @ `eac98c2` (`015-finder-organize-and-tags`, Constitution `v4.4.0`).
- Zero external Swift packages / FFmpeg libraries (Apple system frameworks only).
- Clean-room policy (Constitution Principle VIII) remains strictly enforced: peer projects (`FlowVision`, `IINA`) are studied strictly for **features and UX methodology** (zero verbatim third-party code copied; no external `mpv`/`libmpv` libraries bundled).
- Q1–Q6 are resolved; `016` is ready for `/speckit-plan`.
