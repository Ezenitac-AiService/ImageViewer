# Feature Specification: Read-Only Archive Viewer (`.zip` / `.cbz`)

**Feature Branch**: `012-archive-viewer`

**Created**: 2026-12-21

**Status**: Draft

**Input**: Step 1 of the approved 5-stage macOS-native roadmap derived from user requirements (`U1`/`U10a`) and comparison against `netdcy/FlowVision` (which lacks archive opening). Deliver safe, read-only `.zip` and `.cbz` archive image viewing while keeping Steps 2–5 documented as separate milestones below.

## Clarifications

### Session 2026-12-21

- Q1: Should `.zip`/`.cbz` parsing keep zero external Swift package dependencies? → A: **Yes — Zero external dependencies (Option A)**: minimal in-house ZIP reader + Apple system `zlib`/`Compression` (`STORE` & `DEFLATE`).
- Q2: How should password-protected/encrypted `.zip`/`.cbz` archives be handled? → A: **Support password prompt UI (Option B)** using an in-window modal (`SecureField`, keyboard-accessible), holding the password **strictly in memory for the active archive session only** (never persisted to disk, never logged, cleared on archive close/switch).
- Q3: Where should ZIP indexing and decompression execute? → A: **Inside `DecoderService.xpc` (Option A)** using read-only `FileHandle`s so crafted DEFLATE streams and zip bombs never touch the main app process.
- Q4: Which ZIP container & legacy filename encodings should be supported? → A: **Standard ZIP + ZIP64 headers (Option A)**, with non-UTF-8 filename fallback `UTF-8` → `CP949` → `Shift-JIS` → `Latin-1` (sanitized against control chars & `Zip Slip`).
- Q5: Which encryption schemes should `012` support? → A: **Both `ZipCrypto` (pure Swift) and WinZip `AES-128/192/256` (Apple `CommonCrypto`, zero external packages) (Option A)**, failing closed on wrong passwords or unsupported schemes.
- Q6: How should `.zip`/`.cbz` file associations be registered in `Info.plist.in`? → A: **`Alternate` handler for both `.zip` and `.cbz` (Option A)** so macOS Archive Utility remains default for `.zip` while Finder "Open With", drag-and-drop, and `⌘O` open archives cleanly.
- Q7: How should large archives be read? → A: **Random-access streaming via `FileHandle` seek (Option A)** reading only EOCD + Central Directory on open and seeking to individual entry offsets on demand (`4 GB+` archives stay tiny in RAM).
- Q8: Which natural-sort comparator should order normalized filenames? → A: **Both supported (Option C, Windows default)** — default **`windowsCompatible`** implementing the finalized 5-rule comic-viewer sweet spot: (1) decode (`UTF-8` → `CP949` → `CP932` → `Latin-1`) + fullwidth-to-halfwidth + NFC, (2) split relative path by `/` and compare segment-by-segment (`1권/001.jpg` < `1권_외전/001.jpg`), (3) split leaf filename into base name vs extension (base name first, extension only on tie), (4) ASCII `0-9` tokens only (no `-`/`+` signs, no float `.`, no circled/Roman digits; significant-digit length + ASCII compare preventing overflow; deferred leading-zero tie-break `001 < 01 < 1`), (5) class order **`.` < whitespace/symbols < digits < Latin (case-insensitive) < Hangul (`ko-KR`)** + final Unicode-scalar tie-break for Strict Weak Ordering. Optional **`finderStandard`** (`localizedStandardCompare(_:)`) persisted in Settings (`schemaVersion = 1`, legacy JSON defaults to `windowsCompatible`).

## Roadmap Milestones (Planned Order — Out of Scope for `012`)

- **Step 1 (`012-archive-viewer`, THIS SPEC)**: Read-only `.zip` / `.cbz` archive image viewing.
- **Step 2 (`013-waterfall-and-folder-nav`, Milestone)**: Waterfall (masonry) / grid thumbnail browser, quick previous/next folder navigation (gestures/side buttons/shortcuts), recursive subfolder browsing.
- **Step 3 (`014-hdr-and-extended-formats`, Milestone)**: Enhanced HDR (EDR) presentation and staged promotion of `JXL`, `EXR`, `PSD`, `DDS`, `PCX`.
- **Step 4 (`015-finder-organize-and-tags`, Milestone)**: Finder-style copy/move/rename file management and Finder tag/rating filtering (requires separate constitution scope review beyond Trash-only `read-write`).
- **Step 5 (`016-video-media`, Milestone)**: Video thumbnails and inline video playback for mixed-media folders.
- **Deferred Archive Formats**: `.7z`, `.rar`, `.tar.*` (separate milestone due to licensing/parser complexity).

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Open & Browse `.zip` / `.cbz` Archives Directly (Priority: P1)

