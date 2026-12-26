# Implementation Plan: Independent Windows, Tabs, Always on Top & On-Device Text/QR Recognition

**Branch**: `019-tabs-and-vision-tools` | **Date**: 2026-12-23 | **Spec**: [spec.md](./spec.md)

## Summary

Every window and tab gets its own session. Today one model is shared by the whole app, so opening a
folder changes every window. App-wide state (settings, one-operation lock, folder access, change notices)
moves out of the model, and the app creates its own windows instead of leaving that to SwiftUI. Tabs,
reopening, optional restoring, and Always on Top build on this. Text and QR recognition use the system's
on-device recognition inside the isolated decoder helper.

Delivery is in three pull requests, with ten smaller ones (④ checks, `macOS 27` as the minimum, ⑤ locations, ⑥ corrections of behavior, a correction of an unreliable test, what acts behind an open prompt, ⑧ checks on the development Mac, ⑨ `macOS 27.3` and the target devices, ⑩ the release on the development Mac, ⑦ corrections of messages, restoring, and recognition, in this order; ④ merged before ③). The update of Spec Kit and the preparation of the next release are not counted: ① independent windows, ② tabs, restoring, and Always on Top, ③
recognition. Evidence is in [research.md](./research.md).

## Technical Context

**Language/Version**: Swift 6 (language mode 6, strict concurrency)

**Primary Dependencies**: Apple frameworks only: SwiftUI, AppKit, Metal, ImageIO, AVFoundation, and new in
PR ③ `Vision` (helper only). Zero external packages.

**Storage**: Existing `settings.json` (`<= 64 KB`). New `windows.json` (`<= 256 KB`), filled only while
restoring is on (R9).

**Testing**: Swift Testing (unit, contract, flow, layout bounds, budget), TSan, ASan, governance audit,
packaged-app checks from [quickstart.md](./quickstart.md). The full run happens on the development Mac (R16)

**Measuring Mac**: Mac mini, M1 (8 cores), 8 GB, `macOS 27.3.1`, since 2026-12-26 (R20). Decides about time and memory limits. Its checks are started from the development Mac over SSH and run on it (see "Limits check on another Mac"). No limit has been measured on it yet (T177)

**Daily-use Mac**: MacBook Neo, A18 Pro, 8 GB, `macOS 27.3.1` since 2026-12-24. Checked when it is available. It was the development Mac until 2026-12-24 and decided about the limits until 2026-12-26. The numbers of R1–R15 come from `macOS 27.3` on it

**Development Mac**: MacBook Pro 14-inch, M5 (10 cores), 32 GB, `macOS 27.3.1`, Xcode 27.3, Swift 6.4.4. Runs the local full run, which decides about a merge from PR ⑧ on (R19). It also builds
the file of a release. GitHub then only runs the governance checks on Linux. The installed iOS simulators are not used, because the app is for macOS only

**MacBook Air (M5)**: A target on which nothing is checked. Its functions are judged by the development Mac with the same chip, its limits by the Mac mini (R19, R20)

**Target Platform**: `macOS 27.3` or later on the MacBook Pro 14-inch (M5), the MacBook Air (M5), the MacBook Neo, and the Mac mini (M1) (FR-026, R19, R20). It can be installed on other Macs with Apple Silicon, where it is not checked. Pull requests ① to ④ merged while the minimum was `macOS 26`, and the ones after them until PR ⑨ while it was `macOS 27.0`

**Project Type**: Desktop app with an isolated XPC decoder helper

**Performance Goals**: Controls respond within `100 ms`; changes appear in other tabs within `1 s`; tab switch
within `200 ms`; 12 MP text recognition within `3 s` after the one-time preparation

**Constraints**: No network entitlement or request; no new entitlement; `150 MB` extra memory for 10 tabs; one
file operation at a time; one window without tabs behaves as today, except for the changes stated in the spec (FR-024)

**Scale/Scope**: 10,000 items per folder, unlimited tabs with 10 as the measured case, 40 restored tabs, 29
requirements, 5 stories, 3 pull requests and 11 smaller ones

No open "NEEDS CLARIFICATION" items.

## Constitution Check

