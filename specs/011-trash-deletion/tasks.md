---

description: "Actionable TDD-ordered task list for 011-trash-deletion"
---

# Tasks: Reversible Trash Deletion (`011-trash-deletion`)

**Input**: Design documents from `specs/011-trash-deletion/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/trash-deletion-contracts.md`, `quickstart.md`, Constitution `v4.3.0`

**Tests**: **MANDATORY** per Constitution Principle III (Red-Green-Refactor TDD). All test tasks precede implementation tasks.

## Format: `[ID] [P?] [Story] Description`

---

## Phase 1: Foundational Core Models & Backward-Compatible Settings (TDD)

### Tests (Red — Write First)

- [X] T001 [P] Write unit tests for `TrashConfirmationButton` toggle (`cancel` default), `TrashConfirmationState` basename sanitization, `LastTrashedRecord`, `ViewerSession.removeEntry(id:)` / `insertRestoredEntry(_:at:)`, and `AppSettings` legacy `007`–`010` JSON fallback (`confirmBeforeTrash == true`) in `Tests/ImageViewerCoreTests/Domain/TrashDeletionTests.swift`

### Implementation (Green)

- [X] T002 [P] Implement `TrashConfirmationButton`, `TrashConfirmationState`, `LastTrashedRecord`, and `TrashDeletionError` (citing `data-model.md` §1–§4) in `Sources/ImageViewerCore/Domain/TrashDeletion.swift`
- [X] T003 Add `removeEntry(id:)` and `insertRestoredEntry(_:at:)` (safe index adjustment to next/previous/empty) in `Sources/ImageViewerCore/Session/ViewerSession.swift`
- [X] T004 Extend `AppSettings` with backward-compatible optional `confirmBeforeTrash: Bool` (defaults to `true`, `schemaVersion = 1`) in `Sources/ImageViewerCore/Persistence/SettingsStore.swift` (depends on T002)

---

## Phase 2: User Story 1 & 3 - Safe Trash Operator, Security Scope & Single-Item Undo (Priority: P1/P2)

### Tests (Red — Write First)

- [X] T005 [P] [US1] Write tests for `TrashFileOperator` error mapping (`outsideAuthorizedRoot`, `trashUnsupportedOnVolume`, `undoCollision` without overwriting, `undoRequiresFinder` in `singleFile` mode), in-flight decode/thumbnail cancellation, `E1` slideshow stop + immutable target capture, and `⌘Z` single-item Undo (cleared on folder switch) in `Tests/ImageViewerMacAppTests/TrashDeletionFlowTests.swift`

### Implementation (Green)

- [X] T006 [US1] Implement `TrashFileOperator` protocol and `SystemTrashFileOperator` calling `FileManager.default.trashItem(at:resultingItemURL:)` directly (zero manual `NSFileCoordinator` wrap per `R3`, zero `removeItem` fallback per `R1`, collision guard before `moveItem` per `R2`) in `Sources/ImageViewerMacApp/Platform/TrashService.swift`
- [X] T007 [US1] Add `requestMoveToTrash()`, `confirmMoveToTrash()`, `cancelTrashConfirmation()`, `undoLastTrash()`, and `E1` slideshow-stop + immutable target capture + `C1` action guards + `PathGuard` regular-file/root validation + cache/thumbnail purge to `MacViewerModel` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (depends on T002, T003, T004, T006)

---

## Phase 3: User Story 2 - Custom In-Window Modal Overlay & Keyboard Routing (Priority: P1) 🎯 MVP

### Tests (Red — Write First)

- [X] T008 [US2] Write `NSHostingView` layout-bounds tests for `TrashConfirmationOverlay` on both landscape (`1280 pt`) and narrow portrait (`640 pt`) widths, plus tests verifying `←`/`→` focus toggle (`cancel` ↔ `moveToTrash`), `Remember my choice` only suppresses dialog on **Move to Trash** (never on **Cancel**), `C1` menu suppression flag, and `ko`/`en` localization parity in `Tests/ImageViewerMacAppTests/TrashDeletionFlowTests.swift`

### Implementation (Green)

- [X] T009 [US2] Implement `TrashConfirmationOverlay` (`ZStack` modal overlay, `@FocusState` + `@AccessibilityFocusState`, `←`/`→` button toggle, `Tab` checkbox focus, `phases: .down` `.onKeyPress` returning `.handled`, `Esc` cancel, sanitized basename display) in `Sources/ImageViewerMacApp/App/TrashConfirmationOverlay.swift` (depends on T002, T007)
- [X] T010 [US2] Wire `TrashConfirmationOverlay`, `Delete`/`⌘⌫` Move to Trash menu command, `⌘Z` Undo command, `C1` `.disabled(model.isTrashConfirmationPresented)` on conflicting bare-key menu commands, `SettingsView` "Confirm before moving to Trash" toggle, and remove obsolete `iOS` pending footer note in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (depends on T007, T009)
- [X] T011 [P] [US2] Add synchronized `ko`/`en` keys for Trash dialog title/message/buttons/remember checkbox, menu commands, settings toggle, and localized error messages, and remove obsolete `about.iosPending` from both `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`

---

## Phase 4: Entitlements (`v4.3.0`), Verification & Release Readiness

- [X] T012 Update `packaging/macos/ImageViewer.entitlements` from `user-selected.read-only` to `user-selected.read-write` (keeping `DecoderService.entitlements` untouched with zero write permissions) per Constitution `v4.3.0`
- [X] T013 Update `packaging/verify/assert-macos-bundle.sh` to require `user-selected.read-write` on main app, forbid `read-only` on main app, and keep zero-write assertions strict on `DecoderService.xpc` (`G1`)
- [X] T014 Run `swift test`, isolated `--scratch-path .build-tsan --sanitize=thread`, and `--scratch-path .build-asan --sanitize=address` (`SC-001`–`SC-005`)
- [X] T015 Run `packaging/macos/package-macos.sh` and `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app` (`v4.3.0` entitlements + `otool -L`)
- [X] T016 Run `python3 -m unittest packaging/verify/test_verify_repo_governance.py` and `python3 packaging/verify/verify-repo-governance.py` (`100%` `ko`/`en` parity)
- [X] T017 Run `packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-011.json` and `python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-011.json` (`SC-005`)
- [X] T018 Update `README.md`, `README.en.md`, `docs/CAPABILITIES.md`, and `docs/CAPABILITIES.en.md` to record `user-selected.read-write` (Trash only) and `011-trash-deletion` (`Core`)

---

## Dependencies & Execution Order

- **Phase 1 (`T001`–`T004`)** blocks Phases 2–3.
- **Phase 2 (`T005`–`T007`)** blocks Phase 3 (`T009`–`T010`).
- **Phase 3 (`T008`–`T011`)** delivers full `011-trash-deletion` UI and keyboard routing.
- **Phase 4 (`T012`–`T018`)** updates entitlements and verifies everything end-to-end.

---

## Phase 5: Convergence

- [X] T019 [US1] Add `removeValue(forKey:)` to `ThumbnailLRUCache` in `Sources/ImageViewerCore/Domain/ThumbnailStrip.swift` and call it inside `ThumbnailCoordinator.purgeThumbnail(for:)` (with unit test coverage) so trashed entries are purged from the bounded LRU cache as well as published dictionaries per FR-004 (`partial`)
