# Contracts: `019` Sessions, Tabs, Restoring, Recognition

Behavioral contracts that tests MUST assert. Types are defined in [data-model.md](../data-model.md).

## C1. Isolation (FR-001, SC-001)

- Any action in session A leaves these of session B equal: location, item, mode, transform, locks,
  scroll, sort, layout, card size, filter, selection, sidebar, history, Undo.
- A Settings change is visible in every session. So is a change of the thumbnail strip mode, HDR display, or
  filename sort order from a toolbar or menu. A filename sort order changed from a toolbar or menu clears the
  selection only in its own session; changed in Settings, it clears the selection in every session. A per-tab
  change is visible only in its session and in sessions created afterwards.

## C2. Routing (FR-002)

| Input | Goes to |
|-------|---------|
| Menu command, shortcut | `FrontSession` |
| Key, mouse button, wheel click | session of the event's window; none for Settings and panels |
| Fullscreen notification | session of that window |
| Command that changes what the tab shows or changes files, while a prompt is open in the front tab; also New Tab and Reopen Closed Tab | nothing: its menu item is disabled, and its shortcut does nothing, whatever has the keyboard focus. `Esc` cancels the prompt in any case; its other keys work while it has the focus |
| Control behind an open prompt (toolbar, filter bar, sidebar, cards, thumbnail strip, message bar, recognized text and codes on the picture), with the pointer, the keyboard, or an assistive technology | nothing: it is disabled, and assistive technologies reach only the prompt in that tab. The tabs of the window stay usable. After the prompt has closed, everything is reachable as before |
| Open…, dropping something, or opening from Finder, while a prompt is open | opens as usual; a prompt of a tab that then shows something else closes (C4) |
| No viewer window open | only Open…, New Tab, Reopen Closed Tab, Settings, and Quit are enabled |

## C3. Opening (FR-003)

| Request | Result |
|---------|--------|
| 1 folder, archive, or image from Finder | 1 new window, or 1 new front tab by `finderOpenTarget` |
| Several folders or archives | one window or tab each, at most `10`; one notice gives the number not opened |
| Several images from one folder | one window or tab |
| A location that is already open | opens again; no jump to the existing one |
| One image file | single-file mode; neighboring files are not read until the user allows the folder |
| System setting "Prefer tabs" is "Always" | PR ①: separate windows. From PR ②: new windows may join as tabs; each keeps its own session |
| App not running | exactly the requested windows, no empty one |
| `Open…`, drop into a window | replaces the front tab's content |

## C4. File operations (FR-004, FR-005, FR-027)

- While the lock is held, `canPerform` of every file-changing command is `false` in other sessions, and a
  localized reason is available. Browsing commands stay enabled.
- The lock is free again after success, failure, cancel, failed rollback, and closing the tab.
- `⌘Z` changes only the front session's last operation, or nothing. Opening another folder, archive, or file discards
  the session's Undo step, also when the user opens the location already shown. When the app itself lists the same
  location again, the step stays, and so do the current item and the selected items that are still listed.
- Confirming a Trash checks the lock and the items again. A held lock moves nothing and shows the reason;
  changed items lead to a new confirmation.
- A rename prompt keeps its file. If the file goes away elsewhere, the prompt closes with a message; if it
  is renamed elsewhere, the prompt follows it. No other file is ever renamed.
- Confirming New Folder from Selection checks the files again. If any is gone or renamed, nothing moves and
  the prompt closes with a message.
- A Trash confirmation, a New Folder prompt, and an Undo step act only on their own files, never on another file that has the
  same location by now. A file that was removed or renamed elsewhere, or that a failed
  rollback of the session itself left in another place, counts as gone. It counts again only when Undo
  elsewhere reverses the same operation and really puts the file back (`FileWatch`).
- A selected or highlighted file, folder, or archive that is removed, by the session itself or elsewhere, by an operation or by its Undo, or
  that is lost in a failed rollback, leaves the selection and the highlight at once, before the list or the cards are read again, and
  gets neither back when any item gets its location. A renamed file keeps both under its new name. With nothing selected or
  highlighted, file commands act on the current item, never on the item that took the name.
- `⌘Z` restores the files of its step that are there and reports the others. A step for one file that is gone changes
  nothing, gives a message, and stays.
- A listing that was read before a file change, of the session itself or of another one, never replaces the newer list.
- The same holds for folder and archive cards. Of several overlapping listings the one that started last is shown, and it is never
  dropped because an older one ended first.
