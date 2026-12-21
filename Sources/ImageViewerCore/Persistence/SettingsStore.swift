import Foundation

/// Persisted user settings stored atomically as bounded JSON (`<= 64 KB`).
/// Never uses `UserDefaults` and never auto-migrates legacy Rust `settings.json`.
public struct AppSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let minMegapixels = 10
    public static let maxMegapixels = 1000
    public static let minSlideshowInterval = 0.5
    public static let maxSlideshowInterval = 60.0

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
        lastFolderBookmarkData: Data? = nil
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
            lastFolderBookmarkData: bookmark
        )
    }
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
            return SettingsLoadResult(settings: decoded, recoveredFromError: nil)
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

        let normalized = AppSettings(
            schemaVersion: AppSettings.currentSchemaVersion,
            locale: settings.locale,
            maxPixelMegapixels: settings.maxPixelMegapixels,
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            slideshowTransitionEffect: settings.slideshowTransitionEffect,
            slideshowTransitionDurationSeconds: settings.slideshowTransitionDurationSeconds,
            thumbnailStripMode: settings.thumbnailStripMode,
            confirmBeforeTrash: settings.confirmBeforeTrash,
            naturalSortMode: settings.naturalSortMode,
            browserLayoutStyle: settings.browserLayoutStyle,
            recursiveSubfoldersEnabled: settings.recursiveSubfoldersEnabled,
            hdrDisplayEnabled: settings.hdrDisplayEnabled,
            videoAutoplayEnabled: settings.videoAutoplayEnabled,
            videoMutedByDefault: settings.videoMutedByDefault,
            videoLoopEnabled: settings.videoLoopEnabled,
            lastFolderBookmarkData: settings.lastFolderBookmarkData
        )
        let encoded = try JSONEncoder().encode(normalized)
        guard encoded.count <= maxBytes else {
            throw ViewerError.settingsCorruptedOrOversized
        }

        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try encoded.write(to: fileURL, options: [.atomic])
    }
}
