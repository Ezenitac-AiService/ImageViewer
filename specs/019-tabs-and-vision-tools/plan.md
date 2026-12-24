# Implementation Plan: Independent Windows, Tabs, Always on Top & On-Device Text/QR Recognition

**Branch**: `019-tabs-and-vision-tools` | **Date**: 2026-12-23 | **Spec**: [spec.md](./spec.md)

## Summary

Every window and tab gets its own session. Today one model is shared by the whole app, so opening a
folder changes every window. App-wide state (settings, one-operation lock, folder access, change notices)
moves out of the model, and the app creates its own windows instead of leaving that to SwiftUI. Tabs,
reopening, optional restoring, and Always on Top build on this. Text and QR recognition use the system's
on-device recognition inside the isolated decoder helper.

Delivery is in three pull requests: ① independent windows, ② tabs, restoring, and Always on Top, ③
recognition. Evidence is in [research.md](./research.md).

## Technical Context

**Language/Version**: Swift 6 (language mode 6, strict concurrency)

**Primary Dependencies**: Apple frameworks only: SwiftUI, AppKit, Metal, ImageIO, AVFoundation, and new in
PR ③ `Vision` (helper only). Zero external packages.

**Storage**: Existing `settings.json` (`<= 64 KB`). New `windows.json` (`<= 256 KB`), filled only while
restoring is on (R9).

**Testing**: Swift Testing (unit, contract, flow, layout bounds, budget), TSan, ASan, governance audit,
packaged-app checks from [quickstart.md](./quickstart.md)

**Target Platform**: `macOS 26` or later, Apple Silicon

**Project Type**: Desktop app with an isolated XPC decoder helper

**Performance Goals**: Controls respond within `100 ms`; changes appear in other tabs within `1 s`; tab switch
within `200 ms`; 12 MP text recognition within `3 s` after the one-time preparation

**Constraints**: No network entitlement or request; no new entitlement; `150 MB` extra memory for 10 tabs; one
file operation at a time; one window without tabs behaves as today, except for the changes stated in the spec (FR-024)

**Scale/Scope**: 10,000 items per folder, unlimited tabs with 10 as the measured case, 40 restored tabs, 27
requirements, 5 stories, 3 pull requests

No open "NEEDS CLARIFICATION" items.

## Constitution Check

*GATE: checked against `v5.1.0` before Phase 0 and again after Phase 1. PASS means the design complies.*

| Principle / Gate | Status | Evidence / Notes |
|------------------|--------|------------------|
| I. Korean communication | PASS | Replies and commits in Korean. Roadmap, capabilities, and changelog change in both languages (FR-025). |
| II. English specs and code, VoiceOver | PASS | Artifacts and identifiers in English. New text in `ko`/`en` with VoiceOver labels (FR-023). |
| III. TDD | PASS | Pure types (`SessionViewOptions`, `FolderChange`, `FileWatch`, `ClosedTabStack`, `SavedWindowList`, `CodeAction`, `TextSelection`) are written test first. New panes get layout-bounds tests. |
| IV. No mocks or bypass | PASS | File operations run on real temporary folders. Only the browser hand-over sits behind a narrow protocol. |
| V. Evidence | PASS | R2, R10, R11, and R14 are measured, others cite code or SDK headers. Estimates are marked. |
| VI. Skeptical verification | PASS | Unproven points become the first tasks of their pull request (see Risks). Each pull request is checked in the packaged app. |
| VII. Zero Trust | PASS | The helper still receives only read-only file handles and keeps its entitlements (R12). `windows.json` and helper replies are validated as hostile input. Web addresses open only after confirmation (R13). |
| VII. Reversible file operations | PASS | One operation at a time (R4). Closing and quitting keep the safe end of `018`. `windows.json` is emptied, not deleted (R9). |
| VIII. License, clean-room | PASS | System frameworks and common conventions only. |
| Safety caps, responsiveness at scale | PASS | New caps in data-model §3–§4. Budget tests for `FolderChange` with 10,000 items, tab switching, and memory. |
| Default behavior stability | PASS | Both new settings default to today's behavior (FR-024). Existing tests pass with one window and no weakened check (SC-011). Independent windows are a stated correction. |

**Gate result**: PASS. No violations.

**Post-design re-check**: PASS after one correction. The first design sent the decoded picture to the helper,
which Principle VII does not allow. The helper now receives a file handle (R12), and FR-021 was reworded.

## Project Structure

### Documentation (this feature)

```text
specs/019-tabs-and-vision-tools/
├── plan.md
├── spec.md
├── research.md
├── data-model.md
├── quickstart.md
├── checklists/requirements.md
├── contracts/session-recognition-contracts.md
└── tasks.md             # created by /speckit-tasks
```

### Source Code (repository root)