- The pictures on a folder card are the first images directly in the folder, in their order. After a change inside the folder
  they are replaced at once when the new ones are there; pictures read for an older state are dropped.
- Tags, size, dates, and the duration of a video belong to the file, not to its name. They leave with a removed file, follow a renamed one, and are never
  shown, filtered, or sorted for another file with that name, also not after another folder was opened. The tag filter finds exactly
  the files whose cards show the tag. After a new listing, a video card that stayed on screen shows its duration again.
- A listing after a file change, of the session itself or of another one, does not end the reading of capture dates: the order by
  capture date is still applied once, when all dates are there, and dates already read are kept.
- The session's own list shows its operation too: files moved or copied into a listed subfolder appear there, and after Undo every
  listed file exists and is listed once.
- While an archive is being read, `beginFileOperation` of that session fails with its own message, also for Undo, and nothing moves.
  Opening a prompt gives the reading up, and a look for the next folder or archive too: the location stays, also after the prompt is
  answered, and a localized message says so, which stays when the picture behind the prompt is decoded late. A press that would
  only have shown the hint at the boundary is given up without a message. A look also ends without a message by a later opening, by a
  file operation, by a text field that has the focus when the look ends, and, for a press at the boundary, by another picture. The
  prompt after a wrong password opens by itself and gives nothing up: it waits until no opening and no look is left, and does not
  come when the tab shows something else by then.
  `beginFileOperation` works again as soon as the reading succeeds, fails, or is
  given up. Of several openings the last one wins: an earlier one changes neither the content, folder access, password, Undo
  step, nor history. An archive that goes away while it is read, for the first time or when it returns after Undo, shows the
  missing-folder state.
- An archive that is still being read after `1 s` shows a localized notice with a Cancel button, announced by VoiceOver. It covers no
  control and blocks no browsing. It disappears when the opening ends in any way.
- An opening that fails or is cancelled leaves content, folder access, password, Undo step, and file details as they were, for a folder
  and for an archive. The notice that a folder or an archive was opened appears only when the session shows it. An archive that
  asks for its password counts as shown.
- A refused file command shows the reason that holds: another window changes files, an archive is being opened, or the list is being
  updated. It can be read in fullscreen too, also while the toolbar is hidden.
- The text of the message bar has a contrast of at least `4.5:1` in both appearances, in the window and over any picture in fullscreen. A message stays
  until it is closed with its button or replaced, or until a picture that the user opens or a later command takes it away, as before. A picture whose decoding began before the message, and one that
  comes by itself (slideshow, changed list, tab that is shown again), do not take it away, and neither does the missing-folder state. The same holds for videos. If such a picture cannot be shown, its error waits and appears when the message is gone, as long as the picture is still the current one. The error of a picture that was already shown comes back in the same way and is not announced again, also not when another window renames the file.
  The error of a picture goes as soon as that picture is no longer the current one, also when no picture follows. In fullscreen it lies below the `12 pt` at the top edge that show the
  toolbar, covers neither the lock indicator nor the Info HUD, and lets the pointer through beside it. It is at most `120 pt` high and scrolls beyond that, so that every name in it can be read. Its button gets the keyboard focus only by `Tab`, never because a window opens; while it has it, `Space` and `Return` close the message.
- Every message of the message bar is announced by VoiceOver once each time an action causes it, also when the text is the same as before.
  Drawing it again or changing the language announces nothing, and neither does a picture that the slideshow shows by itself. A message of a hidden tab is announced when the tab is shown, if it is still there and was not announced before. Of many names the announcement says the first `5` and the number of the others.
- A message that is shown or announced contains no full path of this Mac, whatever letters and spaces the path has: everything up to its last `/` is replaced. Directly after a letter, a closing bracket, or another sign that a folder name can end with, a path is known by `/Users/`, `/Volumes/`, `/var/`, `/tmp/`, or `/Network/`, below which names of the user stand; what stands before that and other paths stay there. If a
  message has several paths, the text between them may go too. A counter such as `3 / 10` stays.
- A name from the disk, an archive, or a saved file that is shown or announced contains no control character (U+0000–U+001F, U+007F–U+009F), no line or paragraph
  separator (U+2028, U+2029), and no explicit directional formatting character (U+202A–U+202E, U+2066–U+2069), so it can neither break a message nor
  change the order in which its text is shown. Everything else stays, also U+200E, U+200F, and the joiners that emoji and some scripts need. The name on the disk does not change.
