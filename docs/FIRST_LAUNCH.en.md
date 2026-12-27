**언어 / Language**: [한국어](FIRST_LAUNCH.md) | **[English](FIRST_LAUNCH.en.md)**

# First Launch Guide

## Opening the downloaded app the first time

You need an Apple Silicon Mac with `macOS 27.3` or later. `macOS 27.0`–`27.2` still has vulnerabilities in reading images, so an update is recommended; without it you can keep `2.0.0-alpha.1`. From the next release on, the app is checked on the MacBook Pro 14-inch (M5) and the Mac mini (M1), and on the MacBook Neo only when it is available. It is not checked on a MacBook Air or any other Mac. The released app is not notarized by Apple, so macOS blocks it at first. Follow these steps only for a file from the releases of this repository.

1. Open the DMG and move `ImageViewer` to the **Applications** folder.
2. Open the app. When a warning says that the app cannot be checked, click **Done**. Do not click **Move to Trash**.
3. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**.
4. Click **Open** in the prompt that follows. From then on the app opens normally.

A Mac managed by a company or school may not allow this. Source: [Apple Support](https://support.apple.com/en-us/102445). An app you built yourself does not need these steps.

## Getting started

1. **Opening images, archives, and videos**: Open images, `.zip`/`.cbz` archives, or `.mp4`/`.mov`/`.m4v` videos via Finder **Open With**, `⌘O`, or window/Dock drag-and-drop. Opening a single image or video starts in **single-file mode** under App Sandbox.
2. **Sibling media & folder navigation**: Click **Grant Parent Folder Access…** in the top banner to approve the parent folder and unlock previous/next navigation (`←`/`→`), the Grid & Waterfall browser (`⌘G`), and sibling folder jumps (`⌥←`/`⌥→` or mouse side buttons).
3. **Archives & file organization scope**: `.zip`/`.cbz` archives open strictly read-only (animated image playback, Copy Image, and Reveal parent archive in Finder supported). Explicit user-initiated Trash movement, Rename, Move/Copy, Create Folder, and Finder color tag writes apply only to regular files and folders inside authorized folders.
4. **Ad-hoc signing note**: Ad-hoc signed builds change CDHash on rebuild/update, invalidating stored folder bookmarks; re-select the folder when prompted. All releases so far are ad-hoc builds.
