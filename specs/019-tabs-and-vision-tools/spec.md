# Feature Specification: Independent Windows, Tabs, Always on Top & On-Device Text/QR Recognition

**Feature Branch**: `019-tabs-and-vision-tools`

**Created**: 2026-12-23

**Status**: Clarified

**Input**: User description: "다음 마일스톤" — specify the next roadmap milestone (`docs/ROADMAP.md` §3, `019-tabs-and-vision-tools`): native window tabs with background open and reopen, Always on Top, and on-device text and QR recognition with no external dependency and no network use.

## Context

- `017` deferred tabs, Always on Top, and text/QR recognition to `019`. `018` is merged (PR #24), together with two follow-up fixes (PR #25 blank new window, PR #26 stuck thumbnails).
- **Current limitation**: every window shows the same content. Opening a second folder from Finder creates a new window, but the first window also switches to the second folder, because all windows share one viewing session. Tabs have no value until each window and tab has its own session, so that is the first story.
- **Shortcut conflict with the roadmap**: the roadmap proposed `⌘`-click for "open in a background tab". Since `018`, `⌘`-click in the browser adds a card to the selection. `018` behavior stays, and tabs use other inputs (FR-006).
- Clean-room rule from `017` still applies: public UX patterns only, zero copying from third-party viewer source.

## Clarifications

### Session 2026-12-23

- Q: Where should a folder or image opened from Finder appear? → A: **Option C** — a setting chooses between a new window and a new tab of the front window. The default is a new window, as today.
- Q: Should windows and tabs come back after the app quits and starts again? → A: **Option B** — a setting, off by default. When it is on, windows and tabs return with their folder or archive and current item.
- Q: In how many pull requests should `019` be merged? → A: **Option A (three)** — ① independent windows, ② tabs, restoring, and Always on Top, ③ text and QR recognition.
- Q: What happens to file operations in other tabs while one tab runs a file operation? → A: **Option A** — they are blocked with a visible reason until the running one ends. Browsing keeps working everywhere.
- Q: Which input opens a browser card in a new tab? → A: **Option B** — a mouse wheel click, `⌥⌘`-click, or the context menu. `⌘`-click stays multi-select.
- Q: Does changing sort, layout, or card size apply to one tab or to all? → A: **Option A** — to that tab only. The last chosen value is saved and used as the default for new windows and tabs.
- Q: Do the rotation lock and zoom lock apply to one tab or to all? → A: **Option A** — to that tab only. The last lock state and value are saved and used as the starting values for new windows and tabs.
- Q: Do the thumbnail strip mode, HDR display, and filename sort order apply to one tab or to all when changed in the toolbar or menu? → A: **To all** — they stay app-wide, as today.
- Q: Which operation does `⌘Z` undo? → A: **Option A** — the last operation of the tab in front. Closing a tab discards its Undo step.

### Session 2026-12-24

- Q: Where do the full checks of a pull request run, after GitHub runners were slow or missing for days? → A: **On the development Mac**. GitHub checks each pull request once with the build, the functional tests, packaging, and the launch check, and runs the sanitizers after the merge (Constitution `v6.0.0`, research R16).
- Q: Which Mac decides whether the app is fast and small enough? → A: **The MacBook Neo**, on which the app is used most. The MacBook Pro 14-inch is the development Mac since 2026-12-24, and shortens builds and tests.
- Q: Which `macOS` does the app support? → A: **`macOS 27` or later**, in a pull request of its own after pull request ③, which still merged on the `macOS 26` baseline (FR-026).
- Q: The accurate text recognition gives an error on the `macOS 27` image of GitHub, on every compute device. What happens with its tests? → A: **GitHub leaves out exactly the 8 tests that need it** (Constitution `v6.1.0`, research R17). The local full run still needs all of them in every variant.
- Q: Pull request ③ already has 56 files. Does it also carry the change of the checks and the correction to US2? → A: **No**. The checks and the correction get pull requests of their own (Delivery).

### Session 2026-12-25

- Q: May a pull request merge when GitHub gives its macOS job no runner for a long time? → A: The question no longer arises: a merge needs no macOS job of GitHub (next answer). A first answer, a temporary exception after 24 hours, was drafted on the same day and never committed.
- Q: Which computer does the checks? → A: **The development Mac, and GitHub keeps only the least that is needed**. The local full run signs off the commit, and the merge requires that. GitHub runs the governance checks on Linux and no macOS job. TSan, ASan, and the functional tests no longer run on GitHub (Constitution `v7.0.0`, research R19).
- Q: Which computer builds the file of a release? → A: **Always the development Mac**, with one command from a new copy of the commit of the tag. The release notes say so. The user publishes the draft.
- Q: Which `macOS` is the minimum, now that both Macs run `27.3.1` and nobody tests an older one? → A: **`macOS 27.3`**, and not `27.3.1`, so that it does not follow every small update (FR-026, research R19).
- Q: For which Macs is the app made? → A: **The MacBook Pro 14-inch (M5), the MacBook Air (M5), and the MacBook Neo.** It is developed and checked on the first and the last. Nothing is checked on an Air: its functions are judged by the MacBook Pro with the same chip, its limits by the slower MacBook Neo. On other Macs the app is not checked, and a fault there is handled only when it also appears on a checked Mac. A report about security is judged by the code, whatever Mac it comes from (Constitution `v7.0.0` "Target Devices", research R19).
- Q: How do the checks on the MacBook Neo run, now that the development Mac reaches it over SSH? → A: **On the MacBook Neo itself, started from the development Mac over SSH**, without a branch of its own for a measurement. A result that is kept comes from a pushed commit that is checked out there. Uncommitted work is tried only in a separate folder, and nothing is copied into the repository there, because a synchronization on this day deleted files in three of its worktrees. What needs a person stays by hand (Constitution `v7.0.0` "Daily-use check", research R19).

### Session 2026-12-26

- Q: Which Mac decides about the time and memory limits, now that the MacBook Neo is a laptop that is often away? → A: **The Mac mini (M1, 8 GB), which becomes the fourth target.** Every release is checked on the MacBook Pro and the Mac mini. The MacBook Neo stays a target and is checked when it is available; no release waits for it, a release that was not checked on it says so, and no result of the Mac mini is reported as one of the MacBook Neo. This replaces the answers of 2026-12-25 about the checked Macs and the check on the MacBook Neo (Constitution `v8.0.0` "Target Devices" and "Limits check", research R20).

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Independent Windows (Priority: P1)

As a user with several folders open, I want each window to keep its own folder, image, zoom, and selection, so that opening or browsing something in one window never changes another.

**Why this priority**: It fixes a real defect today and is the foundation for tabs. It is valuable with no other story.

**Independent Test**: Open two different folders from Finder, browse in one window, and confirm that the other window does not change.

**Acceptance Scenarios**:

1. **Given** a window showing folder A, **When** folder B is opened from Finder, **Then** a new window shows B and the first window still shows A at the same image, zoom, and scroll position.
2. **Given** two windows, **When** the user navigates, zooms, sorts, filters, selects, or switches view mode in one, **Then** nothing changes in the other.
3. **Given** two windows, **When** the user runs a menu command or shortcut, **Then** it acts only on the front window.
4. **Given** two windows showing the same folder, **When** a file is trashed, renamed, moved, or restored in one, **Then** the other shows the change within `1 s` and keeps its current image if that image still exists.
5. **Given** a file was trashed in window 1 and another file was renamed in window 2, **When** the user presses `⌘Z` in window 1, **Then** only the trashed file is restored.
6. **Given** a file operation running in window 1, **When** the user opens the File menu in window 2, **Then** file-changing commands are disabled there with a reason, and browsing still works.
7. **Given** the setting is "New Tab" and a window is open, **When** a folder is opened from Finder, **Then** it opens as a new front tab in the front window, and the previous tab keeps its state. (Delivered with US2.)
8. **Given** two windows, **When** the user changes the sort order, layout, or card size in one, **Then** the other keeps its own, and a window opened afterwards starts with the changed values.
9. **Given** two windows with the zoom lock on in one, **When** the user zooms there, **Then** the other window keeps its zoom and lock state. After a restart, a new window starts with the last lock state and value, as in `018`.
10. **Given** two windows, **When** the user changes an option in the Settings window, **Then** it applies to both, because Settings belong to the app.

---

### User Story 2 - Tabs (Priority: P2)

As a user comparing folders and archives, I want to open them as tabs in one window and reopen a tab I closed by mistake, so that I can switch between them without losing my place or filling the screen with windows.

**Why this priority**: The main feature of the roadmap milestone. It needs US1.

**Independent Test**: From a folder card, open a folder in a new tab, switch between the two tabs, close one, and reopen it with the shortcut.

**Acceptance Scenarios**:

1. **Given** a browser with folder, archive, and image cards, **When** the user chooses "Open in New Tab" in a card's context menu, clicks the card with the mouse wheel, or `⌥⌘`-clicks it, **Then** the item opens in a new tab placed right after the current one, and the current tab stays in front.
2. **Given** the front window, **When** the user presses `⌘T`, **Then** a new tab opens at the current folder and comes to the front.
3. **Given** several tabs, **When** the user switches tabs, **Then** each tab shows its own image, zoom, scroll position, selection, filter, and Back/Forward history exactly as it was left.
4. **Given** a closed tab, **When** the user presses `⌘⇧T`, **Then** it reopens with the same folder or archive, the same current item, and the same view mode. Repeating the shortcut reopens earlier tabs, up to `10`.
5. **Given** a closed tab whose folder no longer exists or cannot be accessed, **When** the user reopens it, **Then** a localized message says so, no empty tab is left behind, and the next `⌘⇧T` tries the one before it. The same holds for a location that does not answer in time or whose volume is not connected; the message then says that it is not reachable now, and a later `⌘⇧T` tries it again.
6. **Given** a tab playing a video or a slideshow, **When** another tab comes to the front, **Then** the video and the slideshow pause, and no sound comes from the hidden tab. The slideshow and the video continue when the tab returns if they were playing.
7. **Given** a window with tabs, **When** the user presses `⌘W`, **Then** only the front tab closes. Closing the last tab closes the window.
8. **Given** a window with tabs, **When** the user drags a tab out or merges windows with the standard system commands, **Then** the tab keeps its complete state.
9. **Given** "Restore windows and tabs" is on and two windows with three tabs each are open, **When** the user quits and starts the app, **Then** both windows return with the same tabs in the same order, each at its location, current item, and view mode, with the same front tab.
10. **Given** the setting is off (default), **When** the app starts, **Then** it starts as it does today, and no list of open windows and tabs is stored.
11. **Given** a tab showing an image, **When** its title is read, **Then** it shows the folder or archive name and the file name, without the full path.
12. **Given** a sidebar tree folder or a favorite, **When** the user opens its context menu, **Then** "Open in New Tab" is available there too.

---

### User Story 3 - Copy Text from an Image (Priority: P2)

As a user looking at a screenshot, scanned page, or photo of a sign, I want to select and copy the text in the image, so that I do not have to type it again.

**Why this priority**: The most useful of the recognition tools, and independent of tabs.

**Independent Test**: Open an image with known Korean and English text, run "Recognize Text", select part of the result, copy it, and paste it elsewhere.

**Acceptance Scenarios**:

1. **Given** a single image, **When** the user runs "Recognize Text", **Then** found text areas are marked on the image, and the user can select a part of the text or all of it and copy it.
2. **Given** a recognition result, **When** the user copies with nothing selected in it, **Then** all recognized text is copied in reading order with line breaks.
3. **Given** a recognition result, **When** the user zooms, pans, or rotates the view, **Then** the marked areas stay on their text.
4. **Given** an image without text, **When** recognition finishes, **Then** a short localized notice says that no text was found.
5. **Given** a recognition that is still running after `500 ms`, **When** the user waits, **Then** progress is visible, controls keep responding, and `Esc` cancels it.
6. **Given** a recognition is running or its result is visible, **When** the user goes to another image, **Then** the recognition stops, the result disappears, and it never appears over the new image.
7. **Given** an image inside a `.zip` or `.cbz`, **When** the user runs "Recognize Text", **Then** it works the same as for a normal file.

---

### User Story 4 - Read QR Codes Safely (Priority: P3)

As a user viewing an image with a QR code, I want to see what the code contains and choose what to do with it, so that I never open an unknown address by accident.

**Why this priority**: Smaller audience than text recognition, and it shares the same result display.

**Independent Test**: Open images with a web-address code, a plain-text code, and a code with an unsafe address type, and check the offered actions for each.

**Acceptance Scenarios**:

1. **Given** an image with a QR code, **When** the user runs "Read QR Code", **Then** the code is marked on the image and its complete content is shown as text with a Copy button.
2. **Given** a code with an `http` or `https` address whose host is not a number in disguise (such as `http://2130706433/`), **When** its content is shown, **Then** an "Open in Browser" button is offered. Pressing it shows a confirmation with the complete address and its host name, and Cancel is the default choice.
3. **Given** a code with any other text, address, or address type, **When** its content is shown, **Then** only Copy is offered.
4. **Given** an image with several codes, **When** recognition finishes, **Then** each code is marked and can be chosen separately.
5. **Given** any code, **When** it is read, **Then** nothing is opened, copied, or sent until the user chooses an action.
6. **Given** an image without a QR code, **When** recognition finishes, **Then** a short localized notice says that no code was found.
7. **Given** a code whose content is not text, **When** recognition finishes, **Then** a localized notice says that a code was found but its content is not text, and neither Copy nor "Open in Browser" is offered for it. Codes with text in the same image are shown as usual.

---

### User Story 5 - Always on Top (Priority: P3)

As a user drawing or writing from a reference image, I want to keep the viewer above other apps, so that the image stays visible while I work.

**Why this priority**: Small and independent, useful to a specific group.

**Independent Test**: Turn on "Always on Top", click a window of another app over the viewer, and confirm that the viewer stays visible.

**Acceptance Scenarios**:

1. **Given** a viewer window, **When** the user turns on "Always on Top" in the menu, **Then** it stays above normal windows of other apps, and the menu item shows a check mark.
2. **Given** two windows, **When** the option is on for one, **Then** the other behaves normally.
3. **Given** a window with the option on, **When** its tab changes, **Then** the option stays on for the whole window.
4. **Given** a window with the option on, **When** it enters and leaves fullscreen, **Then** fullscreen works as before and the option is active again afterwards.
5. **Given** the option was on, **When** the app starts again, **Then** it is off.

### Edge Cases

- **File operation running**: While a Trash, Move, Copy, grouping, tagging, or Undo runs in one tab, file-changing commands in every other tab and window are disabled with a localized reason, so two operations never touch the same files. Browsing in other tabs keeps working.
- **Closing a tab during its file operation**: The tab stays open until the operation has ended safely, as quitting does in `018` (cancel and roll back; Undo and tagging finish). Closing other tabs is not affected. Quitting ends the operation first, whichever tab owns it.
- **Change while a Trash confirmation is open**: Pressing the confirm button checks again. If another operation is running, nothing is moved and the reason is shown. If the items changed, the app asks again with the new items and count, or closes the confirmation when none is left.
- **Change while a rename prompt is open**: The prompt belongs to the file it was opened for and never moves to another one. If that file is trashed or moved from another tab, the prompt closes with a localized message and nothing is renamed. If it is renamed there, the prompt stays, keeps the typed text, and renames the same file.
- **Change while the New Folder from Selection prompt is open**: Confirming checks the files again. If any of them is gone or renamed, nothing is moved, the prompt closes, and a localized message says why.
- **Unanswered prompt**: A confirmation, rename, or password prompt belongs to its tab. It blocks commands only in that tab and is still there when the user returns. One exception: the question for opening an address belongs to a recognition. It closes with it and opens nothing when its tab is hidden (FR-011), when its picture is trashed, moved, or renamed in another tab, and when its picture is no longer listed. Blocked is every command that changes what the tab shows or changes files, from a menu, a shortcut, or a control behind the prompt, also while the prompt does not have the keyboard focus and also through VoiceOver, which reaches only the prompt. `Esc` cancels every prompt, also without the focus. New Tab and Reopen Closed Tab wait as well. What was already on its way to another location when the prompt opens is given up: an archive that is still being read, and a command that still looks for the next folder or archive. The tab keeps what it shows, also after the prompt is answered, and a localized message says what was given up. An arrow key that would only have shown the hint at the last or first picture says nothing. Only the question after a wrong password opens by itself, so it gives nothing up: it waits for the opening or the look that is on its way, and comes when the locked archive is still shown afterwards and its picture still cannot be opened. A running slideshow stops and does not start again by itself, and no video starts behind the prompt, also not one that was playing when its tab was hidden. Settings, fullscreen, and Always on Top stay available, and so does opening something with Open…, by dropping it, or from Finder; in a tab that then shows something else, the prompt closes as described below. A prompt closes earlier only when its file (rename) or the tab's own folder, archive, or file is gone, as described above and below, or when the tab starts to open another folder, archive, or file. It then closes without doing anything, also if that opening fails, and never acts on files of the new location. When the app itself lists the same location again, as after a change in Settings, the prompt stays, but it never acts on a file that is no longer listed: a rename prompt closes with a localized message, and the others check their files when confirmed, as described above. When the user opens the location that is already shown, it counts as opening and the prompt closes.
- **Another file takes the name**: A confirmation, a New Folder from Selection prompt, and an Undo step belong to their files, not to the names. If a file is trashed, moved, or renamed from another tab, or is lost from its place when an operation of the same tab fails and cannot be rolled back, it counts as gone for them, even if another file has its name now, and that other file is never touched. It counts again only when the operation that took it away is undone. Undo of any other operation can bring a different file to the same place, and that file does not count. The selection and the card highlighted with the arrow keys follow the same rule: a file, folder, or archive that is trashed or moved, from this or another tab, by an operation or by its Undo, or that is lost in such a failed operation, leaves both at once, also in a hidden tab, and does not come back into them by itself. A file that is renamed stays selected and highlighted under its new name. When nothing is selected or highlighted any more, a file command is about the current item again, as in `018`.
- **Details of a file**: The color tags, size, dates, and video duration shown for a file, and the filter and sort order that use them, belong to the file, not to its name: a file that gets the name of another one, or that has the same name in another folder, is never shown with the details of the other file, and a renamed file keeps its own. A video card on screen shows its duration again after the app has listed the folder again. The tag filter finds every file whose card shows the tag, also when the tag was given in Finder before the folder was opened. For files of listed subfolders, modification dates and tags given outside the app are not shown, as today.
- **Folder card previews**: The pictures on a folder card are the first images directly in that folder, in their order, whichever is read first. When an image in the folder comes, leaves, or gets another name, in any window or tab, the card follows within the time of FR-004.
- **Deleted current folder**: If a tab's folder, open archive, or single opened file is trashed or moved from another tab, that tab shows a localized message and offers the nearest existing parent folder. It never shows stale files as usable. When the operation that took the item away is undone, the tab opens it again in the same way as before, at the item it showed, or at the first item if that one is gone, and still has its Undo step. A different folder, archive, or file that gets the same name does not count as the return. While the item is missing, `⌘Z` is disabled in that tab, so a failed Undo cannot use up the step. The selection is not kept. A single file renamed from another tab stays open under its new name. The app does not rename folders or archives.
- **Opening takes time**: While an archive is still being read, the tab keeps showing what it showed. Browsing works. Opening a prompt gives the opening up, as "Unanswered prompt" describes. A file operation of that tab, including Undo, is refused with a localized message until the opening has ended, and it is not queued. Other tabs are not affected. When the reading takes longer than `1 s`, the tab says that the archive is being opened and offers a Cancel button. Cancelling ends the opening, and the tab keeps what it shows, as after a failed opening. Closing the tab, `⌘T`, and the saved list of windows and tabs use the location that the tab shows, not the one that is being opened. A tab that has shown nothing yet, such as a new background tab or a restored one, counts with the location that it was made for. If the user opens something else meanwhile, the last opening wins, and the earlier one changes nothing any more. A command that still looks for the next folder or archive counts as earlier too; a file operation of the tab also ends it, without a message, and so do a text field that has the keyboard focus when the location is found, and another picture that is shown by then when it was an arrow key at the last or first one. If the archive is trashed or moved from another tab meanwhile, the tab shows the state of "Deleted current folder", never the archive. If opening a folder or an archive fails, the tab keeps what it showed, with its folder access, its archive password, and its Undo step; only its prompts are closed.
- **Undo after closing**: Each tab has its own single Undo step. Closing the tab discards it, and reopening the tab does not bring it back. Opening another folder, archive, or file in the tab discards it too, as today. When the app itself lists the same location again, the step stays. If some files of the step are gone, `⌘Z` restores the others and says which ones it could not restore. If the step is about one file and that file is gone, nothing changes, a localized message says so, and the step stays. Files already in the Trash stay there.
- **Password-protected archives**: A reopened tab asks for the password again. Passwords are never kept for closed tabs.
- **Restoring at start**: A saved tab whose location is missing or inaccessible is skipped, and one localized notice gives the number of skipped tabs. If nothing can be restored, the app starts as it does without the setting. If the location of a restored tab goes away after the start but before the tab is first shown, the tab stays and shows the missing-folder state when it is shown. When it exists then but can no longer be read, the tab stays as well, and the text says that it cannot be opened, not that it was moved or is missing. A location is inaccessible when it exists but cannot be opened for reading. A location that does not answer in time, such as a folder on a network volume or in iCloud Drive, does not delay the start: its tab stays, is not counted, and is checked again when it is shown. The same holds for a location on a volume that is not connected; the start connects no volume and asks for no password. While a shown tab waits for its location, it says in words which location it waits for. If the location still does not answer when its tab is shown, or its volume is still not connected, the text says that it is not reachable now, not that it is missing or cannot be opened. The tab opens it as soon as it answers, or when the tab is shown again with the volume connected. With more than `40` tabs open at quit, the rest are not saved, and the same notice includes their number. A damaged saved list is ignored. Items opened from Finder at the same moment open in addition to the restored ones and come to the front.
- **Many tabs**: Opening tabs is not limited in number, but hidden tabs must not keep full-size images in memory (FR-011).
- **Locks**: Each tab has its own rotation lock, zoom lock, and locked values. Zooming or rotating in one tab never changes the locked value of another. A new tab starts with the last saved lock state and values.
- **Other viewing options**: Wheel mode, wheel sensitivity, gestures, edge click, tooltips, thumbnail strip mode, HDR display, and filename sort order stay app-wide. Changing one of them in a toolbar or menu changes every window and tab.
- **Subfolder listing**: The option in Settings stays app-wide. Changing it lists the folder of every tab again; a hidden tab does so when it returns. The same holds for every other option that needs a new listing. Each tab keeps its current item and its selected items as far as they are still listed, and its Undo step in any case. If the current item is no longer listed, the item now at its place is shown, or the last one. Open prompts follow "Unanswered prompt". Changing the filename sort order in a toolbar clears the selection only in that tab, and changing it in Settings clears it in every tab, as in `018`. When a folder change turns subfolder listing off, because it is not kept across folders, that affects only the tab that changed folder.
- **Opening several items from Finder**: Selecting several folders or archives opens each one in its own window or tab, following the setting in FR-003. Several images from the same folder open once.
- **App not running**: Opening a folder starts exactly one window that shows it, with no extra empty window (`PR #25` behavior is kept).
- **Window tabs preference**: If the system setting "Prefer tabs when opening documents" is "Always", new windows may appear as tabs. Each still has its own session. PR ① keeps all windows separate, and joining them as tabs starts with PR ②.
- **Always on Top when tabs move**: A tab dragged out into its own window keeps the state of the window it left. A tab that joins another window takes the state of that window. Every other new window starts with the option off.
- **First recognition after installation**: The system prepares recognition once, which can take about 15 seconds. After `3 s` the progress says that recognition is being prepared. It can be cancelled, and browsing keeps working.
- **Animated images and videos**: Recognition uses the frame on screen for animated images and pauses the animation while the result is visible. It is unavailable for videos and in the browser grid.
- **Very large or unusual images**: Recognition may use a reduced copy of a very large image. It never exceeds the existing image limits and never crashes on extreme sizes or aspect ratios.
- **Hostile code content**: Control characters, line breaks, and text-direction marks in QR content are shown visibly or removed. Addresses with look-alike characters are shown in their encoded form. Content longer than `4,096` characters is shortened on screen but copied completely.
- **Code without text**: A QR code can hold bytes that are no text. The app never guesses a content for it. It is not reported as "no code found", but with the notice of US4 scenario 7.
- **Text field focus**: `⌘T`, `⌘⇧T`, and the recognition commands do nothing while a modal prompt is open in that tab. Copying in a focused text field always copies from the field.

## Requirements *(mandatory)*

### Functional Requirements

**Independent sessions**

- **FR-001**: Every window and tab MUST have its own session: folder or archive, current item, view mode, zoom, pan, rotation, rotation and zoom locks with their locked values, scroll position, sort key and direction, browser layout, card size, filter, selection, sidebar state, and Back/Forward history. An action in one MUST NOT change another.
- **FR-001a**: The last chosen sort key and direction, browser layout, card size, and rotation and zoom lock state with values MUST be saved as the defaults for new windows and tabs, and MUST NOT change open ones. Options changed in the Settings window MUST apply to every window and tab. The thumbnail strip mode, HDR display, and filename sort order (natural or plain) are app-wide too, wherever they are changed, including the toolbar and menus.
- **FR-002**: Menu commands and shortcuts MUST act only on the front tab of the front window, and their enabled state and check marks MUST describe that tab.
- **FR-003**: Opening a folder, archive, or image from Finder, the Dock, or another app MUST show it in a new window or a new tab, as chosen in Settings ("Open items from Finder in": New Window / New Tab, default New Window), and MUST leave existing windows and tabs unchanged. A new tab MUST open in the front window and come to the front. When no window is open, a new window MUST be used. When several folders or archives are opened at once, each MUST get its own window or tab, up to `10` at once, and a localized notice MUST give the number not opened (today only the first one opens). A location that is already open MUST open again in the same way. "Open…" and drag and drop into a window MUST replace the content of that window's front tab (existing behavior).
- **FR-004**: After a file change made in one tab, every other visible tab that shows the affected folder MUST show the result within `1 s`. A hidden tab MUST show the current files when it returns, before any file command is enabled in it. The tab that made the change MUST show the result within `1 s` too, including files that it moved or copied into a subfolder that it lists, and MUST NOT keep an item at a place that the item has left. In every tab, a listing that was read before a file change MUST NOT replace the newer list. This holds for folder and archive cards too: when several listings overlap, the one that started last MUST be shown. The pictures on a folder card MUST follow a change inside that folder in the same way.
- **FR-005**: Only one file-changing operation MAY run in the app at a time. Until it ends, file-changing commands in every other tab and window MUST be disabled with a localized reason, and MUST NOT be queued. They MUST become available again within `1 s` after it ends. Each tab MUST have its own single Undo step, and `⌘Z` MUST undo only the last operation of the front tab. When that tab has none, `⌘Z` MUST do nothing, even if another tab has one.

**Tabs**

- **FR-006**: "Open in New Tab" MUST be available for folder, archive, and image cards, sidebar tree folders, and favorites. With several cards selected it MUST be available for up to `10` items and disabled above that. A mouse wheel click or `⌥⌘`-click on a card MUST open that card, and only that card, the same way and MUST NOT change the selection. Neither does anything on empty space or in single view, and turning the wheel MUST NOT count as a click. `⌘`-click and `Shift`-click MUST keep their `018` selection meaning.
- **FR-007**: A tab opened from an item MUST open in the background, directly after the current tab. `⌘T` MUST open a tab at the current folder in the foreground, or an empty start view when nothing is open.
- **FR-008**: `⌘⇧T` and a menu item MUST reopen closed tabs, newest first, up to `10`, with folder or archive, current item, and view mode. A reopened tab and a `⌘T` tab MUST open directly after the current tab of the front window and come to the front, or in a new window when none is open. Closing a window with several tabs MUST record each of them, so that repeated `⌘⇧T` reopens them, within the same limit of `10`. The list of closed tabs MUST be kept only while the app runs and MUST NOT be saved, whatever the setting in FR-008a.
- **FR-008a**: A setting "Restore windows and tabs" (default off) MUST restore the windows, tab order, front tab, and each tab's location, current item, and view mode after a normal quit. The list MUST be stored only while the setting is on, MUST be erased when it is turned off, and MUST NOT contain passwords, selections, filters, Undo steps, or recognized text. Up to `40` tabs MUST be saved: the front tab of every window first, then the others in order. The next start MUST give the number not saved in the same notice as skipped tabs. Restored entries MUST be validated as untrusted input. Only the front tab of each window loads at start; the others load when shown.
- **FR-009**: `⌘W` MUST close the front tab only. Standard system tab actions (switch, reorder, drag out, merge windows) MUST work and keep each tab's state.
- **FR-010**: A tab title MUST show the current folder or archive name, and in single view the current file name. The full path MUST NOT appear in the title.
- **FR-011**: Hidden tabs MUST stop video, sound, slideshow, thumbnail loading, and recognition, and MUST release full-size images. A returning tab MUST show its image again without a user action. A file operation MUST NOT stop because its tab is hidden.

**Text recognition**

- **FR-012**: "Recognize Text" MUST be available for the current image in single view, from the menu, a shortcut, and the context menu. It MUST run only when the user asks.
- **FR-013**: Recognition MUST support at least Korean and English, including both in one image, without a language choice by the user.
- **FR-014**: Results MUST be shown on the image, follow zoom, pan, and rotation, allow selecting part or all of the text, and support copying as plain text.
- **FR-015**: Recognition MUST be cancellable, MUST keep controls responding, and MUST be discarded when the current item changes. It MUST NOT be offered while two pages are shown side by side.

**QR codes**

- **FR-016**: "Read QR Code" MUST show every code found in the current image with its complete content and a Copy action. For a code whose content is not text, a localized notice MUST say so instead, without Copy or Open.
- **FR-017**: Only valid `http` and `https` addresses MAY be offered for opening, only after a confirmation that shows the complete address and host name with Cancel as the default. The address MUST be handed to the user's default browser, and not to another app that is registered for the site.
- **FR-018**: The app MUST treat recognized content as untrusted. It MUST NOT open, run, save, or copy it by itself.

**Privacy and safety**

- **FR-019**: Recognition MUST run entirely on the device. The app MUST make no network request and MUST NOT gain any new network permission.
- **FR-020**: Recognized text and code content MUST NOT be saved, written to logs, or included in error messages.
- **FR-021**: Recognition MUST read the image only through the app's isolated safe decoder, with the same limits as viewing, and never in the main app. If the file changed after it was displayed, no result MUST be shown.

**Always on Top**

- **FR-022**: "Always on Top" MUST be a per-window menu option with a check mark, off at every app start.

**General**

- **FR-023**: Every new command, notice, and control MUST have Korean and English text in parity and be announced by VoiceOver. Recognized text MUST be readable by VoiceOver.
- **FR-024**: Existing `008`–`018` behavior MUST stay the same in every pull request for a user with one window and no tabs, except where this document states a change. Stated corrections: photos that the camera stored turned or mirrored (EXIF orientation 6, 7, and 8) are shown upright; they were upside down or empty since `008`. And the message that is shown without a picture can be read in the light appearance; it was black on black there. Notices and the message bar follow FR-027, also for messages that are older than this document. The commands named in "Unanswered prompt" are blocked under the older prompts too. VoiceOver no longer reads the arrows between the folders of the path in the toolbar, and it names the fields of the rename and password prompts.
- **FR-025**: The Korean and English roadmap, capabilities, and changelog MUST be updated together: `018` and its follow-up fixes as merged, and `019` as implemented.
- **FR-026**: The app and its helper MUST require `macOS 27.3` or later. The build, every check that runs on `macOS`, the release, and the public documents MUST name the same minimum. The checks of GitHub run on Linux, which does not make Linux a supported system (Constitution "GitHub checks"). The release notes MUST name the Macs and the versions on which the release was tested, the versions that are no longer supported, and what their users can do or keep (Constitution "OS Support Policy").
- **FR-027**: What the app tells the user about an action MUST be true and perceivable. Each point is checked on its own:
  - **(a)** The notice that a folder or an archive was opened appears only when the tab shows it. Before, it also appeared after an opening that had failed or was cancelled.
  - **(b)** Every message of the message bar is announced by VoiceOver, except those of a picture that the slideshow shows by itself. Before, none was.
  - **(c)** The text of the message bar has a contrast of at least `4.5:1` in both appearances. Before, it had `3.2:1` in the light one.
  - **(d)** The message bar has a button that closes it.
  - **(e)** In fullscreen the message bar is visible while the toolbar is hidden. Before, nothing was seen there.
  - **(f)** A name or a message that is shown or announced contains no full path of this Mac and no character that breaks the line or turns the order of the text around. Before, a path with a space or with letters other than `A`–`Z` was not removed completely.
  - **(g)** A picture that was already loading does not take away or replace the message of a file action when it appears or cannot be shown. If it cannot be shown, its own error follows as soon as that message is gone and the picture is still the current one. A picture that the user did not open, because the slideshow went on or the list changed, does not take the message away either. A picture that the user opens and a later command take it away, as before. The error of a picture goes as soon as that picture is no longer the current one, whatever the reason. Before, the message was lost when the picture appeared, also when it named files that were left behind, and the error of a deleted picture stayed over the next one.

### Key Entities

- **Viewing Session**: The complete state of one tab: location, current item, view state, browser state, history, selection, one Undo step.
- **Closed Tab Record**: Location, current item, and view mode of a closed tab. Kept in memory only, at most `10`, with no password.
- **Saved Window List**: Windows with their ordered tabs (location, current item, view mode) and front tab. Exists only while the setting in FR-008a is on.
- **File Operation Lock**: The single file-changing operation that may run in the app, and the session that owns it.
- **Recognized Text**: Text lines with their areas on the image and their reading order, tied to one displayed image.
- **Recognized Code**: The complete content, its area on the image, and whether it is a web address that may be opened.
- **Window Option**: Always on Top state of one window, not saved.

## Success Criteria *(mandatory)*

### Measurable Outcomes

An automated check of a time limit runs alone on a quiet Mac and measures up to three times, because another program can only make a run look slower. The limit is met when one of these runs is within it. Every value is recorded with its attempt, and the limit itself is never raised.

- **SC-001**: In a scripted run with 3 windows and 100 mixed actions in one of them, the other two show zero changes in folder, image, zoom, selection, filter, sort, layout, and card size.
- **SC-002**: Switching to a tab whose image was seen before shows it within `200 ms`, and switching between 10 open tabs for 100 rounds loses no state.
- **SC-003**: With 10 tabs on folders of large photos, memory use is at most `150 MB` above that of a single tab, measured 5 seconds after the last switch.
- **SC-004**: `⌘⇧T` restores the correct location and item in 100% of cases where the location still exists and can be opened for reading.
- **SC-004a**: With restoring on, 100% of the saved tabs (up to `40`) whose location still exists and can be opened for reading return in the right window and order in a run with 3 windows and 20 tabs, and the first image appears no later than `500 ms` after it would without restoring.
- **SC-005**: Text recognition on a 12-megapixel screenshot or scan finishes within `3 s`, and controls respond within `100 ms` meanwhile. The first recognition after installing the app is excluded, because the system prepares it once (measured at about `16 s`). It MUST finish within `60 s` or end with a message. The time limits are judged on the measuring Mac (Mac mini, M1; Constitution "Target Devices"). A pull request that changes recognition records this check or lists it as unverified, and a release needs it. The development Mac only shows regressions. GitHub checks nothing of it, because its virtual machines have no Neural Engine (research R12, R17, R19, R20).
- **SC-006**: On a fixed set of clean Korean and English test images, at least 95% of characters are recognized correctly.
- **SC-007**: On a fixed set of 20 QR test images (rotated, small, several codes), at least 95% of the codes are read, and 100% of the read contents are correct.
- **SC-008**: Across all tests with hostile code contents, zero addresses are opened without confirmation, and zero non-web addresses are offered for opening.
- **SC-009**: Network monitoring during recognition shows zero connections made by the app.
- **SC-010**: Injected failures during a file operation with several tabs open leave zero lost or displaced files, and all tabs show the real folder content afterwards.
- **SC-011**: All existing automated tests pass with a single window, without weakened checks.

## Assumptions

- "다음 마일스톤" means the next entry in the roadmap after `018`, which is `019-tabs-and-vision-tools`. The roadmap marks it optional (P3). Independent windows are added because tabs depend on them.
- The Finder setting in FR-003 is offered once tabs exist (US2). If US1 ships first, items open in a new window.
- A wheel click needs a mouse with a clickable wheel. Trackpad users have `⌥⌘`-click and the context menu.
- After a crash, windows and tabs are not restored, so a file that caused the crash is not opened again automatically.
- Barcodes other than QR, translation, handwriting, searching text across files, exporting text to a file, and automatic recognition are out of scope.
- "Clean" test images for SC-006 are printed or on-screen text of at least 20 pixels in height, without strong perspective or blur. The fixed set is four pages of 1,400 × 700 pixels with 415 characters together (Korean, English, mixed lines, and Korean and English on one page); each page must reach 95%. The English page is also read as a turned photo and the mixed one from a plain and an encrypted archive. Smaller text and reduced copies of very large pictures have tests with limits of their own and are not part of the set.
- The recognition features of the supported system version (`macOS 27.3` and later, Apple Silicon) are sufficient, so no external component is needed. Planning must verify Korean support, sandbox behavior, and network behavior with evidence.
- Opening an address uses the system's normal way of handing it to the browser. The app itself still has no network access. Planning must check this against Constitution Principle VII.
- Signing, notarization, and the remaining manual checks stay in `020`. The performance harness stays in `021`.

## Delivery

- **PR ①**: US1 (FR-001–FR-005). Merges first, because it changes the foundation of the app.
- **PR ②**: US2 and US5 (FR-006–FR-011, FR-022, and the Finder setting of FR-003). Needs PR ①.
- **PR ③**: US3 and US4 (FR-012–FR-021). Needs PR ① and PR ④, not PR ②.
- **PR ④**: How pull requests are checked (Constitution `v6.0.0`, research R16), without any change of the app. Merges before PR ③. It was opened and merged before the move to `macOS 27`.
- **PR for `macOS 27`**: The app, packaging, checks, and public documents move from `macOS 26` to `macOS 27` together (FR-026, research R17). Comes after PR ③ and before PR ⑤ and the next release. It changes no feature.
- **PR ⑤**: A correction to US2 that was found after PR ② had merged: closed and saved locations that cannot be read or do not answer (US2 scenario 5, FR-008a). Comes after the pull request for `macOS 27` and before the next release.
- **PR ⑥**: Corrections of behavior in US1, US2, and US4 that were found after the release `2.0.0-alpha.1`: commands under an open prompt, the notice that something was opened, and the reason of a refusal (FR-004, FR-005, FR-017, FR-024, FR-027 (a)).
- **PR for open prompts**: What was already running when a prompt opened, a jump to another folder, the opening of an archive, or a slideshow, no longer acts behind it (US1, US2, US4, FR-004, FR-017, T170). Merges before PR ⑧.
- **PR ⑦**: Corrections in US1 to US4: a damaged list of saved windows no longer stops the start, a recognition reads only the picture on screen, and a host in the form of a number is not offered for opening (FR-008a, FR-015, FR-017). And corrections of messages in US1 and US2: the text of a tab that waits, and messages that were not announced, not seen in fullscreen, hard to read, lost when a picture appeared, or left over from an earlier picture (FR-004, FR-023, FR-024, FR-027 (b)–(g)). Comes after PR ⑥, so that no untrue message is announced, after PR ⑩, and before the next release.
- **PR ⑧**: The development Mac checks, and GitHub keeps only the governance checks on Linux (Constitution `v7.0.0`, research R19). It changes nothing that a user sees in the app. Merges after the pull request for the unreliable test, or before it when GitHub assigns no Mac to that one within 24 hours, and before PR ⑨.
- **PR ⑨**: The minimum rises from `macOS 27.0` to `macOS 27.3`, the public documents name the three Macs, and the Swift code is linted (FR-026, research R19). It changes nothing else that a user sees. Comes after PR ⑧, because until then GitHub starts the app on `macOS 27.0.1`, which refuses the new minimum, and before PR ⑩.
- **PR ⑩**: The development Mac builds the file of a release, without its local paths, and the launch check proves more than a window (Constitution `v7.0.0`, research R19). It changes nothing that a user sees in the app. Comes after PR ⑨ and before PR ⑦.
- **PR ⑪**: The Mac mini (M1) becomes the fourth target and decides about the limits (Constitution `v8.0.0`, research R20). It changes nothing that a user sees in the app. Comes after PR ⑦ and before the next release.
- **PR for the unreliable test**: Corrects a test of PR ⑥ that failed on `main` by chance (T154), without any change of the app. Merges before PR ⑧, because a broken `main` is corrected first. If GitHub assigns no Mac within 24 hours, it merges right after PR ⑧ instead.
- FR-023 and FR-024 apply to every pull request. Each one updates the documents of FR-025 for its own part, and the first also marks `018` as merged.
- Each pull request can be merged and released alone, except that PR ⑨ waits for PR ⑧, PR ⑩ for PR ⑨, and PR ⑦ for PR ⑩, and that nothing is released between PR ⑧ and PR ⑦. Work on the next one continues while the checks of the previous one run.