- When a session's own folder, archive, or single file goes away, every open prompt of that session closes,
  including the archive password prompt, and a typed password is forgotten.
- When a session starts to open another folder, archive, or file, every open prompt closes and nothing is done, also
  if that opening fails. A confirmation acts only on the files it was opened for, compared by their full location and
  not by name, and still the same files (see above). The location already shown counts too when the user opens it. When the app itself lists the same
  location again, the prompt stays. If the file of a rename prompt is no longer listed, that prompt closes with a
  message. A Trash or New Folder confirmation treats an item that is no longer listed as gone, and says that it
  is no longer in the list, not that the file is missing.
- A session whose own folder, archive, or single file goes away shows the missing-folder state. When the
  item itself returns, because Undo elsewhere reverses the operation that took it away, and not when another item gets its location, it opens again with the same media kind, folder access, and Undo step, at the item
  it showed, or at the first item if that one is gone. Until then `canPerform` of Undo is `false` there. A single
  file renamed elsewhere is followed instead.
- A hidden session applies a `FolderChange` at once only to its own location, its current item, its
  selection and highlighted card, its file details, the files of every open prompt, the files of its Undo step, and the archive that it was opening, without reading the disk or loading anything. It rescans its list when
  it returns, and its file commands stay disabled until the list is current. The same holds when an app-wide option
  that needs a new listing changes: subfolders, filename sort order, or folder preview.
- A `FolderChange` for up to `10,000` items reaches other visible sessions within `1 s` and never blocks controls
  for more than `100 ms`, however many tabs show the folder. The result of a batch with more than `500` files reaches one session after
  the other, visible ones first, and the main actor is free in between. The operation holds the lock until all of them have it.
- A Trash, Move, Rename, or Undo that fails while the current picture is still being decoded lets the decoding go on, and an animated picture too. The picture before it never stays on screen for the current item.
- An injected failure at any item leaves no file lost or displaced, and every tab shows the real folder
  (SC-010).

## C5. Tabs (FR-006–FR-011)

- `addBackgroundTab` puts the tab directly after the current one and keeps the current one in front.
- Wheel click and `⌥⌘`-click open only the clicked card and do not change the selection. The wheel's
  rotation never opens a tab.
- Reopening follows closing order and restores location and item every time the location still exists and can be opened for reading (SC-004). An unavailable location, also one that exists but cannot be opened for reading, shows a message and creates no tab. The message tells "cannot be found", "cannot be opened", and "not reachable now" apart. A location that is not reachable now creates no tab either, but its record is kept for a later `⌘⇧T` (data-model.md §3).
- A reopened tab and a `⌘T` tab open directly after the current tab of the front window and come to the
  front, or in a new window when none is open. Closing a window with several tabs records each of them, so
  repeated `⌘⇧T` reopens them, within the limit of `10`.
- Title: `folder` or `folder — file`. Never contains `/`-separated parent folders.
- A hidden tab has no player, no browsing, loading, or recognition task, no full-size image, and empty thumbnail caches. Its
  own file operation runs to its end.

## C6. Restoring (FR-008a)

- Setting off: the file does not exist or holds an empty list, before and after a quit.
- Setting on, normal quit: windows, order, front tabs, items, and modes return (SC-004a). With 41 tabs, 40 return, every front tab among them, and one notice gives the number `1`.
- If the location of a restored tab goes away after the start but before the tab is first shown, the tab
  stays and shows the missing-folder state when it is shown. When it exists but cannot be read any more, the same view says that it cannot
  be opened, not that it was moved or is missing (Constitution VII "Honest Outcomes"). A location that cannot be read at the start is skipped and counted.
- A location that does not answer blocks neither the start nor the controls. Its tab stays, is not counted, and is checked again when it is shown. The same holds for a location on a volume that is not connected; the start never connects one. If it is still not reachable when it is shown, the tab says so, and not that it is missing or cannot be opened. It opens the location when a late answer comes, or when it is shown again and the location is there (data-model.md §3).
- While a shown tab waits for its location, a text names the location (from `200 ms` on). VoiceOver announces it after `1 s`, once for each wait, with low
  priority like every announcement of work that is still running (an archive being opened, a recognition), so that it never holds back the result. When the missing-folder state is
  already shown and the location is checked again, that state stays, without the text and its announcement.
