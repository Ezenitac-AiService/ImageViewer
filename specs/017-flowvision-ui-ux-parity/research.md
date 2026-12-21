# Research: Clean-Room Gallery UI/UX Parity & Virtual Archive Containers (`017`)

**Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md) | **Plan**: [plan.md](./plan.md)

Evidence legend (Principle V):

- **[CODE]** observed directly in this repository at `main` @ `d6aa3f0` (file:line).
- **[SDK]** verified in the local macOS SDK headers / `.swiftinterface`
  (`/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk`, Swift `6.4.4`, host `macOS 27.3` arm64).
- **[MEASURED]** measured on this host during planning (command recorded).
- **[DOC]** official Apple documentation reference, **not re-fetched this session** (inference to be
  re-confirmed in implementation review).
- **[INFERENCE]** design reasoning without direct measurement; flagged as residual risk.

---

## R1 — Retaining the parent folder's security scope inside an archive (FR-006, SC-001)

- **Finding [CODE]**: `MacViewerModel.openArchive(url:acquireSecurityScope:)` calls
  `releaseActiveSecurityScope()` before indexing (`Sources/ImageViewerMacApp/App/ImageViewerApp.swift:420-425`),
  and `ViewerSession.AccessMode.archive(archiveURL:entryCount:)` stores no parent folder
  (`Sources/ImageViewerCore/Session/ViewerSession.swift:13-17`). Entering an archive from a folder
  today therefore drops the folder scope, which would force re-authorization on exit.
- **Decision**: Introduce a Core `ContainerLocation` (`.folder(URL)` / `.archive(URL, parentFolder: URL)`)
  and keep **one** security-scope lease on the *authorized root* for the whole browsing session.
  Entering/leaving archives or sibling containers below that root never calls
  `stopAccessingSecurityScopedResource()`; the lease is released only when the authorized root changes
  or the window closes. `openArchive` gains a "within authorized root" path that skips
  `releaseActiveSecurityScope()`.
- **Rationale**: One balanced start/stop pair per root is the documented usage model for
  security-scoped URLs **[DOC]** (Apple, *Accessing files from the macOS App Sandbox*). It also
  removes per-jump re-acquisition cost.
- **Alternatives rejected**: (a) Re-acquire the parent scope on exit. That needs the bookmark again,
  fails after ad-hoc invalidation, and contradicts SC-001. (b) Nest a lease per container. It is
  unbalanced on cancellation races, which is a Principle VI risk.

## R2 — Unified container enumeration & sibling qualification (FR-006 Q8, FR-011, Q21)

- **Finding [CODE]**: `SiblingFolderNavigator.adjacentImageFolder` already enforces root-boundary
  delimiter checks, symlink skipping, and natural sort, and qualifies a folder by running
  `DirectoryEnumerator.enumerateImages(recursive: false)`
  (`Sources/ImageViewerCore/Session/SiblingFolderNavigator.swift:11-65`).
  `DirectoryEnumerator` separates `archiveExtensions = ["zip","cbz"]` from media and caps
  recursive depth at 8 (`Sources/ImageViewerCore/Session/DirectoryEnumerator.swift:25-30`). Recursive
  enumeration already excludes archives, which matches Q21.
