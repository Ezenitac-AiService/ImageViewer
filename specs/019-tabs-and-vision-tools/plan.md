# Implementation Plan: Independent Windows, Tabs, Always on Top & On-Device Text/QR Recognition

**Branch**: `019-tabs-and-vision-tools` | **Date**: 2026-12-23 | **Spec**: [spec.md](./spec.md)

## Summary

Every window and tab gets its own session. Today one model is shared by the whole app, so opening a
folder changes every window. App-wide state (settings, one-operation lock, folder access, change notices)
moves out of the model, and the app creates its own windows instead of leaving that to SwiftUI. Tabs,
reopening, optional restoring, and Always on Top build on this. Text and QR recognition use the system's
on-device recognition inside the isolated decoder helper.

Delivery is in three pull requests, with five smaller ones afterwards (④ checks, `macOS 27` as the minimum, ⑤ locations, ⑥ corrections of behavior, ⑦ corrections of messages): ① independent windows, ② tabs, restoring, and Always on Top, ③
recognition. Evidence is in [research.md](./research.md).

## Technical Context

**Language/Version**: Swift 6 (language mode 6, strict concurrency)

**Primary Dependencies**: Apple frameworks only: SwiftUI, AppKit, Metal, ImageIO, AVFoundation, and new in
PR ③ `Vision` (helper only). Zero external packages.

**Storage**: Existing `settings.json` (`<= 64 KB`). New `windows.json` (`<= 256 KB`), filled only while
restoring is on (R9).

**Testing**: Swift Testing (unit, contract, flow, layout bounds, budget), TSan, ASan, governance audit,
packaged-app checks from [quickstart.md](./quickstart.md). The full run happens on the development Mac (R16)

**Daily-use Mac**: MacBook Neo, A18 Pro. Decides about time and memory limits. It was the development Mac until 2026-12-24. It has 8 GB
and runs `macOS 27.3.1` since 2026-12-24. The numbers of R1–R15 come from `macOS 27.3` on it

**Development Mac**: MacBook Pro 14-inch, M5 (10 cores), 32 GB, `macOS 27.3.1`, Xcode 27.3, Swift 6.4.4. Runs the local full run. GitHub CI
runs on `macOS 27` too (image `xcode-27`, R17). The installed iOS simulators are not used, because the app is for macOS only

**Target Platform**: `macOS 27` or later, Apple Silicon (FR-026, R17). Pull requests ① to ④ merged while the minimum was `macOS 26`

**Project Type**: Desktop app with an isolated XPC decoder helper

**Performance Goals**: Controls respond within `100 ms`; changes appear in other tabs within `1 s`; tab switch
within `200 ms`; 12 MP text recognition within `3 s` after the one-time preparation

**Constraints**: No network entitlement or request; no new entitlement; `150 MB` extra memory for 10 tabs; one
file operation at a time; one window without tabs behaves as today, except for the changes stated in the spec (FR-024)

**Scale/Scope**: 10,000 items per folder, unlimited tabs with 10 as the measured case, 40 restored tabs, 29
requirements, 5 stories, 3 pull requests and 5 smaller ones

No open "NEEDS CLARIFICATION" items.

## Constitution Check

*GATE: checked against `v5.1.0` before Phase 0 and again after Phase 1, against `v6.0.0` on 2026-12-24, and against `v6.1.0` on 2026-12-25 (only the tests of the real text recognition changed, T135). PASS means the design complies. OPEN means the design complies but the code or the checks do not yet; the named tasks close it.*

