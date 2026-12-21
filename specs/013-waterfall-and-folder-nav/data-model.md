# Data Model: Waterfall/Grid Browser & Folder Nav (`013-waterfall-and-folder-nav`)

## 1. `BrowserViewMode` & `BrowserLayoutStyle` (`ImageViewerCore/Domain/BrowserModels.swift`)

```swift
public enum BrowserViewMode: String, Equatable, Sendable {
    case singleImage
    case browser
}

public enum BrowserLayoutStyle: String, Codable, CaseIterable, Equatable, Sendable {
    case grid      // default (Q1: A)
    case waterfall
}
```

## 2. `MasonryColumnDistributor` (`ImageViewerCore/Domain/BrowserModels.swift`)

- Input: `[ImageEntry]`, `aspectRatios: [String: Double]` (defaults to `1.0`), `columnCount: Int` (`>= 1`), `columnWidth: Double`, `spacing: Double`.
- Output: `[[ImageEntry]]` distributed greedily into the shortest cumulative column height.
- Column count helper: `columnCount(forWidth: Double, minCardWidth: Double = 180) -> Int` clamped into `1...8`.

## 3. `SiblingFolderNavigator` (`ImageViewerCore/Session/SiblingFolderNavigator.swift`)

- `static func adjacentImageFolder(from currentFolder: URL, insideAuthorizedRoot root: URL, direction: FolderNavigationDirection, sortMode: NaturalSortMode) -> URL?`
- Strictly checks containment inside `root` (`R1`), skips symlinks and empty directories, orders sibling folders with `NaturalFilenameComparator`.

## 4. `AppSettings` Extensions (`ImageViewerCore/Persistence/SettingsStore.swift`)

- `browserLayoutStyle: BrowserLayoutStyle` (default `.grid`, legacy JSON fallback `.grid`)
- `recursiveSubfoldersEnabled: Bool` (default `false`, legacy JSON fallback `false`)
