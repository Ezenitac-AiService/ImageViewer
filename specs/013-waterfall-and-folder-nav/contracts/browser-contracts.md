# Contracts: Waterfall/Grid Browser & Folder Nav (`013-waterfall-and-folder-nav`)

## 1. Recursive Enumeration Contract (`FR-004`, `P2`)

- `DirectoryEnumerator.enumerateImages(in:sortMode:recursive:maxDepth:maxEntries:)`
- Defaults: `recursive: false`, `maxDepth: 8`, `maxEntries: 10_000`.
- Rejects symlinks (`isSymbolicLink == true`) at both file and directory level; relative path IDs (`vol1/001.jpg`) when `recursive == true`.

## 2. Sibling Folder Navigation Contract (`FR-003`, `R1`)

- Never ascends above `authorizedParentRootURL`.
- If `authorizedParentRootURL == nil` or no sibling folder exists inside root, returns `nil` and displays localized guidance (`error.folderJumpNeedsParent`).

## 3. Modal Guard Contract (`FR-006`, `C1`)

- Disable `⌘G`, `⌥←`, `⌥→` menu commands and guard model actions while `isTrashConfirmationPresented || isArchivePasswordPresented`.