| Principle / Gate | Status | Evidence / Notes |
|------------------|--------|------------------|
| I. Korean communication | PASS | Replies and commits in Korean. Roadmap, capabilities, and changelog change in both languages (FR-025). |
| II. English specs and code, VoiceOver | OPEN | Artifacts and identifiers in English. New text in `ko`/`en` with VoiceOver labels (FR-023). The indicator of a tab that waits for its location has no text (T136), and messages are not announced (T139) and hard to read (T142). |
| III. TDD | PASS | Pure types (`SessionViewOptions`, `FolderChange`, `FileWatch`, `ClosedTabStack`, `SavedWindowList`, `CodeAction`, `TextSelection`) are written test first. New panes get layout-bounds tests. |
| IV. No mocks or bypass | PASS | File operations run on real temporary folders. Only the browser hand-over sits behind a narrow protocol. |
| V. Evidence | PASS | R2, R10, R11, R14, and parts of R15 and R18 are measured, others cite code or SDK headers. Estimates are marked. |
| VI. Skeptical verification | PASS | Unproven points become the first tasks of their pull request (see Risks). Each pull request is checked in the packaged app. |
| VII. Zero Trust | PASS | The helper still receives only read-only file handles and keeps its entitlements (R12). `windows.json` and helper replies are validated as hostile input. Web addresses open only after confirmation (R13). The function that removes full paths from messages misses paths with spaces or Korean letters. No message with a full path was found, and T144 closes the gap (R18). |
| VII. Honest outcomes (`v6.0.0`) | OPEN | The design names each case (US2 scenario 5, US4 scenario 7, C5–C8). The code complies with them since T114, T115, T116, T118, and T130. T114 and T130 are part of PR ⑤ and were checked in the packaged app on 2026-12-25. Two texts are still untrue: "Opened" after a failed or cancelled opening (T138), and the reason of a refusal while the list is updated (T140). In fullscreen a refusal shows nothing (T142). |
| VII. Reversible file operations | PASS | One operation at a time (R4). Closing and quitting keep the safe end of `018`. `windows.json` is emptied, not deleted (R9). |
| VIII. License, clean-room | PASS | System frameworks and common conventions only. |
| Safety caps, responsiveness at scale | PASS | New caps in data-model §3–§4. Budget tests for `FolderChange` with 10,000 items, tab switching, and memory. |
| Target devices (`v6.0.0`) | PASS | The time and memory limits were measured on the MacBook Neo (R1–R15 and the Verification log up to `aea562a`). T119 checked there what T115–T118 affect, and every limit was met. T127 did the same for T114: restoring 20 tabs takes `412 ms` of `500 ms` there. |
| Build, lint and test gate (`v6.0.0`) | PASS | Local full run and division of the CI checks: T123, T124 (PR ④), and T128 are done. T119 proved them on the last change of the code in PR ③, `c0ae1b7` (R16). For `macOS 27` they are proven by T134 (R17). |
| Default behavior stability | PASS | Both new settings default to today's behavior (FR-024). Existing tests pass with one window and no weakened check (SC-011). Independent windows and the corrections named in FR-024 and FR-027 are stated. |

**Gate result**: The design passes `v6.1.0` without violations. Two rows are OPEN since the check of the code on 2026-12-25; T138 and T140 (PR ⑥) and T136, T139, and T142 (PR ⑦) close them, and the next release waits for that. Pull request ③ does not merge before T115–T118, T129, T123–T125, and T128 are done
and T119 has proven them. That is the case since 2026-12-25. T114 and T130 are not part of it; the first release waited for the merge of PR ⑤.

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
selection overlay, QR codes, and the confirmation. Depends on PR ① and, for its checks, on PR ④.

Gaps found afterwards (tasks, Phase 16): results that outlive their location, codes without text, the default browser (R13), and the frames of
animated images. The check whether the default browser can be named (T125) came first and passed. After PR ④ has
merged, the branch takes over the new checks (T128). The packaged-app check and the full automated run come last (T119).

### PR ④ Checks of a pull request (Constitution `v6.0.0`, R16)

The local full run as one command (T123) and the shorter CI (T124). It changes no code of the app. It starts from `main` and carries the
constitution, the public documents, and the documents of `019` in their present state, so that PR ③ gets the same files back from `main`. It merged
before PR ③.

### PR for `macOS 27` (FR-026, R17)

The minimum of app and helper, the runner of every GitHub job, and the public documents change together (T131–T135). It changes no feature.
It merges after PR ③ and before PR ⑤. The ruleset of `main` has to require the new names of the checks when it merges, which only the owner changes.

### PR ⑤ Locations that cannot be read or do not answer, and an old message over an empty folder (US1, US2, FR-008, FR-008a)

T114, T130, and their check T127. It starts from `main` after the pull request for `macOS 27` and merges before the next release.

