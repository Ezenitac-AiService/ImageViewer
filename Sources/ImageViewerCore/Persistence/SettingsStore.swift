import Foundation

/// Persisted user settings stored atomically as bounded JSON (`<= 64 KB`).
/// Never uses `UserDefaults` and never auto-migrates legacy Rust `settings.json`.
public struct AppSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let minMegapixels = 10
    public static let maxMegapixels = 1000
    public static let minSlideshowInterval = 0.5
    public static let maxSlideshowInterval = 60.0
    public static let minThumbnailCardSize = 100.0
    public static let maxThumbnailCardSize = 360.0
    public static let defaultThumbnailCardSize = 180.0
    public static let maxFavoriteFolders = 20

    public var schemaVersion: Int
    public var locale: AppLocale
    public var maxPixelMegapixels: Int
    public var slideshowIntervalSeconds: Double
    public var slideshowTransitionEffect: SlideshowTransitionEffect
    public var slideshowTransitionDurationSeconds: Double
    public var thumbnailStripMode: ThumbnailStripMode
    public var confirmBeforeTrash: Bool
    public var naturalSortMode: NaturalSortMode
    public var browserLayoutStyle: BrowserLayoutStyle
    public var recursiveSubfoldersEnabled: Bool
    public var hdrDisplayEnabled: Bool
    public var videoAutoplayEnabled: Bool
    public var videoMutedByDefault: Bool
    public var videoLoopEnabled: Bool
    public var lastFolderBookmarkData: Data?
    // `017` gallery fields (data-model §6; all `decodeIfPresent ?? default`).
    public var thumbnailCardSize: Double {
        didSet { thumbnailCardSize = Self.clampCardSize(thumbnailCardSize) }
    }
    public var showCardMetadataLine: Bool
    public var folderPreviewStyle: FolderPreviewStyle
    public var containerBoundaryBehavior: ContainerBoundaryBehavior
    public var keepFiltersAcrossFolders: Bool
    public var keepRecursiveAcrossFolders: Bool
    public var favoriteFolders: [FavoriteFolder] {
        didSet {
            if favoriteFolders.count > Self.maxFavoriteFolders {
                favoriteFolders = Array(favoriteFolders.prefix(Self.maxFavoriteFolders))
            }
        }
    }
    public var browserSortKey: BrowserSortKey
    public var browserSortAscending: Bool
    public var autoHideCursorInFullscreen: Bool
    public var mouseSideButtonAction: MouseSideButtonAction
    // `018` input and view-lock fields (data-model §1; all `decodeIfPresent ?? default`).
    public var rotationLockEnabled: Bool
    public var zoomLockEnabled: Bool
    public var lockedQuarterTurns: Int
    public var lockedZoomScale: Double
    /// Zoom mode kept by the zoom lock; `lockedZoomScale` applies only to `.manual`
    /// (data-model §1 `AppSettings.lockedFitMode`).
    public var lockedFitMode: FitMode
    public var rightDragGesturesEnabled: Bool
    public var wheelMode: WheelMode
    public var wheelSensitivity: Int
    public var edgeClickNavigationEnabled: Bool
    public var hoverTooltipsEnabled: Bool
    // `019` window and tab fields (data-model §1).
    public var finderOpenTarget: FinderOpenTarget
    public var restoreWindowsAndTabs: Bool
    // `020` two-page spread fields (data-model §5; all `decodeIfPresent ?? default`).
    public var pageLayoutMode: PageLayoutMode
    public var readingDirection: ReadingDirection
    public var spreadPairingOffset: SpreadPairingOffset

    public static let minWheelSensitivity = 1
    public static let maxWheelSensitivity = 5
    public static let defaultWheelSensitivity = 3

    /// `0…3`, the same rule as `ViewTransform.quarterTurns` (data-model §1 `AppSettings.lockedQuarterTurns`).
    public static func normalizeQuarterTurns(_ value: Int) -> Int { ((value % 4) + 4) % 4 }

    /// Finite and clamped to `ViewTransform.minZoom…maxZoom`; non-finite → `1.0`
    /// (data-model §1 `AppSettings.lockedZoomScale`).
    public static func normalizeLockedZoom(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, ViewTransform.minZoom), ViewTransform.maxZoom)
    }

    /// Clamped to the nearest limit of `1…5` (data-model §1 `AppSettings.wheelSensitivity`).
    public static func normalizeWheelSensitivity(_ value: Int) -> Int {
        min(max(value, minWheelSensitivity), maxWheelSensitivity)
    }

    public static func clampCardSize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultThumbnailCardSize }
        return min(max(value, minThumbnailCardSize), maxThumbnailCardSize)
    }

    public static let `default` = AppSettings(
        schemaVersion: currentSchemaVersion,
        locale: .system,
        maxPixelMegapixels: 150,
        slideshowIntervalSeconds: 3.0,
        slideshowTransitionEffect: .crossfade,
        slideshowTransitionDurationSeconds: SlideshowTransitionSettings.defaultDuration,
        thumbnailStripMode: .alwaysShow,
        confirmBeforeTrash: true,
        naturalSortMode: .windowsCompatible,
        browserLayoutStyle: .grid,
        recursiveSubfoldersEnabled: false,
        hdrDisplayEnabled: true,
        videoAutoplayEnabled: true,
        videoMutedByDefault: true,
        videoLoopEnabled: true,
        lastFolderBookmarkData: nil
    )

    public init(
        schemaVersion: Int = AppSettings.currentSchemaVersion,
        locale: AppLocale = .system,
        maxPixelMegapixels: Int = 150,
        slideshowIntervalSeconds: Double = 3.0,
        slideshowTransitionEffect: SlideshowTransitionEffect = .crossfade,
        slideshowTransitionDurationSeconds: Double = SlideshowTransitionSettings.defaultDuration,
        thumbnailStripMode: ThumbnailStripMode = .alwaysShow,
        confirmBeforeTrash: Bool = true,
        naturalSortMode: NaturalSortMode = .windowsCompatible,
        browserLayoutStyle: BrowserLayoutStyle = .grid,
        recursiveSubfoldersEnabled: Bool = false,
        hdrDisplayEnabled: Bool = true,
        videoAutoplayEnabled: Bool = true,
        videoMutedByDefault: Bool = true,
        videoLoopEnabled: Bool = true,
        lastFolderBookmarkData: Data? = nil,
        thumbnailCardSize: Double = AppSettings.defaultThumbnailCardSize,
        showCardMetadataLine: Bool = false,
        folderPreviewStyle: FolderPreviewStyle = .collage,
        containerBoundaryBehavior: ContainerBoundaryBehavior = .confirmThenAdvance,
        keepFiltersAcrossFolders: Bool = false,
        keepRecursiveAcrossFolders: Bool = true,
        favoriteFolders: [FavoriteFolder] = [],
        browserSortKey: BrowserSortKey = .name,
        browserSortAscending: Bool = true,
        autoHideCursorInFullscreen: Bool = false,
        mouseSideButtonAction: MouseSideButtonAction = .containerJump,
        rotationLockEnabled: Bool = false,
        zoomLockEnabled: Bool = false,
        lockedQuarterTurns: Int = 0,
        lockedZoomScale: Double = 1.0,
        lockedFitMode: FitMode = .manual,
        rightDragGesturesEnabled: Bool = false,
        wheelMode: WheelMode = .navigate,
        wheelSensitivity: Int = AppSettings.defaultWheelSensitivity,
        edgeClickNavigationEnabled: Bool = false,
        hoverTooltipsEnabled: Bool = true,
        finderOpenTarget: FinderOpenTarget = .newWindow,
        restoreWindowsAndTabs: Bool = false,
        pageLayoutMode: PageLayoutMode = .single,
        readingDirection: ReadingDirection = .leftToRight,
        spreadPairingOffset: SpreadPairingOffset = .oddEven
    ) {
        self.schemaVersion = schemaVersion
        self.locale = locale
        self.maxPixelMegapixels = min(max(maxPixelMegapixels, Self.minMegapixels), Self.maxMegapixels)
        if slideshowIntervalSeconds.isFinite {
            self.slideshowIntervalSeconds = min(max(slideshowIntervalSeconds, Self.minSlideshowInterval), Self.maxSlideshowInterval)
        } else {
            self.slideshowIntervalSeconds = 3.0
        }
        self.slideshowTransitionEffect = slideshowTransitionEffect
        if slideshowTransitionDurationSeconds.isFinite {
            self.slideshowTransitionDurationSeconds = min(
                max(slideshowTransitionDurationSeconds, SlideshowTransitionSettings.minDuration),
                SlideshowTransitionSettings.maxDuration
            )
        } else {
            self.slideshowTransitionDurationSeconds = SlideshowTransitionSettings.defaultDuration
        }
        self.thumbnailStripMode = thumbnailStripMode
        self.confirmBeforeTrash = confirmBeforeTrash
        self.naturalSortMode = naturalSortMode
        self.browserLayoutStyle = browserLayoutStyle
        self.recursiveSubfoldersEnabled = recursiveSubfoldersEnabled
        self.hdrDisplayEnabled = hdrDisplayEnabled
        self.videoAutoplayEnabled = videoAutoplayEnabled
        self.videoMutedByDefault = videoMutedByDefault
        self.videoLoopEnabled = videoLoopEnabled
        self.lastFolderBookmarkData = lastFolderBookmarkData
        self.thumbnailCardSize = Self.clampCardSize(thumbnailCardSize)
        self.showCardMetadataLine = showCardMetadataLine
        self.folderPreviewStyle = folderPreviewStyle
        self.containerBoundaryBehavior = containerBoundaryBehavior
        self.keepFiltersAcrossFolders = keepFiltersAcrossFolders
        self.keepRecursiveAcrossFolders = keepRecursiveAcrossFolders
        self.favoriteFolders = Array(favoriteFolders.prefix(Self.maxFavoriteFolders))
        self.browserSortKey = browserSortKey
        self.browserSortAscending = browserSortAscending
        self.autoHideCursorInFullscreen = autoHideCursorInFullscreen
        self.mouseSideButtonAction = mouseSideButtonAction
        self.rotationLockEnabled = rotationLockEnabled
        self.zoomLockEnabled = zoomLockEnabled
        self.lockedQuarterTurns = Self.normalizeQuarterTurns(lockedQuarterTurns)
        self.lockedZoomScale = Self.normalizeLockedZoom(lockedZoomScale)
        self.lockedFitMode = lockedFitMode
        self.rightDragGesturesEnabled = rightDragGesturesEnabled
        self.wheelMode = wheelMode
        self.wheelSensitivity = Self.normalizeWheelSensitivity(wheelSensitivity)
        self.edgeClickNavigationEnabled = edgeClickNavigationEnabled
        self.hoverTooltipsEnabled = hoverTooltipsEnabled
        self.finderOpenTarget = finderOpenTarget
        self.restoreWindowsAndTabs = restoreWindowsAndTabs
        self.pageLayoutMode = pageLayoutMode
        self.readingDirection = readingDirection
        self.spreadPairingOffset = spreadPairingOffset
    }

    /// Copy re-validated through the clamping initializer (used by `SettingsStore.save`).
    public func normalized() -> AppSettings {
        AppSettings(
            schemaVersion: AppSettings.currentSchemaVersion,
            locale: locale,
            maxPixelMegapixels: maxPixelMegapixels,
            slideshowIntervalSeconds: slideshowIntervalSeconds,
            slideshowTransitionEffect: slideshowTransitionEffect,
            slideshowTransitionDurationSeconds: slideshowTransitionDurationSeconds,
            thumbnailStripMode: thumbnailStripMode,
            confirmBeforeTrash: confirmBeforeTrash,
            naturalSortMode: naturalSortMode,
            browserLayoutStyle: browserLayoutStyle,
            recursiveSubfoldersEnabled: recursiveSubfoldersEnabled,
            hdrDisplayEnabled: hdrDisplayEnabled,
            videoAutoplayEnabled: videoAutoplayEnabled,
            videoMutedByDefault: videoMutedByDefault,
            videoLoopEnabled: videoLoopEnabled,
            lastFolderBookmarkData: lastFolderBookmarkData,
            thumbnailCardSize: thumbnailCardSize,
            showCardMetadataLine: showCardMetadataLine,
            folderPreviewStyle: folderPreviewStyle,
            containerBoundaryBehavior: containerBoundaryBehavior,
            keepFiltersAcrossFolders: keepFiltersAcrossFolders,
            keepRecursiveAcrossFolders: keepRecursiveAcrossFolders,
            favoriteFolders: favoriteFolders,
            browserSortKey: browserSortKey,
            browserSortAscending: browserSortAscending,
            autoHideCursorInFullscreen: autoHideCursorInFullscreen,
            mouseSideButtonAction: mouseSideButtonAction,
            rotationLockEnabled: rotationLockEnabled,
            zoomLockEnabled: zoomLockEnabled,
            lockedQuarterTurns: lockedQuarterTurns,
            lockedZoomScale: lockedZoomScale,
            lockedFitMode: lockedFitMode,
            rightDragGesturesEnabled: rightDragGesturesEnabled,
            wheelMode: wheelMode,
            wheelSensitivity: wheelSensitivity,
            edgeClickNavigationEnabled: edgeClickNavigationEnabled,
            hoverTooltipsEnabled: hoverTooltipsEnabled,
            finderOpenTarget: finderOpenTarget,
            restoreWindowsAndTabs: restoreWindowsAndTabs,
            pageLayoutMode: pageLayoutMode,
            readingDirection: readingDirection,
            spreadPairingOffset: spreadPairingOffset
        )
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .schemaVersion)
        let locale = try container.decodeIfPresent(AppLocale.self, forKey: .locale) ?? .system
        let mp = try container.decodeIfPresent(Int.self, forKey: .maxPixelMegapixels) ?? 150
        let interval = try container.decodeIfPresent(Double.self, forKey: .slideshowIntervalSeconds) ?? 3.0
        // Safe fallback for unknown transition names (UX-B1).
        let rawEffect = try container.decodeIfPresent(String.self, forKey: .slideshowTransitionEffect)
        let effect = rawEffect.flatMap { SlideshowTransitionEffect(rawValue: $0) } ?? .crossfade
        let duration = try container.decodeIfPresent(Double.self, forKey: .slideshowTransitionDurationSeconds)
            ?? SlideshowTransitionSettings.defaultDuration
        // Safe fallback for legacy 007-009 JSON or unknown strip modes (`FR-003`).
        let rawStripMode = try container.decodeIfPresent(String.self, forKey: .thumbnailStripMode)
        let stripMode = rawStripMode.flatMap { ThumbnailStripMode(rawValue: $0) } ?? .alwaysShow
        // Safe fallback for legacy 007-010 JSON: confirmBeforeTrash always defaults to `true` (`011` `FR-006`).
        let confirmBeforeTrash = try container.decodeIfPresent(Bool.self, forKey: .confirmBeforeTrash) ?? true
        // Safe fallback for legacy 007-011 JSON or unknown sort modes (`012` `Q8: C`).
        let rawSortMode = try container.decodeIfPresent(String.self, forKey: .naturalSortMode)
        let sortMode = rawSortMode.flatMap { NaturalSortMode(rawValue: $0) } ?? .windowsCompatible
        // Safe fallback for legacy 007-012 JSON (`013` `FR-004`, `FR-005`).
        let rawBrowserStyle = try container.decodeIfPresent(String.self, forKey: .browserLayoutStyle)
        let browserStyle = rawBrowserStyle.flatMap { BrowserLayoutStyle(rawValue: $0) } ?? .grid
        let recursive = try container.decodeIfPresent(Bool.self, forKey: .recursiveSubfoldersEnabled) ?? false
        // Safe fallback for legacy 007-013 JSON: HDR/EDR defaults to `true` (`014` `Q2: A`).
        let hdrEnabled = try container.decodeIfPresent(Bool.self, forKey: .hdrDisplayEnabled) ?? true
        // Safe fallback for legacy 007-015 JSON: muted autoplay + loop (`016` `Q2: A`).
        let videoAutoplay = try container.decodeIfPresent(Bool.self, forKey: .videoAutoplayEnabled) ?? true
        let videoMuted = try container.decodeIfPresent(Bool.self, forKey: .videoMutedByDefault) ?? true
        let videoLoop = try container.decodeIfPresent(Bool.self, forKey: .videoLoopEnabled) ?? true
        let bookmark = try container.decodeIfPresent(Data.self, forKey: .lastFolderBookmarkData)
        // `017` fields: missing keys and unknown raw values fall back to defaults (FR-010).
        let cardSize = (try? container.decodeIfPresent(Double.self, forKey: .thumbnailCardSize)) ?? nil
        let metadataLine = try container.decodeIfPresent(Bool.self, forKey: .showCardMetadataLine) ?? false
        let previewStyle = (try container.decodeIfPresent(String.self, forKey: .folderPreviewStyle))
            .flatMap { FolderPreviewStyle(rawValue: $0) } ?? .collage
        let boundary = (try container.decodeIfPresent(String.self, forKey: .containerBoundaryBehavior))
            .flatMap { ContainerBoundaryBehavior(rawValue: $0) } ?? .confirmThenAdvance
        let keepFilters = try container.decodeIfPresent(Bool.self, forKey: .keepFiltersAcrossFolders) ?? false
        let keepRecursive = try container.decodeIfPresent(Bool.self, forKey: .keepRecursiveAcrossFolders) ?? true
        let favorites = (try? container.decodeIfPresent([FavoriteFolder].self, forKey: .favoriteFolders)) ?? nil
        let sortKey = (try container.decodeIfPresent(String.self, forKey: .browserSortKey))
            .flatMap { BrowserSortKey(rawValue: $0) } ?? .name
        let sortAscending = try container.decodeIfPresent(Bool.self, forKey: .browserSortAscending) ?? true
        let hideCursor = try container.decodeIfPresent(Bool.self, forKey: .autoHideCursorInFullscreen) ?? false
        let sideButton = (try container.decodeIfPresent(String.self, forKey: .mouseSideButtonAction))
            .flatMap { MouseSideButtonAction(rawValue: $0) } ?? .containerJump
        // `018` fields: missing keys, wrong types, and unknown raw values fall back to defaults.
        let rotationLock = (try? container.decodeIfPresent(Bool.self, forKey: .rotationLockEnabled)) ?? nil
        let zoomLock = (try? container.decodeIfPresent(Bool.self, forKey: .zoomLockEnabled)) ?? nil
        let lockedTurns = (try? container.decodeIfPresent(Int.self, forKey: .lockedQuarterTurns)) ?? nil
        let lockedZoom = (try? container.decodeIfPresent(Double.self, forKey: .lockedZoomScale)) ?? nil
        let lockedMode = ((try? container.decodeIfPresent(String.self, forKey: .lockedFitMode)) ?? nil)
            .flatMap { FitMode(rawValue: $0) } ?? .manual
        let gestures = (try? container.decodeIfPresent(Bool.self, forKey: .rightDragGesturesEnabled)) ?? nil
        let wheelMode = ((try? container.decodeIfPresent(String.self, forKey: .wheelMode)) ?? nil)
            .flatMap { WheelMode(rawValue: $0) } ?? .navigate
        let sensitivity = (try? container.decodeIfPresent(Int.self, forKey: .wheelSensitivity)) ?? nil
        let edgeClick = (try? container.decodeIfPresent(Bool.self, forKey: .edgeClickNavigationEnabled)) ?? nil
        let tooltips = (try? container.decodeIfPresent(Bool.self, forKey: .hoverTooltipsEnabled)) ?? nil
        let openTarget = ((try? container.decodeIfPresent(String.self, forKey: .finderOpenTarget)) ?? nil)
            .flatMap { FinderOpenTarget(rawValue: $0) } ?? .newWindow
        let restores = (try? container.decodeIfPresent(Bool.self, forKey: .restoreWindowsAndTabs)) ?? nil
        // `020` spread fields: missing keys, wrong types, and unknown raw values fall back to defaults.
        let layoutMode = ((try? container.decodeIfPresent(String.self, forKey: .pageLayoutMode)) ?? nil)
            .flatMap { PageLayoutMode(rawValue: $0) } ?? .single
        let direction = ((try? container.decodeIfPresent(String.self, forKey: .readingDirection)) ?? nil)
            .flatMap { ReadingDirection(rawValue: $0) } ?? .leftToRight
        let pairingOffset = ((try? container.decodeIfPresent(String.self, forKey: .spreadPairingOffset)) ?? nil)
            .flatMap { SpreadPairingOffset(rawValue: $0) } ?? .oddEven
        self.init(
            schemaVersion: version,
            locale: locale,
            maxPixelMegapixels: mp,
            slideshowIntervalSeconds: interval,
            slideshowTransitionEffect: effect,
            slideshowTransitionDurationSeconds: duration,
            thumbnailStripMode: stripMode,
            confirmBeforeTrash: confirmBeforeTrash,
            naturalSortMode: sortMode,
            browserLayoutStyle: browserStyle,
            recursiveSubfoldersEnabled: recursive,
            hdrDisplayEnabled: hdrEnabled,
            videoAutoplayEnabled: videoAutoplay,
            videoMutedByDefault: videoMuted,
            videoLoopEnabled: videoLoop,
            lastFolderBookmarkData: bookmark,
            thumbnailCardSize: cardSize ?? AppSettings.defaultThumbnailCardSize,
            showCardMetadataLine: metadataLine,
            folderPreviewStyle: previewStyle,
            containerBoundaryBehavior: boundary,
            keepFiltersAcrossFolders: keepFilters,
            keepRecursiveAcrossFolders: keepRecursive,
            favoriteFolders: (favorites ?? []).filter { $0.bookmark.count <= FavoriteFolder.maxBookmarkBytes },
            browserSortKey: sortKey,
            browserSortAscending: sortAscending,
            autoHideCursorInFullscreen: hideCursor,
            mouseSideButtonAction: sideButton,
            rotationLockEnabled: rotationLock ?? false,
            zoomLockEnabled: zoomLock ?? false,
            lockedQuarterTurns: lockedTurns ?? 0,
            lockedZoomScale: lockedZoom ?? 1.0,
            lockedFitMode: lockedMode,
            rightDragGesturesEnabled: gestures ?? false,
            wheelMode: wheelMode,
            wheelSensitivity: sensitivity ?? AppSettings.defaultWheelSensitivity,
            edgeClickNavigationEnabled: edgeClick ?? false,
            hoverTooltipsEnabled: tooltips ?? true,
            finderOpenTarget: openTarget,
            restoreWindowsAndTabs: restores ?? false,
            pageLayoutMode: layoutMode,
            readingDirection: direction,
            spreadPairingOffset: pairingOffset
        )
    }
}