As a macOS user reading manga, photo sets, or comics packaged in `.zip` or `.cbz` archives, I want to open an archive directly (via File Open, Finder/Dock launch, or drag-and-drop) and browse its images seamlessly—without manually extracting files to disk first.

**Why this priority**: Directly resolves user feedback `U1`/`U10a` and delivers the primary differentiating feature missing from `FlowVision`.

**Independent Test**: Open a multi-image `.zip` or `.cbz` archive, verify images appear in deterministic natural sort order (e.g., `page2.jpg` before `page10.jpg`), navigate with arrow keys / mouse wheel / slideshow, view EXIF orientation and info HUD, and confirm zero extracted files are written to disk.

**Acceptance Scenarios**:

1. **Given** a valid `.zip` or `.cbz` file containing supported raster images, **When** the user opens or drops it onto the viewer, **Then** the viewer lists only allowed raster image entries in deterministic natural order and immediately displays the first image without writing temporary extracted folders to disk.
2. **Given** an archive is open, **When** the user navigates using arrow keys, wheel navigation, thumbnail clicks, or slideshow, **Then** image decoding cancels superseded requests cleanly and updates the active view smoothly.
3. **Given** an archive contains nested folders (e.g., `vol1/001.png`, `vol1/002.png`), **When** it is opened, **Then** nested image entries are included in natural order while non-image files (`README.txt`, `.DS_Store`, `__MACOSX/`, scriptable files) are safely skipped.

---

### User Story 2 - Thumbnail Strip Integration for Archives (Priority: P1)

As a user browsing a large `.cbz` comic archive, I want the existing bottom thumbnail strip (`010-thumbnail-strip`) to display lazy thumbnails for archive pages and let me jump directly to any page while keeping memory strictly bounded.

**Why this priority**: Makes multi-hundred-page comic archives genuinely pleasant to navigate and reuses the `010` thumbnail architecture.

**Independent Test**: Open a `.cbz` archive with 50+ images, verify thumbnails load lazily (`<= 2` concurrent visible requests), clicking a thumbnail jumps immediately to that page, and cache memory stays strictly bounded (`<= 64` entries / `<= 16 MB`).

**Acceptance Scenarios**:

1. **Given** an archive is open and the thumbnail strip is visible (`alwaysShow` default), **When** the strip renders, **Then** thumbnails load lazily only for visible/nearby pages via the isolated decoder boundary without blocking the first full-size page.
2. **Given** an archive entry is corrupted or disguised (`SVG`/`PDF`/`HTML` renamed `.jpg`), **When** its thumbnail or main view is requested, **Then** it fails closed to a safe placeholder/error without crashing the viewer or the rest of the archive.

---

### User Story 3 - Zero-Trust Archive Safety & Resource Caps (Priority: P1)

As a security-conscious user opening untrusted `.zip`/`.cbz` archives downloaded from the internet, I want the viewer to block zip bombs, path-traversal (`Zip Slip`), excessive entry counts, and disguised non-image payloads automatically—never crashing, freezing, or writing outside the sandbox.

**Why this priority**: Compressed archives dramatically amplify decompression-bomb (`CWE-409`) and traversal (`CWE-22`) attack surfaces compared to plain image files.

**Independent Test**: Open hostile test archives (high-ratio zip bomb, `../evil.png` Zip Slip entry, symlink entry, >10,000 entries, oversized single entry, disguised SVG/HTML entry) and verify every hostile entry or archive is rejected/skipped safely with redacted diagnostics and zero disk writes.

**Acceptance Scenarios**:

1. **Given** an archive contains a zip bomb exceeding compressed/uncompressed/ratio caps, **When** opened or decoded, **Then** parsing stops immediately before allocating excessive memory and shows a clear localized error.
2. **Given** an archive contains `../` path-traversal entries, absolute paths, or symlink entries, **When** indexing the archive, **Then** those entries are rejected/skipped strictly in memory with zero filesystem writes.
3. **Given** an archive is open, **When** the user presses `Delete`/`⌘⌫`, **Then** individual in-archive entry deletion is disabled/rejected (read-only archive); moving the whole `.zip`/`.cbz` file to Trash stays cleanly separated or disabled to avoid accidental data loss.