### PR ⑥ Corrections of behavior after `2.0.0-alpha.1` (US1, US2, US4, FR-004, FR-005, FR-017, FR-024, FR-027)

T137, T138, T140, and their check T143 (tasks, Phase 18; research R15 and R18). It starts from `main` and adds no feature and no setting.

The update of the GitHub Actions to Node 24 (a pull request of its own, outside `019`) touches only `.github/workflows/`. Merge it before the full run of
T143. The ruleset of `main` accepts only a branch that is up to date with it ([GitHub](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets)),
and after such an update the constitution asks for a new full run of about 10 minutes. If the update is not ready by then, PR ⑥ merges first and the
update follows. The same holds for every other pull request that is open during T143 or T141.

Whether GitHub builds the accessibility tree of the new tests is not known (R18). So PR ⑥ is opened as a draft as soon as T137 is done, if the user agrees to
the push, and the result is looked at before the full run of T143.

### PR ⑦ Corrections of messages after `2.0.0-alpha.1` (US1, US2, FR-004, FR-023, FR-024, FR-027)

T144, T136, T139, T142, and their check T141. It comes after PR ⑥, because T139 would announce the untrue messages that PR ⑥ removes, and merges before the
next release. The two are apart because PR ⑤ with three tasks already had more than 1,200 added lines, and a reviewer should see one kind of change at
a time ([Google](https://google.github.io/eng-practices/review/developer/small-cls.html)). The price is a second local full run of about 10 minutes.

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
| GitHub runners may be slow or missing | The full run is local (R16). GitHub gets one shorter run per commit. A job without a runner is started again and is no failure. Work on the next pull request continues meanwhile |
| Sanitizer faults that only a slow runner shows appear after the merge | TSan and ASan run on every push to `main`. A failure there is fixed or reverted before the next feature merges |
| Restoring 20 tabs has little reserve: `370–498 ms` of `500 ms` on the faster development Mac, and `593 ms` once at a first attempt (R16), and T114 adds a check of every location | All locations are checked side by side on threads of their own, with a common limit of `200 ms`, and no front tab waits for another location (data-model §3). T114 measures before and after and may not make it slower than the limit. On the MacBook Neo it took `403–463 ms` before the change (T119) and `412 ms` after it (T127). If it is ever over `500 ms` there, the start is made faster in a task of its own before the merge; the limit stays |
| A location on a network volume or in iCloud Drive can take any time to answer ([Apple](https://developer.apple.com/documentation/foundation/improving-performance-and-stability-when-accessing-the-file-system)) | It never blocks the start: its tab stays and is checked when it is shown (C6, T114). Its check holds no thread that other tasks need, and the start connects no volume (R9) |
| The call that names the browser may still open the app of the site (R13) | Checked in the packaged app (T125): the address opens in the browser. The app of the site opened only with the call used until T117 |
| The accessibility tree of the tests depends on an attribute that Apple does not document (R18) | The tests require a known button first, so an empty tree fails. No test is left out on GitHub only. The draft of PR ⑥ shows early whether GitHub builds the tree; if not, these tests are replaced everywhere (R18) |
| Announcements are never heard in an automated test, and two at once may lose one (R18) | Tests check the text and how often it is given out. Untrue ones are removed first (T138 and T140 before T139), and those of running work have low priority (T136). Hearing them is the manual check M1 |
| A stuck recognition could block all later ones until the app is started again (R12, reported for an older interface on `macOS 27`) | Accepted as a known limit and named in the pull request. Letting the helper end itself was rejected, because it can delay and break the decoding of healthy images (R12) |
| Accurate recognition fails on the `macOS 27` image of GitHub (R16) | Tried first in the pull request for `macOS 27` (T132, R17). It fails there, on every compute device. GitHub leaves out exactly the 8 tests that need it (T135), and the local full run needs all of them in every variant |
| The development Mac is faster than the daily-use Mac and has more memory, so a slow or large feature may go unnoticed | Limits are checked on the MacBook Neo (T119). What was not checked there is listed as unverified in the pull request |
| The image of GitHub has an older `macOS 27` and Swift than the development Mac (R17) | The build and the functional tests of CI stay required before the merge |

## Complexity Tracking

No constitution violations to justify.