```text
Sources/ImageViewerCore/
├── Session/SessionViewOptions.swift           # new ①
├── Session/FolderChange.swift                 # new ①
├── Session/FileWatch.swift                    # new ①
├── Session/ClosedTabStack.swift               # new ②
├── Persistence/SettingsStore.swift            # ② two settings
├── Persistence/SavedWindowList.swift          # new ②
├── Domain/RecognitionModels.swift             # new ③ lines, selection, codes, CodeAction
└── IPC/DecoderXPCProtocol.swift               # ③ two calls

Sources/ImageViewerDecoderService/
├── ImageRecognizer.swift                      # new ③
└── RecognitionTiles.swift                     # new ③

Sources/ImageViewerMacApp/
├── App/ImageViewerApp.swift                   # ① Settings scene only; model loses app-wide state
├── App/ImageViewerAppDelegate.swift           # ① moved out; routes events by window
├── App/ViewerCommands.swift                   # ① menus, moved out; act on FrontSession
├── App/ViewerWindowController.swift           # new ① window, close rule, visibility
├── App/WindowCoordinator.swift                # new ① opening; ② tabs, reopen, restore, Always on Top
├── App/AppSettingsHub.swift                   # new ①
├── App/FrontSession.swift                     # new ①
├── App/SharedFileChanges.swift                # new ① lock use, change notices, missing-folder view
├── App/ArchiveOpeningController.swift         # new ① reading an archive before it is shown
├── App/LastWindowGuard.swift                  # ① replaced by the window controller
├── App/ViewLockController.swift, GalleryFilterModel.swift, SelectionController.swift   # ① per-tab options
├── App/ContainerScanCoordinator.swift, GalleryBrowserModel.swift, GalleryNavigationModel.swift   # ① listings, file details, opening
├── App/RecognitionController.swift, RecognitionOverlay.swift, QRConfirmationOverlay.swift  # new ③
├── Platform/FileOperationLock.swift           # new ①
├── Platform/FolderAccessGrant.swift           # new ①
├── Rendering/ThumbnailCoordinator.swift       # ② empties its caches when hidden
└── IPC/IsolatedDecoderClient.swift            # ③ recognition on its own connection

Tests/ImageViewerCoreTests, Tests/ImageViewerMacAppTests, Tests/ImageViewerPerfTests
```

**Structure Decision**: The existing three targets stay. Pure rules go to `ImageViewerCore`, window and file
handling to `ImageViewerMacApp`, and recognition to `ImageViewerDecoderService`.

## Delivery

### PR ① Independent windows (US1, FR-001–FR-005)

1. Move the delegate and menus out of `ImageViewerApp.swift` with no change in behavior. All tests stay green.
2. `AppSettingsHub` and `SessionViewOptions`. `FolderAccessGrant`. `FileOperationLock`. `FolderChange`.
3. `ViewerWindowController`, `WindowCoordinator`, `FrontSession`, event routing, fullscreen per window.
4. Replace `LastWindowGuard`. Its `018` tests are rewritten against the window controller and keep every
   assertion.
5. Documents: `018` as merged, `019` part ①.
6. Gaps found after step 5 (tasks, Phases 9–15). `FileWatch` ties prompts, Undo steps, and missing locations to their own
   files, the selection drops items that went away, a new listing keeps the state of each window, an archive is checked again after it was read, and cards, their pictures, and file details never come from an older listing or another file. The packaged-app check and the full automated run come last.

### PR ② Tabs, restoring, Always on Top (US2, US5, FR-006–FR-011, FR-022, setting of FR-003)

Starts with a packaged-app check of tab switching and `⌘W` (R2). Then background tabs, hidden-tab rules,
closed tabs, titles, restoring, the Finder setting, and Always on Top.

### PR ③ Recognition (US3, US4, FR-012–FR-021)

Starts with a packaged-app proof that recognition works inside the real helper (R12). Then text, the
selection overlay, QR codes, and the confirmation. Depends only on PR ①.

## Risks

| Risk | Handling |
|------|----------|
| PR ① touches the start, quit, and file-operation paths | Step 1 moves code only. Quickstart PR ① steps 1–29 in the packaged app before merging |
| Tab switching and `⌘W` were not observed in the probe (R2) | Proven by T036 |
| Recognition inside the real helper is not proven (R12) | First task of PR ③. If it fails, return to planning |
| One-time preparation of about 16 s (R10) | Own message, Cancel, `60 s` limit. May repeat after system updates |
| A crash of the helper affects decoding in other tabs (R8) | Existing behavior, recorded by a test and disclosed |
| Memory and tab-switch goals are estimates (R7) | Budget tests in PR ② before the interface work is finished |
| Real photos are recognized less well than test pages (R10) | Disclosed. Manual check M3 |
| GitHub runners may be slow or missing | Work on the next pull request continues while checks run |

## Complexity Tracking

No constitution violations to justify.