---

### Edge Cases

- **Natural filename sorting & normalization**: `page2.png` must precede `page10.png` consistently using fullwidth-to-halfwidth + NFC-normalized names (handling mixed APFS/Finder NFD, Windows/zsh NFC, and fullwidth manga digits like `１권.jpg` vs `2권.jpg`). Relative archive paths are split by `/` and compared segment-by-segment (`1권/001.jpg` → `1권_외전/001.jpg`), and leaf filenames compare **base name before extension**. Under `windowsCompatible` (default), **only ASCII `0-9` digits** are parsed numerically (no circled/Roman digits, no `-`/`+` signs, no float `.`), numeric tokens compare **significant-digit length then ASCII digits** (zero `Int`/`UInt64` overflow), equal numeric tokens use **deferred leading-zero tie-break** (`"1권 02화.jpg"` → `"01권 03화.jpg"`, and `"001.jpg"` → `"01.jpg"` → `"1.jpg"` when the rest ties), and a final Unicode-scalar tie-breaker guarantees **Strict Weak Ordering** for Swift `sorted(by:)`.
- **Empty or image-less archive**: Show a safe localized empty-archive diagnostic without crashing.
- **macOS metadata junk**: Automatically ignore `__MACOSX/` entries and `._*` AppleDouble resource-fork entries.
- **Corrupt central directory / truncated archive**: Fail closed with a clear localized error without crashing.
- **UTF-8 / legacy filename encodings**: Handle UTF-8 flagged names safely and sanitize control characters (`CR`/`LF`, ANSI escapes) before display or logging (zero full host paths).
- **Large archives (1,000+ entries)**: Enforce an entry count cap (e.g., `10,000` entries max) and lazy per-entry decompression (never decompressing the whole archive upfront).
- **Trash deletion interaction (`011` boundary)**: Read-only archive browsing MUST NOT silently delete entries inside the archive; only whole-archive actions remain explicit or disabled safely.
- **Bilingual parity & layout bounds**: All new archive labels, empty states, and error messages exist in both `ko` and `en` with `100%` key parity.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Users MUST be able to open `.zip` and `.cbz` archives via File Open, Finder/Dock launch, and drag-and-drop, browsing contained raster images seamlessly in memory with zero extracted files written to disk.
- **FR-002**: Archive indexing MUST support standard 32-bit ZIP and **ZIP64** headers, decode non-UTF-8 entry names safely (`UTF-8` → `DOSKorean` / `CP949` → `DOSJapanese` / `CP932` → `Latin-1`, `A1`), normalize decoded names via **fullwidth-to-halfwidth + Unicode NFC** (`.precomposedStringWithCanonicalMapping`), split relative paths by `/` (comparing segment-by-segment) and leaf filenames into base name vs extension, filter strictly to allowed raster extensions, skip `__MACOSX/` and `._*` metadata entries, sort entries deterministically using the shared **`NaturalFilenameComparator`** applied identically to both folders and archives (`A3`, `windowsCompatible` 5-rule default with ASCII `0-9` tokens only, `.` < whitespace/symbols < digits < Latin < Hangul, deferred leading-zero tie-break, Strict Weak Ordering `S1`/`S2`; optional `finderStandard` via `localizedStandardCompare(_:)`, persisted atomically in Settings with `schemaVersion = 1`), and enforce a maximum entry count (`<= 10,000` entries).
- **FR-003**: Individual archive entry decompression MUST use **random-access streaming (`FileHandle` seek)** reading only the EOCD + Central Directory on open and seeking to the active entry offset on demand (never loading the entire archive into RAM). Decompression MUST stream in bounded chunks (`64 KB` buffer via Apple `Compression` `COMPRESSION_ZLIB` raw DEFLATE) and enforce `totalOutputBytes <= min(100 MB, max(compressedBytes * 100, 1 MB))` on **every chunk iteration** without trusting header-declared `uncompressedSize` (`C2`, `C3`, `CWE-409`).
- **FR-004**: Archive parsing MUST reject/skip `Zip Slip` path traversal (`..`, absolute paths), symlinks, and disguised scriptable/document payloads (`SVG`/`PDF`/`HTML`/`MVG`), sanitizing entry names against control characters (`CWE-117`) and never leaking full host paths.
- **FR-005**: Archive central-directory indexing, entry decompression, and image decoding MUST ALL execute inside the standalone-sandboxed **`DecoderService.xpc`** helper using read-only `FileHandle`s (`MagicByteSniffer`, concrete leaf UTIs, `ResourceLimits`, `64`-byte aligned `IOSurface`, `effectiveCS` `sRGB` fallback) so untrusted ZIP/DEFLATE streams and image bytes never execute inside the main app process.
- **FR-006**: Archives MUST integrate seamlessly with the bottom thumbnail strip (`010-thumbnail-strip`, `<= 2` concurrent visible requests, `<= 64` LRU cache), keyboard/wheel navigation, Info HUD (`⌘I`), lazy sidebar (`⌘L`), rotation (`⌘R`), zoom/pan, and slideshow transitions (`008`).
- **FR-007**: Single in-archive entries MUST be strictly read-only (`Delete`/`⌘⌫` MUST NOT modify or repackage the archive).
- **FR-008**: All archive-specific messages, errors (corrupt archive, wrong password, unsupported encryption, zip bomb limit, empty archive), and file type associations (`.zip` and `.cbz` registered as `Alternate` handlers) MUST maintain `100%` `ko`/`en` localization parity and pass existing `Info.plist.in` single-source-of-truth validation.
- **FR-010**: When opening an encrypted `.zip`/`.cbz` archive, the viewer MUST present a keyboard-accessible in-window password prompt (`SecureField`, `Enter` to unlock, `Esc` to cancel). Passwords MUST be capped at **`<= 1024` UTF-8 bytes (`A2`)**, stay strictly in memory for the active archive session only (zero persistence to `settings.json`, zero logging, temporary key-derivation buffers zeroed promptly, cleared immediately on close/switch), fail closed on incorrect passwords without crashing, and support **both `ZipCrypto` (pure Swift) and WinZip `AES-128/192/256` (Apple system `CommonCrypto`, zero external packages)**. For WinZip `AES` (`AE-2`), the parser MUST verify the **2-byte password verifier AND the 10-byte truncated HMAC-SHA1** (Encrypt-then-Authenticate) before decompressing and MUST NOT reject valid `AE-2` entries whose header `CRC-32` is `0` (`C1`).
- **FR-009**: All work MUST preserve Swift 6 strict concurrency, TDD (Red-Green-Refactor), isolated `TSan`/`ASan`, bundle/entitlement verification (`assert-macos-bundle.sh`), Launch Services E2E, and Constitution `v4.3.0`.