- **Decision**: Generalize into a pure Core `SiblingContainerNavigator` that returns
  `ContainerLocation` over folders **and** `.zip`/`.cbz` files mixed in
  `NaturalFilenameComparator` order (user's `naturalSortMode`, FR-011). Archive qualification
  goes through a narrow domain protocol `ArchiveQualifying` (`hasSupportedImage(archiveURL) async -> Qualification`).
  - Production uses the existing XPC `indexArchive` call
    (`Sources/ImageViewerCore/IPC/DecoderXPCProtocol.swift:36-42`), which returns
    `ArchiveIndexResult.entries` and `hasEncryptedEntries` (`Sources/ImageViewerCore/Domain/ArchiveModels.swift:49-52`).
  - Encrypted archives qualify (Q8). Corrupt archives produce a `.corrupt` result that is cached for
    the session, so they are never retried.
- **Test strategy (Principle IV)**: Tests implement `ArchiveQualifying` with the real in-process
  `ZipArchiveReader` over real `.zip`/`.cbz` fixtures. This is a contract-faithful implementation
  of an OS/process boundary, not a mock of owned logic. Production never links the in-process path
  (Principle VII "no silent in-process fallback").
- **Alternatives rejected**: Qualify archives by extension only. That violates Q8 (empty or corrupt
  archives would become jump targets).

## R3 — Justified row layout algorithm (FR-003 Q24, SC-002)

- **Finding [CODE]**: Waterfall uses a pure `MasonryColumnDistributor` and gets aspect ratios
  only from already-decoded thumbnails (`ThumbnailBrowserView.swift:62-68`), defaulting to `1.0`.
- **Decision**: Use a pure `JustifiedRowLayout.rows(aspectRatios:containerWidth:targetHeight:spacing:)`
  with a **greedy linear partition**:
  - Accumulate items until the row's natural width at `targetHeight` reaches the container width,
    then scale the row height to fill exactly. The scale is clamped to `[0.7, 1.3] × targetHeight` (Q24).
  - The last incomplete row keeps `targetHeight` and stays flush left.
  - A single item too wide even at `0.7×` gets its own row, scaled to fit the width.
  - Output is per-row frames. The view renders rows in a `LazyVStack` (virtualized, as with `013`).
- **Aspect ratio source**: Containers use a fixed `1.0`. Media starts at `1.0` and switches to the
  real ratio when the thumbnail or metadata arrives. Relayout is coalesced to at most one pass per
  `100 ms` and keeps the selected item's row anchored (`ScrollPosition`,
  `macOS 15.0+` **[SDK]**: `SwiftUI.swiftinterface:21231`).
- **Complexity**: O(n) per width change. 10,000 items is a pure-math loop and is benchmarked in
  `ImageViewerPerfTests` with `ContinuousClock`.
- **Alternatives rejected**: An optimal (Knuth–Plass-style DP) partition. It costs O(n²) worst case
  and produces visually marginal gains. `SwiftUI.Layout` custom layout was rejected because it
  forces eager measurement of all subviews, against `013` `P1` (no eager layout passes).

## R4 — Thumbnail pixel size vs. new `100–360 pt` slider (FR-003)

- **Finding [CODE]**: `ThumbnailCacheKey.maxPixelSizeAllowed = 256` and
  `defaultPixelSize = 160` (`Sources/ImageViewerCore/Domain/ThumbnailStrip.swift:3-14`). The cache
  is hard-capped at `64` entries / `16 MB` (`ThumbnailStrip.swift:73-74`). At `360 pt × 2×` Retina a
  card needs about `720 px`, so the current cap would render blurry cards. One `720²` BGRA thumbnail
  is about `2 MB`, so only about 8 would fit in the cache.
- **Decision**:
  - Request thumbnails in **bucketed sizes** `{160, 320, 512, 768}` px, chosen as the smallest bucket
    `>= cardSize × backingScaleFactor`, so cache keys stay finite.
  - Raise `maxPixelSizeAllowed` to `768`.
  - Raise the browser thumbnail cache to `512` entries / `96 MB`. The strip keeps its own small cache.
  - The XPC per-request output cap stays enforced (`maxOutputBytes`).
- **Rationale**: 96 MB stays far below the constitution's `512 MB` stream cap and the `<= 470 MB`
  aspirational RAM target **[INFERENCE]**. The total budget must be measured in the release harness.
- **Alternatives rejected**: Request the exact pixel size per slider tick. That gives unbounded
  cache-key churn and re-decodes while dragging.

## R5 — Asynchronous scans, cancellation, and the `<= 1 s` first screen (Q14, SC-006)

- **Finding [CODE]**: Existing patterns are the `generation` counters (`ViewerSession.swift:159-175`)
  and the `ThumbnailCoordinator` caps `maxConcurrentVisible = 2` and `maxConcurrentPrefetch = 1`
  (`ThumbnailStrip.swift:44-47`).
- **Decision**:
  - First screen: enumerate direct children once with `contentsOfDirectory` plus resource keys
    `isSymbolicLink`, `isDirectory`, `isRegularFile`, `fileSize`, `contentModificationDate`,
    `tagNames`, all in one call.
  - Then fill these in a `@MainActor`-published, generation-stamped
    `ContainerScanCoordinator`: media counts, folder collages (first 4 direct images, Q12), archive
    covers and qualification (XPC, concurrency `2`), and EXIF capture dates (XPC, concurrency `2`).
  - Every result carries the container generation. Results whose generation no longer matches are
    discarded ("zero late writes", SC-006).