*GATE: checked against `v5.1.0` before Phase 0 and again after Phase 1, against `v6.0.0` on 2026-12-24, against `v6.1.0` on 2026-12-25 (only the tests of the real text recognition changed, T135), and against `v7.0.0` on 2026-12-25 (the development Mac checks, GitHub keeps the least, the minimum is `macOS 27.3`; the rules of Principles I–VIII did not change), and against `v8.0.0` on 2026-12-26 (the Mac mini is the fourth target and decides about the limits; of the principles only the sentence of V about numbers of another Mac changed). PASS means the design complies. OPEN means the design complies but the code or the checks do not yet; the named tasks close it.*

| Principle / Gate | Status | Evidence / Notes |
|------------------|--------|------------------|
| I. Korean communication | PASS | Replies and commits in Korean. Roadmap, capabilities, and changelog change in both languages (FR-025). |
| II. English specs and code, VoiceOver | PASS | Artifacts and identifiers in English. New text in `ko`/`en` with VoiceOver labels (FR-023). Since PR ⑦ a tab that waits for its location says so in text (T136), and messages are announced (T139) and can be read (T142). Nobody has listened with VoiceOver yet (M1). |
| III. TDD | PASS | Pure types (`SessionViewOptions`, `FolderChange`, `FileWatch`, `ClosedTabStack`, `SavedWindowList`, `CodeAction`, `TextSelection`) are written test first. New panes get layout-bounds tests. |
| IV. No mocks or bypass | PASS | File operations run on real temporary folders. Only the browser hand-over sits behind a narrow protocol. |
| V. Evidence | PASS | R2, R10, R11, R14, and parts of R15 and R18 are measured, others cite code or SDK headers. Estimates are marked. |
| VI. Skeptical verification | PASS | Unproven points become the first tasks of their pull request (see Risks). Each pull request is checked in the packaged app. |
| VII. Zero Trust | PASS | The helper still receives only read-only file handles and keeps its entitlements (R12). `windows.json` and helper replies are validated as hostile input. Web addresses open only after confirmation (R13). Since PR ⑦ messages lose full paths also with spaces or Korean letters (T144, R18), a damaged `windows.json` neither ends nor holds the start, only ordinary files are opened (T171), and a host in the form of a number is not offered for opening (T174). |
| VII. Honest outcomes (`v6.0.0`) | PASS | The design names each case (US2 scenario 5, US4 scenario 7, C5–C8). The code complies with them since T114, T115, T116, T118, and T130. T114 and T130 are part of PR ⑤ and were checked in the packaged app on 2026-12-25. The two untrue texts, "Opened" after a failed or cancelled opening (T138) and the reason of a refusal while the list is updated (T140), are corrected since PR ⑥. Since PR ⑦ a refusal shows in fullscreen (T142), a message goes only with its own cause (T169), and only the picture on screen is recognized (T172). |
| VII. Reversible file operations | PASS | One operation at a time (R4). Closing and quitting keep the safe end of `018`. `windows.json` is emptied, not deleted (R9). A jump that was already running can no longer close a prompt (T170). Quitting waits at most `2 s` for a silent volume and keeps the list (T173); a real volume was not tried. |
| VIII. License, clean-room | PASS | System frameworks and common conventions only. |
| Safety caps, responsiveness at scale | PASS | New caps in data-model §3–§4. Budget tests for `FolderChange` with 10,000 items, tab switching, and memory. |
| Target devices, limits (`v8.0.0`) | OPEN | The Mac mini decides about the limits since 2026-12-26, and none was measured on it yet; T177 does it. Until then they were measured on the MacBook Neo (R1–R15 and the Verification log up to `aea562a`). T119 checked there what T115–T118 affect, and every limit was met. T127 did the same for T114: restoring 20 tabs takes `412 ms` of `500 ms` there. |
| Build, lint and test gate (`v8.0.0`) | PASS | Since PR ⑧ the local full run of a new copy decides about a merge, with its sign-off as a required check (T159), and GitHub runs no macOS job (T146). The lint is a step of it (T157), and PR ⑨ has passed it (T162). |
| OS support policy, target devices (`v8.0.0`) | PASS | Code, packaging, checks, and public documents name `macOS 27.3` (T160) and the target and checked Macs (T163, T175). The packaged app was checked on the development Mac (T162); the Mac mini follows before the release (T158). |
| Review and security review gate (`v8.0.0`) | OPEN | PR ⑦ to PR ⑩ were reviewed before their local full run (T149, T153, T162, T167). The reviews of PR ⑥ and of the parts of PR ③ and PR ⑤ that matter for security were made up for (T151); their findings are corrected (T170–T174). T151 stays open until the maintainer has looked at those about security. |
| Release path and launch gates (`v8.0.0`) | PASS | Written and tested: one command builds the release from the commit of the tag and refuses one without its own full run (T148), the app holds no local path (T165), and the launch check proves a window, a picture, and a clean end (T164). The reviews, the full run, and one trial of the whole way are done (T167). The draft on GitHub and the launch check on the Mac mini stay unverified until the next release (T158). |
| Default behavior stability | PASS | Both new settings default to today's behavior (FR-024). Existing tests pass with one window and no weakened check (SC-011). Independent windows and the corrections named in FR-024 and FR-027 are stated. |