/// Where items opened from Finder, the Dock, or another app appear (`019` FR-003).
public enum FinderOpenTarget: String, Codable, CaseIterable, Equatable, Sendable {
    case newWindow
    case newTab
}

/// Mouse-wheel behavior outside trackpad gestures (`018`, FR-011; data-model §1 `AppSettings.wheelMode`).
public enum WheelMode: String, Codable, CaseIterable, Equatable, Sendable {
    case navigate
    case zoom
}

/// Subfolder card preview (`017`, Q2/Q12; data-model §6 `AppSettings.folderPreviewStyle`).
public enum FolderPreviewStyle: String, Codable, CaseIterable, Equatable, Sendable {
    case collage
    case singleCover
    case icon
}

/// Next/Previous behavior at a container boundary (`017`, Q17; data-model §6 `AppSettings.containerBoundaryBehavior`).
public enum ContainerBoundaryBehavior: String, Codable, CaseIterable, Equatable, Sendable {
    case confirmThenAdvance
    case stop
    case autoAdvance
    case wrapWithinContainer
}

/// Mouse buttons 3/4 mapping (`017`, Q18; data-model §6 `AppSettings.mouseSideButtonAction`).
public enum MouseSideButtonAction: String, Codable, CaseIterable, Equatable, Sendable {
    case containerJump
    case history
}


