# Phase 0 Research: Reversible Trash Deletion (`011-trash-deletion`)

**Date**: 2026-12-21

## Key Evidence-Based Decisions

1. **System Trash API & Entitlement (`FR-001`, `FR-009`, `S2`)**
   - Source: Apple Developer Documentation — `FileManager.trashItem(at:resultingItemURL:)`, App Sandbox Entitlement `com.apple.security.files.user-selected.read-write`.
   - Decision: Perform Trash moves exclusively in the main app process (`ImageViewerMacApp`) using `FileManager.default.trashItem(at:resultingItemURL:)` while an active security-scoped resource grant (`startAccessingSecurityScopedResource()`) wraps bookmark-reopened folders. `DecoderService.xpc` remains strictly read-only with zero write/trash/network/bookmark entitlements.

2. **No Manual `NSFileCoordinator` Wrapper (`R3`)**
   - Source: macOS `FileManager` coordination behavior & practitioner guidance (Christian Tietze, Apple Developer Forums).
   - Decision: Call `FileManager.default.trashItem(at:resultingItemURL:)` directly without an outer `NSFileCoordinator.coordinate(writingItemAt:...)` block to prevent deadlocks/beachballs on cloud-synced directories (iCloud Drive, Dropbox, Google Drive).

3. **Network / SMB Volumes & Undo Collisions (`R1`, `R2`, `S1`, `S3`)**
   - Decision: Never fall back to `removeItem` (permanent unlink) when `trashItem` fails on SMB/NAS/read-only volumes. Undo (`⌘Z`) keeps **at most 1 recent item** within the active folder session (cleared on folder switch), never overwrites an existing file at the original path (`Cocoa error 516`), and fails closed with localized Finder Trash recovery guidance when App Sandbox denies `.Trashes` access or in `singleFile` mode.

4. **Custom In-Window Modal Overlay & Keyboard Routing (`FR-003`, `U1`, `U2`, `C1`)**
   - Source: Apple Developer Documentation — SwiftUI `View.onKeyPress(_:phases:action:)`, `@FocusState`, `@AccessibilityFocusState`.
   - Decision: Use a custom in-window `ZStack` modal overlay (not `NSAlert` / detached `.sheet`) so windowed mode, immersive fullscreen (`⌃⌘F`), and headless `NSHostingView` layout tests (`1280 pt` / `640 pt`) behave identically. Filter strictly on `phases: .down`, return `.handled`, enforce an in-flight guard against double deletion, disable conflicting bare-key menu commands (`←`, `→`, `Space`, rotation, `⌥⌘T`) while open, and guard model actions internally against `NSMenu` `performKeyEquivalent` hijacking.

5. **Settings Schema Compatibility (`FR-006`)**
   - Decision: Add optional `confirmBeforeTrash: Bool` (`schemaVersion = 1`) to `AppSettings` decoding legacy `007`–`010` JSON via `decodeIfPresent(Bool.self, forKey: .confirmBeforeTrash) ?? true`. Checking **"Remember my choice"** only persists `confirmBeforeTrash = false` when the user confirms **Move to Trash** (never when clicking **Cancel**).