**Gate result**: The design passes `v8.0.0` without violations. Two rows are OPEN: T177 measures the limits on the Mac mini, and T151 waits until the maintainer has looked at its findings about security. T154, T170, PR ⑧ (T146, T153, T159), PR ⑨ (T157, T160, T162, T163), PR ⑩ (T148, T164, T165, T167), and PR ⑦ (T136, T139, T141, T142, T144, T149, T169, T171–T174) have merged. The next release waits for T175–T177 (PR ⑪ and the first measurement) and T158. Pull request ③ does not merge before T115–T118, T129, T123–T125, and T128 are done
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

The update of the GitHub Actions to Node 24 touches only `.github/workflows/`. It was not ready for the full run of T143, so PR ⑥ merged first (`c7962d9`), and
the update became part of PR ⑧, which changes the same files (T155). The ruleset of `main` accepts only a branch that is up to date with it ([GitHub](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets)),
and after such an update the constitution asks for a new full run of about 11 minutes. So no other pull request should merge between the full run of T153, T162, T167, or T141
and the merge that follows it.

One of the new tests is unreliable: it failed on `main` with TSan after the merge, without a data race and without a fault of the app (R16). T154 corrects it in a small pull request of its own before PR ⑧, because a broken `main` is corrected before other work ([DORA](https://dora.dev/capabilities/continuous-integration/)). The price is one more local full run.

GitHub builds the accessibility tree of the new tests: they passed there on the draft of PR ⑥ (R18), so they stay as they are.

### PR for the unreliable test (T154)

It changes only tests and merges first, under `v6.1.0` and its checks. The merge needs one macOS job of GitHub, because the ruleset still requires it.
Without a Mac within 24 hours PR ⑧ merges first, and this one follows with the sign-off of the development Mac (T154). Nothing waits for the sanitizers
of GitHub afterwards: the test that fails in the reproduced order is the proof, and TSan and ASan run in the local full run.

### PR ⑧ Checks on the development Mac (Constitution `v7.0.0`, R19)

T151, T145–T147, T152, T155, T159, T161, and their check T153 (tasks, Phase 19). It changes no behavior of the app, carries the constitution, and merges before PR ⑨.
T150 and T156 were dropped, because no macOS job is left that could wait or run twice.

| What | Where from PR ⑧ on |
|------|--------------------|
| Lint, build, all tests in three variants, packaging, launch | Development Mac, from a new copy of the commit; signs off the commit and keeps the app it checked in `dist/` (T159; lint with T157) |
| Time and memory limits, all tests on a slower Mac | Mac mini, and the MacBook Neo when it is available, started over SSH from the development Mac, before a release (T158) |
| Governance checks and the tests of the checks that need no `macOS` | GitHub, Linux, each commit of a pull request and `main` (T146) |
| Tests of the checks that need tools of `macOS` or Xcode | Development Mac, in the local full run (T146) |
| Secret scanning, push protection, code scanning of workflows and scripts | GitHub, without a Mac (T161, T168) |
| Build of the released file, from PR ⑩ on | Development Mac, one command, from a new copy of the commit of the tag, as a draft (T148), without local paths (T165) |
| Keeping the published file and the tag unchanged | GitHub, immutable releases, which the user turns on (T148) |
| Starting the released file | Development Mac and Mac mini, and the MacBook Neo when it is available, with the files of the draft; their records go into the draft before the publication (T148) |

- **Condition of a merge** (T159, T153): the ruleset requires the status `Local Full Run` and the check `Governance Audit`. Only the user changes the ruleset, right before PR ⑧
  merges, because the check that it requires today no longer runs then.
- **Documents only** (T159): the command itself compares the commit with the signed-off one and signs it after the governance checks. No commit of documents needs a full run.
  A squash commit on `main` has no status. The command then accepts the one of the last commit of its pull request, when GitHub names this pull request and both commits have the same tree (T153).
- **Minimum**: the constitution names `27.3` from here on, and the code follows with PR ⑨. No release comes in between.
- **Reviews that were not recorded** (T151): PR ⑥, and the parts of PR ③ and PR ⑤ that matter for Principle VII. Done on 2026-12-25 on `c7962d9`. Two findings let something act behind an open prompt; they are
  corrected first, in a pull request of their own (T170). The others are in the code of the app and go to PR ⑦ (T171–T174).
- **Node 24** (T155): only the line of the one workflow that stays. This saves a pull request with its own full run.
- **Record** (T153, T162, T167, T141): what is known only after the local full run goes into the pull request, and into `tasks.md` with the next one.
- **Reviews**: code and security review end before the local full run starts (T153, T162 in PR ⑨, T167 in PR ⑩, and T149 in PR ⑦). A session that did not write the change does them, and the maintainer looks at the findings about security.

- **Saved tabs of the user** (T159): the launch check of the local full run starts a copy with an identifier of its own from here on. Until then a full run can empty the saved windows and tabs on the development Mac (R19), so the user is asked before each one (T154).
- **Settings of GitHub** (T168): the user turns on code scanning and Dependabot alerts after the merge. No pull request waits for them.

### Limits check on another Mac (Constitution `v8.0.0` "Limits check", R19, R20)

The development Mac reaches the Mac mini and the MacBook Neo over SSH. The check on the Mac mini is needed for a release, the one on the MacBook Neo is made when it is available. The commands are in quickstart.md, "Limits check".

| What | How |
|------|-----|
| A result that is kept | The pushed commit is checked out in a clone on that Mac that serves only this check, `limits-check.py` runs there, and its record, which names the Mac, is copied back. It goes into the text of the pull request, or for a release into the pull request that prepared it, and into `measurements/` with the next pull request, because a further commit would have no sign-off. No branch of its own |
| A trial of uncommitted work | A folder of its own, `~/work/ImageViewer`, without `.git`, `.build*`, `dist`, and `.claude/worktrees`. No record: `limits-check.py` needs the commit and stops there |
| By hand on the Mac mini | The steps in the packaged app, VoiceOver, and the first start of the file that was downloaded with a browser (T148, T158) |
| Never | A copy or a synchronization into a repository on another Mac |

The user says before each run that the Mac is free: other apps are closed, a laptop has its power adapter connected, and somebody is logged in with the screen unlocked, because the tests open windows.

### PR ⑪ The Mac mini as a target (Constitution `v8.0.0`, R20)

T175 and its check T176, after PR ⑦ and before the release. The first measurement (T177) needs its merged commit, because the check command refuses a Mac that it does not know. A missed limit there is corrected in the app and not by a higher limit, and the release waits for that.

### PR ⑨ `macOS 27.3`, target devices, and lint (FR-026, R19)

T160, T163, T157, and their check T162. It was part of PR ⑧ until 2026-12-25. Both together had more than 25 files of two kinds, and a small change is
reviewed better ([Google](https://google.github.io/eng-practices/review/developer/small-cls.html)). The earlier reason to keep them together was wrong: the minimum only has to come after the last job of GitHub that starts the app.
The price is one more local full run of about 12 minutes. Nothing waits for a Mac of GitHub or for the check of the limits, which comes before the release (T158).

- **Minimum** (T160) and **target devices** (T163): both change the same public documents, so they come one after the other.
- **Lint** (T157): `swift format lint` as a step of the local full run, with the corrections in the app and in the tests, so that the step passes in its own pull request. The configuration names every rule, because a rule that it leaves out is off (R19). Layout is only counted.

### PR ⑩ Release on the development Mac and its launch check (Constitution `v7.0.0`, R19)

T165, T148, T164, and their check T167. These parts were in PR ⑧ and PR ⑨ until 2026-12-25 and made PR ⑧ large again. They belong together, because all of them serve the file of a release, and no merge needs them. The price is one more local full run of about 12 minutes.

- **Local paths** (T165): removed from the programs before the signature.
- **Release command** (T148): builds from the tag, creates the draft, and adds the records of the MacBook Pro and the Mac mini to it, and the one of the MacBook Neo when it was checked (T175). It accepts only a full run of the commit of the tag itself, not a sign-off of a commit that changed only documents.
- **Launch check** (T164): it has to prove that a picture is shown and that the app ends cleanly. Both work without a permission of `macOS` in a small app on the development Mac (R19) and have to be proven with this one. The check of the released file cannot use a copy with another identifier, so it asks first.

The launch check is also tried on the MacBook Neo over SSH in this pull request when that Mac is free (T167), so that a fault there is found before the tag is ready. The merge does not wait for it: without it the pull request lists it as unverified, and T158 checks it before the release, since 2026-12-26 on the Mac mini (R20). Restoring is on there, so it starts the copy of T159 as well (T164).

The release command is proven here with `--try`, without a tag and without an upload. The draft and the records in it cannot be proven before the next release and are listed as unverified until then.

### PR ⑦ Corrections after `2.0.0-alpha.1` (US1–US4, FR-004, FR-008a, FR-015, FR-017, FR-023, FR-024, FR-027)

T144, T136, T169, T139, T142 for messages, T171–T174 for the findings of T151, T149, and their check T141. It comes after PR ⑥, because T139 would announce the untrue messages that PR ⑥ removes, and after PR ⑩, and
merges before the next release. PR ⑥ and PR ⑦ are apart because PR ⑤ with three tasks already had more than 1,200 added lines, and a reviewer should see one kind of change at
a time ([Google](https://google.github.io/eng-practices/review/developer/small-cls.html)). The price is one more local full run of about 12 minutes.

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
| GitHub runners may be slow or missing | From PR ⑧ on, a merge needs only a Linux job of about 10 seconds, and a release needs no Mac of GitHub either (T146, T148). Only the pull request of T154 still needs one, for at most 24 hours |
| The file of a release comes from the Mac on which the maintainer also works. Unwanted software there could change it, and nobody else can prove from which commit it was built | Accepted (decision of 2026-12-25, R19). A new copy of the commit of the tag, the signed-off full run, the checksum, and the start of the downloaded file on both checked Macs limit it (T148), and the release notes say it. The two Macs are not independent of each other: the development Mac reaches the MacBook Neo over SSH, so whoever controls the first can also change what the second one reports. The same holds for the Mac mini |
| The file of a release tells the name of the user account through local paths | They are removed before the signature, and the check of the bundle fails when one is left (T165) |
| A fault that only an older or slower Mac shows is not found. GitHub's slower Mac found such faults before that the development Mac had not, one of them in the app (T122), the last one in a test (T154) | Accepted for Macs that are no target (decision of 2026-12-25, R19). For the targets the Mac mini takes over: it is slower than the development Mac and runs all tests before a release (T158, R20). The build from a new copy of the commit (T159) and the start of the released file on both checked Macs (T148) cover the rest |
| Nothing is checked on the MacBook Air, and it has no fan ([Apple](https://www.apple.com/macbook-air/)) | It has the chip of the development Mac and more memory than the Mac mini, which decides about the limits (T177). A long load on it stays unverified, and the release notes say so (T163) |
| The memory limit has little reserve on the MacBook Neo: `+138 MB` of `150 MB` with 10 tabs | The Mac mini has as much memory and measures it before a release (T158, T177), and the MacBook Neo when it is available. A pass on the development Mac does not replace it |
| The Mac mini is slower in a single core than the MacBook Neo, so a limit that held there can fail on it (R20) | It is measured before the next release is prepared (T177), so that there is time to make the app faster. The limits stay |
| A fault that only the MacBook Neo shows reaches a release that was not checked there | Accepted (decision of 2026-12-26, R20). The Mac mini has as much memory and an older chip, the release notes say that it was not checked, and a check is made when it is available |
| A check on another Mac over SSH ends early, because the connection breaks or the Mac sleeps, or fails, because the screen is locked | A command that was started over SSH goes on after the connection is cut (measured, R19), and two runs at once falsify the times. So the next one starts only when none is left there, and a run without a complete record is no result. `caffeinate -di` keeps the Mac and its screen awake, because `-i` alone lets the screen go off after 10 minutes, and it locks at once; the user is asked before. Windows and recognition were tried over SSH with an unlocked screen only (R19) |
| Files on another Mac are lost through a synchronization, as on the MacBook Neo on 2026-12-25 | Nothing is copied into a repository there; the check has a clone and trials have a folder of their own (constitution, "Limits check") |
| The sign-off can be set by everybody with write access, also by an agent with the login of the maintainer | It prevents a mistake and no fraud. Only the command sets it, the record stands in the pull request, and there is one person with write access (T159) |
| The development Mac is the only place that checks. When it is away, nothing merges | Accepted. The other Macs run the tests as well, but only the development Mac signs off |
| A pull request of somebody else would run foreign code on the Mac of the maintainer | It is read completely before it is built there (constitution, T152). There was none so far |
| The record of another file, commit, or Mac gets into a release | Every record holds the model, the tag, the commit, and the checksum, and the release command refuses what does not match (T148) |
| A test of the checks needs a tool that Linux does not have and blocks every merge | These tests have a file name of their own and run in the local full run only. The governance check refuses them among the others (T146) |
| The development Mac gets another Xcode between the full run and the release | The release command compares both and refuses (T148) |
| Somebody with access exchanges the file of a published release or moves its tag | The user turned on immutable releases on 2026-12-26 (T148). They hold only for later releases, so `v2.0.0-alpha.1` stays unprotected. They protect the files and the tag; GitHub lets the title and the text be changed also afterwards |
| Somebody with access exchanges all files of a draft before its publication. Their checksums then fit each other | The release command shows the checksum of the image it built and keeps the build record on the development Mac. `--add-records` compares the draft with it and refuses another one (T148) |
| A message of the picture on screen comes late and makes a test of messages fail by chance | The test waits for the answer of the picture first (T154). T136, T169, T139, and T142 follow the same rule. The same delay also takes real messages away from the user, which T169 corrects |
| Sanitizer faults that only a slow runner shows | TSan and ASan run in every local full run, and no longer on GitHub after PR ⑧. See the fault of another machine above |
| Restoring 20 tabs has little reserve: `370–498 ms` of `500 ms` on the faster development Mac, and `593 ms` once at a first attempt (R16), and T114 adds a check of every location | All locations are checked side by side on threads of their own, with a common limit of `200 ms`, and no front tab waits for another location (data-model §3). T114 measures before and after and may not make it slower than the limit. On the MacBook Neo it took `403–463 ms` before the change (T119) and `412 ms` after it (T127). If it is ever over `500 ms` there or on the Mac mini (T177), the start is made faster in a task of its own before the next release; the limit stays |
| A location on a network volume or in iCloud Drive can take any time to answer ([Apple](https://developer.apple.com/documentation/foundation/improving-performance-and-stability-when-accessing-the-file-system)) | It never blocks the start: its tab stays and is checked when it is shown (C6, T114). Its check holds no thread that other tasks need, and the start connects no volume (R9) |
| The call that names the browser may still open the app of the site (R13) | Checked in the packaged app (T125): the address opens in the browser. The app of the site opened only with the call used until T117 |
| The accessibility tree of the tests depends on an attribute that Apple does not document (R18) | The tests require a known button first, so an empty tree fails. No test is left out on GitHub only. GitHub builds the tree (PR ⑥, 2026-12-25). If a later `macOS` stops doing so, these tests are replaced everywhere (R18) |
| Announcements are never heard in an automated test, and two at once may lose one (R18) | Tests check the text and how often it is given out. Untrue ones are removed first (T138 and T140 before T139), and those of running work have low priority (T136). Hearing them is the manual check M1 |
| A stuck recognition could block all later ones until the app is started again (R12, reported for an older interface on `macOS 27`) | Accepted as a known limit and named in the pull request. Letting the helper end itself was rejected, because it can delay and break the decoding of healthy images (R12) |
| Accurate recognition fails on the `macOS 27` image of GitHub (R16) | It fails there on every compute device (T132, R17), so GitHub left out exactly the 8 tests that need it (T135). From PR ⑧ on no test runs there, and the exception ends (T146) |
| The development Mac is faster than the measuring Mac and has more memory, so a slow or large feature may go unnoticed | Limits are checked on the Mac mini (T177), and were on the MacBook Neo before (T119). What was not checked there is listed as unverified in the pull request |

## Complexity Tracking

No constitution violations to justify.