- **Rationale**: A single directory listing with prefetched resource keys avoids per-file `stat`
  calls **[DOC]** (`FileManager.contentsOfDirectory(at:includingPropertiesForKeys:options:)`
  prefetching).
- **Risk**: SMB and network volumes are slow. The existing `ThumbnailPrefetchPolicy.shouldPrefetch(isLocalVolume:)`
  stays the gate for *idle* prefetch. Visible-card work still runs. Must be disclosed per Principle VI.

## R6 — `⌘F` filtering `<= 100 ms` on `1,000+` entries (FR-008, Q7, Q20, SC-003)

- **Decision**: Use a pure Core `BrowserFilter`.
  - Store a pre-folded search key per item (`folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)`),
    computed once at enumeration.
  - Run a substring test per keystroke.
  - Apply tag and media-kind predicates to media only. Containers match on name only (Q20).
  - Debounce input by `50 ms` on the main actor.
  - Benchmark `10,000` entries in `ImageViewerPerfTests` (`ContinuousClock`). The target is
    `<= 100 ms` end to end, including the published-array swap.
- **Finding [CODE]**: Tag filtering already exists as `TagFilterState.matches(entryTags:)` with an
  untagged option (`Sources/ImageViewerCore/Domain/FileOrganizationModels.swift:100-121`). This is reused
  unchanged.
- **Alternatives rejected**: `localizedStandardContains` per comparison. It is locale-aware but
  re-folds on every call. It is kept only as the display-order comparator, never in the hot loop.

## R7 — Sort keys and EXIF capture date (FR-002 Q11/Q22/Q27)

- **Finding [CODE]**: The XPC metadata model carries `exifOrientation` but **no capture date**
  (`Sources/ImageViewerCore/IPC/DecoderIPCModels.swift:77-113`).
  Finder tags are read via `.tagNamesKey` behind `FinderTagOperating`
  (`Sources/ImageViewerMacApp/Platform/FileOrganizationService.swift:13-16,133`).
  `FinderColorTag` order is red…gray (`FileOrganizationModels.swift:4-11`), which matches Q27.
- **Decision**:
  - Add an optional `captureDate: Date?` to the XPC metadata payload. The XPC helper reads it from
    `kCGImagePropertyExifDateTimeOriginal` **[SDK]** (`CGImageProperties.h:495`) and parses it with a
    fixed-format `"yyyy:MM:dd HH:mm:ss"` POSIX formatter. Invalid or out-of-range values become `nil`
    (Zero Trust).
  - Date Modified, File Size, and Tags come from the R5 single listing.
  - EXIF sort follows Q22: show Date Modified order first, re-sort exactly once when complete, and
    keep a session-only in-memory date cache.
- **Rationale**: Parsing EXIF in-process would bypass the XPC isolation that Principle VII mandates
  for untrusted file contents.

## R8 — Unified toolbar implementation & narrow-width collapse (FR-002 Q23)

- **Decision**: Build a SwiftUI custom top bar inside the existing window chrome, not `NSToolbar`.
  - Collapse levels are expressed with `ViewThatFits` (`macOS 13.0+` **[SDK]**,
    `SwiftUI.swiftinterface:31645`) in the Q23 priority order.
  - The fullscreen auto-hide reuses the existing `12 pt` hover zone.
- **Rationale**: Q23 needs a *deterministic* collapse order and `NSHostingView` bound tests at
  `640/1280 pt` (Principle III). The system toolbar overflow (`»`) ordering cannot be asserted
  headlessly. This is the same reason Q23 option C was rejected.

## R9 — Keyboard routing and focus guards (FR-005, FR-006 Q13/Q18, FR-012 Q19)

- **Finding [CODE]**:
  - Menu commands with `.keyboardShortcut` handle `←`/`→`, `⌥←`/`⌥→`, and `⌘G` today
    (`ImageViewerApp.swift:1286-1343`).
  - Overlays use `.onKeyPress` (`ArchivePasswordOverlay.swift:80`, `TrashConfirmationOverlay.swift:110-134`).
  - Mouse side buttons 3/4 call `navigateSiblingFolder` (`ImageViewerApp.swift:1158-1168`).
  - `⌘[`, `⌘]`, `⌘↑`, `↑`/`↓`, `A`/`D` are currently unbound (grep, no matches).