### Key Entities

- **ArchiveEntryDescriptor**: Read-only metadata for a single image inside an archive (sanitized relative entry path, compressed/uncompressed sizes, compression method, CRC32, local file header offset).
- **ArchiveSessionSource**: Distinguishes folder-backed vs. archive-backed browsing sessions while exposing unified navigation, Info HUD, and thumbnail identities.
- **ArchiveError**: Categorized safe failure reasons (corrupt/truncated, encrypted unsupported, bomb/limit exceeded, empty/no supported images, entry read failure).

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Opening a `.zip` or `.cbz` containing 100+ images displays the first image rapidly without writing any temporary extracted files to disk and sorts pages in natural order (`2` before `10`).
- **SC-002**: 100% of hostile archive tests (zip bomb ratio > 100:1, `../` Zip Slip traversal, symlink entry, >10,000 entries, corrupt header, disguised SVG payload) fail closed cleanly without crashing or writing outside the sandbox.
- **SC-003**: Thumbnail strip, keyboard/wheel navigation, slideshow, Info HUD, and zoom/pan work identically for archive entries and folder entries with bounded memory.
- **SC-004**: `swift test`, isolated `TSan`/`ASan`, bundle/entitlement verification, Launch Services E2E, and `ko`/`en` governance checks all pass cleanly.

## Assumptions

- Built on top of merged `main` @ `1289cda` (`011-trash-deletion`, Constitution `v4.3.0`; **no constitution amendment required** for read-only `.zip`/`.cbz`).
- Target platform remains Apple Silicon (`arm64`) `macOS 15 (Sequoia)+` exclusively.
- Steps 2–5 (`013`–`016`) and `.7z`/`.rar` remain planned milestones outside `012-archive-viewer`.
