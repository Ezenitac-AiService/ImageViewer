# Contracts: Reversible Trash Deletion (`011-trash-deletion`)

## 1. Narrow OS Boundary Protocol (`TrashFileOperator`)

```swift
public protocol TrashFileOperator: Sendable {
    /// Moves `url` to the system Trash directly via `FileManager.trashItem`
    /// without manual `NSFileCoordinator` wrapping (`R3`). Returns resulting Trash URL.
    func moveToTrash(at url: URL) throws -> URL

    /// Attempts to restore `trashedURL` to `originalURL` without overwriting existing files (`R2`).
    func restoreFromTrash(at trashedURL: URL, to originalURL: URL) throws
}
```
- Default production implementation: `SystemTrashFileOperator` calling `FileManager.default.trashItem(at:resultingItemURL:)` and `FileManager.default.moveItem(at:to:)` (after checking `!fileExists(atPath: originalURL.path)`).
- Never calls `removeItem(at:)` under any circumstance (`R1`).

## 2. Entitlement Verification Contract (`packaging/verify/assert-macos-bundle.sh`, `G1`)

- **Main App (`ImageViewer.app`)**:
  - REQUIRED: `com.apple.security.app-sandbox`, `com.apple.security.files.user-selected.read-write`, `com.apple.security.files.bookmarks.app-scope`
  - FORBIDDEN: `com.apple.security.files.user-selected.read-only`, `com.apple.security.network.client`, `com.apple.security.network.server`, `com.apple.security.cs.disable-library-validation`, `com.apple.security.cs.allow-jit`
- **Decoder Helper (`Contents/XPCServices/DecoderService.xpc`)**:
  - REQUIRED: `com.apple.security.app-sandbox` ONLY
  - FORBIDDEN: `com.apple.security.inherit`, `com.apple.security.files.user-selected.read-write`, `com.apple.security.files.user-selected.read-only`, `com.apple.security.files.bookmarks.app-scope`, `com.apple.security.network.client`

## 3. Keyboard & Menu Suppression Contract (`FR-003`, `U2`, `C1`)

- While `model.trashConfirmation != nil`:
  - Disable conflicting bare-key menu commands (`←`, `→`, `Space`, `⌘R`, `⇧⌘R`, `⌥⌘T`, `Delete`/`⌘⌫`).
  - Guard `previousImage()`, `nextImage()`, `toggleSlideshow()`, `requestMoveToTrash()` internally against execution.
  - Handle `.leftArrow`, `.rightArrow`, `.tab`, `.return`, `.space`, `.escape` on `.down` phase only, returning `.handled`.