- **Decision**:
  - All new bindings go through one pure Core `ShortcutGate.allows(_:context:)`. Inputs: modal
    flags (Trash, Password, Rename), text-field focus, access mode (single-file), and view mode.
    Output: allow/deny. This gives one table-driven test.
  - Menu-addressable commands (`⌘↑`, `⌘[`, `⌘]`) stay `CommandMenu` items.
  - Unmodified letter and arrow keys (`A`, `D`, `↑`, `↓`) use `.onKeyPress` on the browser and canvas
    focus targets, so text fields keep native behavior.
  - The side-button monitor consults `mouseSideButtonAction` (Q18).

## R10 — Two-press boundary advance timing (FR-005 Q17)

- **Decision**: Use a pure `BoundaryAdvanceArbiter` state machine (`idle → armed(direction, deadline) → advanced/disarmed`).
  - The clock is injected through a narrow `MonotonicClock` protocol backed by `ContinuousClock`
    in production. Principle IV explicitly allows clocks behind domain protocols.
  - Tests drive real time values through a test clock implementation.
- **Announcement**: `NSAccessibility.post(element:notification:userInfo:)` with
  `.announcementRequested` (`NSAccessibilityAnnouncementRequestedNotification`, `macOS 10.7+` **[SDK]**,
  `NSAccessibilityConstants.h:494`). This is the AppKit path. A SwiftUI `AccessibilityNotification`
  symbol was not found in the local SDK interface, so the AppKit API is used.

## R11 — Fullscreen cursor auto-hide (FR-002)

- **Decision**: In fullscreen only, a `2 s` idle timer calls `NSCursor.setHiddenUntilMouseMoves(true)`
  (**[SDK]** `NSCursor.h:46`). The system unhides the cursor on movement. The timer is suspended
  while any modal or text field is active.

## R12 — Favorites bookmark size vs. the `64 KB` settings cap (Q5, Q26)

- **Measurement [MEASURED]**: A non-sandboxed CLI on this host ran
  `URL.bookmarkData(options: .withSecurityScope)`:
  - A deep scratch path produced `888 B` (base64 `1,184 B`).
  - `~/Pictures` produced `664 B` (base64 `888 B`).
  - Command: `swiftc bm.swift && ./bmtool <path>` in the session scratchpad.
  - Twenty favorites at about `1.2 KB` total about `24 KB`. The current `AppSettings` payload is under
    `1 KB` plus `lastFolderBookmarkData`.
- **Decision**:
  - Reject any single bookmark larger than `4 KB`.
  - Before `SettingsStore.save`, compute the encoded size. If adding a favorite would exceed
    `64 KB`, refuse with a localized notice. `SettingsStore` already throws above `maxBytes`
    (`SettingsStore.swift:122`), and the UI must pre-check rather than surface a raw error.
- **Residual risk [INFERENCE]**: Bookmarks created *inside the App Sandbox* (app-scoped) were not
  measured here and may be larger. Re-measure in the packaged `.app` during implementation and
  disclose per Principle VI. The ad-hoc rebuild invalidation is handled by Q9.

## R13 — Lazy sidebar folder tree (FR-007)

- **Decision**: Use a `List` with `DisclosureGroup` rows whose children load on first expansion.
  - The loader is the R5 single-listing call, filtered to non-symlink directories plus `.zip`/`.cbz`
    leaves, in natural order.
  - Expansion state is in memory only.
  - The tree root is the authorized root. Nothing above it is ever listed (CWE-22).
  - No tree in single-file mode (Q25).

## R14 — Backward-compatible `AppSettings` growth (FR-010)

- **Finding [CODE]**: `AppSettings` decodes with `decodeIfPresent` and defaults
  (`SettingsStore.swift:112`), and the schema stays `1`.
- **Decision**: Add all new fields (data-model §6) with `decodeIfPresent ?? default`. Unknown enum
  raw values fall back to defaults. This includes `containerBoundaryBehavior`,
  `browserSortKey`, and `mouseSideButtonAction`. `naturalSortMode` key and default are untouched
  (FR-011). Old files round-trip unchanged except for the added keys.

## Residual risks to disclose (Principle VI)

1. Sandboxed bookmark sizes are not yet measured (R12).
2. Network/SMB volumes may miss the `<= 1 s` first-screen target. SC-006 is measured on local SSD only.
3. VoiceOver announcement timing and actual `NSCursor` hiding cannot be asserted headlessly (TCC).
   These are manual clean-Mac checks.
4. Justified relayout when real aspect ratios arrive may visibly shift rows below the viewport.
   Anchoring is tested, but perceived smoothness is a manual check.
