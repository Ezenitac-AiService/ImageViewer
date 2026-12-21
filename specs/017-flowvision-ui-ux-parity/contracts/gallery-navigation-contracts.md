# Interface Contracts: Gallery UI/UX Parity & Virtual Archive Containers (`017`)

This document defines the user-facing command contracts and the internal module boundaries.
Types are defined in [data-model.md](../data-model.md). Each contract is enforced by a named test file
(see [plan.md](../plan.md) → Project Structure).

## C1. Keyboard & pointer command table

Every row goes through `ShortcutGate`, which denies the command while the Trash, Password, or Rename
overlay is up or a text field has focus.

| Input | Context | Effect | Ref |
|-------|---------|--------|-----|
| `←` / `→` | single view | Previous/next item in the navigation set. At a boundary, follow `containerBoundaryBehavior` (C4) | FR-005, Q17 |
| `↑` / `↓` | browser | Move the selection to the item in the previous/next row nearest to the current horizontal center (Grid, Justified, Waterfall columns) | FR-012, Q19 |
| `↑` / `↓` | single view, zoomed | Pan the image; does nothing at fit | FR-012 |
| `⌥←` / `⌥→`, `A` / `D` | folder or archive | Jump to the previous/next qualifying sibling container (C3) and open its first image. In single-file mode, show "Grant Folder Access…" instead | FR-006, Q18, Q25 |
| Mouse buttons 4 / 3 | any | `mouseSideButtonAction == .containerJump` → same as `⌥←`/`⌥→`; `.history` → same as `⌘[`/`⌘]` | Q18 |
| `⌘[` / `⌘]` | any | Back/Forward in `NavigationHistory` | Q10, Q18 |
| `⌘↑` | folder or archive | Go Up to the parent container (an archive's parent is its folder). Disabled at the authorized root | Q13 |
| `⌘F` | browser or single view | Open the filter bar and focus it. `Esc` clears the text first, then closes the bar | FR-008, Q7 |
| `⌘G` | any | Toggle Browser/Single view (unchanged) | `013` |
| `⌥⌘T` | any | Cycle the Thumbnail Strip mode (unchanged) | `010` |
| `Space` | any | Slideshow or video play/pause (unchanged). Slideshow wraps within the container | `016`, Q17 |
| `Esc` | single view | Unchanged (exit fullscreen, then return to the browser) | Q13 |

Letter keys (`A`, `D`) and bare arrows are handled with `.onKeyPress` on the canvas or browser focus
target. Menu-addressable commands are `CommandMenu` items with `.keyboardShortcut`, so they also
appear in the menu bar and are discoverable through VoiceOver.

## C2. Container entry/exit & security scope

- `GalleryNavigationModel.open(_ location: ContainerLocation, origin: NavigationOrigin)`
  - `origin` is `.user`, `.history`, `.jump`, or `.goUp`. Every origin except `.history` pushes onto
    `NavigationHistory`.
  - It holds one security-scope lease for the authorized root and **must not** release it while the
    target stays inside the root (R1).
  - It cancels the previous container's scans by bumping the generation (SC-006).
- Entering an encrypted archive shows the existing password overlay.
  - Cancel restores the previous location, scroll anchor, and selection, and pushes no history entry.
  - A wrong password keeps the overlay up, unchanged from `012`.
- Archives are read-only. Rename, Move, Trash, and Tag commands are disabled for archive entries,
  unchanged from `015`.

## C3. Sibling container qualification (`ArchiveQualifying`)

```swift
protocol ArchiveQualifying: Sendable {
    func qualify(archiveURL: URL) async -> ArchiveQualification
}
```

- The production conformer calls `IsolatedDecoderClient.indexArchive` (XPC) and maps the result:
  - `entries.isEmpty` → `.empty`
  - `hasEncryptedEntries` → `.encrypted`
  - entries present → `.hasImages`
  - thrown error → `.corrupt`
- Verdicts are cached per authorized root for the app session.
- The test conformer runs the real `ZipArchiveReader` in-process over fixtures in `Tests/…/Fixtures`.
  Production must never use it (Principle VII).

## C4. Boundary behavior

| `containerBoundaryBehavior` | 1st press at last/first item | 2nd press within 2 s |
|------------------------------|------------------------------|----------------------|
| `.confirmThenAdvance` (default) | Show the localized hint "Last image — press → again for 〈next〉" and announce it to VoiceOver | Open the next container's first image (or the previous container's last image) |
| `.stop` | Show the hint "No more images"; no move | Same |
| `.autoAdvance` | Advance immediately | n/a |
| `.wrapWithinContainer` | Wrap within the container (pre-`017`) | n/a |

- With no sibling target, every mode except wrap shows "No more images".
- The target ignores any `⌘F` filter (Q20).

## C5. Settings persistence

- New keys are listed in data-model §6. Decoding never fails because a key is missing or an enum
  raw value is unknown; it falls back to the default.
- `SettingsStore.save` keeps its atomic write, symlink rejection, and 64 KB cap.
  `FavoritesStore.add` pre-checks the encoded size and returns `.settingsBudgetExceeded`, so the raw
  store error never reaches the UI.

## C6. XPC metadata extension

- `inspectMetadata` replies with metadata `Data` that may now include `captureDate`.
- An old client ignores the unknown key, and a new client treats a missing key as `nil`.
- No new XPC selector, entitlement, or `NSSecureCoding` class is added.

## C7. Localization keys (ko/en parity enforced by test)

Key prefixes: `toolbar.*`, `breadcrumb.*`, `summary.*`, `sort.*`, `layout.justified`, `sidebar.*`,
`favorites.*`, `filter.*`, `boundary.*`, `container.*`, `history.*`, `settings.017.*`.
No user-visible string is hardcoded in a view. Every path segment shown in the UI passes through
`LogRedactor.sanitize`.