- Items opened from Finder during restoring open in addition and come to the front.
- A quit waits at most `2 s` for all locations together. A tab whose location has not answered by then, or gives no new bookmark, is saved with the bookmark of the last run, unless the user has opened that location anew since, because another folder can have had its path; without one it is not saved and is counted.
- After start the stored list is empty until the next normal quit, so a crash restores nothing.
- Only an ordinary file is opened as a file. A named pipe, a device, or a socket is refused at once, from the saved list, by dropping, and from Finder, and the tab goes on showing other pictures.
- Hostile files (over `256 KB`, wrong version, bad JSON, symlink, `..` paths, absolute paths, index out of
  range, `10,000` tabs, an `omittedCount` of any size, a `relativePath` of 40,000 parts) never crash, never open anything outside a granted root, and never block start.

## C7. Helper interface (FR-019–FR-021)

Added to the decoder protocol:

- `recognizeText(generationID, fileHandle, source, frameIndex, reply)`
- `readQRCodes(generationID, fileHandle, source, frameIndex, reply)`

`source` is a plain file or an existing archive entry descriptor with its password, as for decoding.

Rules:

- Input is a read-only file handle, as for every existing helper call (Constitution VII): no path, no
  picture data. Format, byte, and pixel limits are those of `decodeFrame`.
- A file whose size or modification time differs from the displayed image gives "the image has
  changed", never a result.
- The reply is size-limited JSON (`data-model.md` §4). The app checks generation, counts, lengths, and
  that boxes are finite and inside `0…1`, and drops an invalid reply as a whole.
- A code whose content is not text is only counted (`RecognizedCodesReply.unreadableCount`). It counts as found, so no enlarged second try follows.
- Time limit `60 s`, no automatic retry. Cancel and timeout do not disturb decoding in any tab.
- The helper never ends itself. A recognition that macOS never ends could therefore hold up later ones until the app is started again. This was not
  seen with the interface in use and is a known limit (R12).
- The helper's entitlements do not change, and no connection is made during recognition (SC-009).

## C8. Results on screen (FR-012–FR-016)

- After `500 ms` progress is visible, after `3 s` it says the feature is being prepared, and `Esc`
  cancels at any time.
- For every zoom, pan, and quarter turn, a box covers the same pixels of the image.
- `⌘C` copies the selection, or everything, while a text result is shown, and the complete content of the
  chosen code while QR codes are shown. A focused text field keeps `⌘C`.
- Opening another location puts a recognition, its result, and the old picture away, also for a folder without images, for a video, and
  for an archive that asks for its password. An opening that fails or is cancelled keeps them. An archive without images cannot be opened, so it fails.
- A recognition starts only when the picture on screen belongs to the current entry. A result is never shown over another picture, also not between two entries of one archive.
- While two pages are shown side by side, no recognition is offered, and a result that is shown ends when the second page appears.
- A recognition that is cancelled before its connection exists opens none.
- An animated image shows the frame that was read until the result is closed.
- Recognized content never appears in logs, error messages, settings, or `windows.json`.

## C9. QR actions (FR-016–FR-018, SC-008)

| Content | Copy | Open in Browser |
|---------|------|-----------------|
| `https://example.com/a` | yes | yes, after confirmation |
| `HTTP://EXAMPLE.COM` | yes | yes, after confirmation |
| `https://user:pw@example.com` | yes | no |
| `https:///path`, `https://` | yes | no |
| `javascript:`, `file:`, `data:`, `tel:`, `mailto:`, custom schemes | yes | no |
| An address with a space, a control or invisible character, a backslash, or an encoded host (`https://%65vil.com`) | yes, unchanged | no |
| A host that ends in a number, also before a final dot, and is no ordinary IPv4 address: `http://2130706433/`, `http://0x7f000001`, `http://0177.0.0.1/`, `http://127.1/`, `http://127.1./`, `http://127.0.0.1./` | yes, unchanged | no |
| `http://127.0.0.1/`, `http://[::1]/`, `http://example.com./` | yes | yes, after confirmation |
| Text with line breaks or direction marks, also around an address | yes, unchanged | no: the whole content has to be one valid address |
| Bytes that are no text | no; a notice says so | no |

- The confirmation shows the complete address and the encoded host, and `Return` cancels.
- The address opens in the default browser, never in another app of the site. Without a browser, or when opening fails, a notice says so.

## C10. Always on Top (FR-022)

- Every tab of the window has the same level. Joining, leaving, or fullscreen never leaves a mixed
  group. A tab dragged out keeps the state of the window it left, and a tab that joins another window takes
  the state of that window. Every other new window and every app start begin with the option off.