/// Atomic, symlink-safe, size-capped (`<= 64 KB`) JSON settings store.
public final class SettingsStore: SettingsPersisting {
    public let fileURL: URL
    public let maxBytes: Int

    public init(fileURL: URL, maxBytes: Int = ResourceLimits.defaultMaxSettingsBytes) {
        self.fileURL = fileURL
        self.maxBytes = max(1, min(maxBytes, ResourceLimits.defaultMaxSettingsBytes))
    }

    public static func defaultContainerURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ImageViewer", isDirectory: true)
            .appendingPathComponent("settings.json", isDirectory: false)
    }

    private struct RawLockedZoom: Decodable {
        let lockedZoomScale: Double?
    }

    public func load() -> SettingsLoadResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            // Check dangling symlink explicitly.
            if (try? fm.attributesOfItem(atPath: fileURL.path)[.type] as? FileAttributeType) == .typeSymbolicLink {
                return SettingsLoadResult(settings: .default, recoveredFromError: .symlinkRejected)
            }
            return SettingsLoadResult(settings: .default, recoveredFromError: nil)
        }

        do {
            let attrs = try fm.attributesOfItem(atPath: fileURL.path)
            if (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                return SettingsLoadResult(settings: .default, recoveredFromError: .symlinkRejected)
            }
            if let size = (attrs[.size] as? NSNumber)?.intValue, size > maxBytes {
                return SettingsLoadResult(settings: .default, recoveredFromError: .settingsCorruptedOrOversized)
            }
            let data = try Data(contentsOf: fileURL)
            if data.count > maxBytes {
                return SettingsLoadResult(settings: .default, recoveredFromError: .settingsCorruptedOrOversized)
            }
            let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
            guard decoded.schemaVersion == AppSettings.currentSchemaVersion else {
                return SettingsLoadResult(settings: .default, recoveredFromError: .settingsCorruptedOrOversized)
            }
            // `AppSettings` clamps while decoding, so compare with the raw value to report it.
            let rawZoom = (try? JSONDecoder().decode(RawLockedZoom.self, from: data))?.lockedZoomScale
            return SettingsLoadResult(
                settings: decoded,
                recoveredFromError: nil,
                didClampLockedZoom: rawZoom.map { $0 != decoded.lockedZoomScale } ?? false
            )
        } catch {
            return SettingsLoadResult(settings: .default, recoveredFromError: .settingsCorruptedOrOversized)
        }
    }

    public func save(_ settings: AppSettings) throws {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
           (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
            throw ViewerError.symlinkRejected
        }

        let normalized = settings.normalized()
        let encoded = try JSONEncoder().encode(normalized)
        guard encoded.count <= maxBytes else {
            throw ViewerError.settingsCorruptedOrOversized
        }

        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try encoded.write(to: fileURL, options: [.atomic])
    }
}
