import AppKit
import ImageViewerCore
import SwiftUI

/// Everything a browser card draws, resolved by the caller (`017`, T039, FR-004).
public struct BrowserCardContent {
    public let item: BrowserItem
    public var thumbnail: NSImage?
    public var isFailed: Bool
    public var folderPreviews: [NSImage]
    public var archiveState: ArchiveQualification?
    public var durationSeconds: Double?
    public var isSelected: Bool
    /// `018` multi-selection membership (contract C6).
    public var isMultiSelected: Bool

    public init(
        item: BrowserItem,
        thumbnail: NSImage? = nil,
        isFailed: Bool = false,
        folderPreviews: [NSImage] = [],
        archiveState: ArchiveQualification? = nil,
        durationSeconds: Double? = nil,
        isSelected: Bool = false,
        isMultiSelected: Bool = false
    ) {
        self.item = item
        self.thumbnail = thumbnail
        self.isFailed = isFailed
        self.folderPreviews = folderPreviews
        self.archiveState = archiveState
        self.durationSeconds = durationSeconds
        self.isSelected = isSelected
        self.isMultiSelected = isMultiSelected
    }

    public var isEncrypted: Bool { item.isEncryptedArchive || archiveState == .encrypted }
    public var isAnimated: Bool {
        item.entry?.detectedFormat == .gif || item.url.pathExtension.lowercased() == "gif"
    }

    /// Up to 3 tag colors in `FinderColorTag` order, plus the overflow count for `+N`.
    public var tagDots: (colors: [FinderColorTag], overflow: Int) {
        let ordered = FinderColorTag.allCases.filter { item.tags.contains($0) }
        return (Array(ordered.prefix(3)), max(0, ordered.count - 3))
    }

    public var badgeKey: String? {
        switch item.kind {
        case .archive(let format):
            return isEncrypted ? "card.badge.locked" : (format == .cbz ? "card.badge.cbz" : "card.badge.zip")
        case .video: return nil
        case .folder: return nil
        case .image: return isAnimated ? "card.badge.animated" : nil
        }
    }

    /// Second metadata line: size and modification date for media, kind for containers.
    public func metadataLine(locale: AppLocale, localize: (String) -> String) -> String {
        switch item.kind {
        case .folder: return localize("card.kind.folder")
        case .archive: return localize(isEncrypted ? "card.kind.encryptedArchive" : "card.kind.archive")
        case .image, .video:
            var parts: [String] = []
            if let size = item.fileSize { parts.append(AppLanguage.byteCount(size, in: locale)) }
            if let date = item.modifiedAt { parts.append(date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLanguage.formatLocale(for: locale)))) }
            return parts.joined(separator: " · ")
        }
    }

    public func accessibilityLabel(localize: (String) -> String) -> String {
        let kindKey: String
        switch item.kind {
        case .folder: kindKey = "card.kind.folder"
        case .archive: kindKey = isEncrypted ? "card.kind.encryptedArchive" : "card.kind.archive"
        case .image: kindKey = "card.kind.image"
        case .video: kindKey = "card.kind.video"
        }
        var label = "\(LogRedactor.sanitize(item.name)), \(localize(kindKey))"
        if let durationSeconds { label += ", \(ContainerScanCoordinator.durationText(durationSeconds))" }
        let dots = tagDots
        if !dots.colors.isEmpty {
            label += ", " + dots.colors.map { localize("tag.\($0.rawValue)") }.joined(separator: ", ")
            if dots.overflow > 0 { label += " +\(dots.overflow)" }
        }
        return label
    }
}

/// One gallery card: thumbnail area, middle-truncated caption, optional metadata line (`017`, T039).
public struct BrowserCardView: View {
    let content: BrowserCardContent
    let width: CGFloat
    let imageHeight: CGFloat
    let showMetadataLine: Bool
    let folderPreviewStyle: FolderPreviewStyle
    let locale: AppLocale
    let localize: (String) -> String

    public static let captionHeight: CGFloat = 18
    public static let metadataHeight: CGFloat = 15

    public static func textHeight(showMetadataLine: Bool) -> CGFloat {
        captionHeight + (showMetadataLine ? metadataHeight : 0) + 4
    }

    public init(
        content: BrowserCardContent,
        width: CGFloat,
        imageHeight: CGFloat,
        showMetadataLine: Bool,
        folderPreviewStyle: FolderPreviewStyle,
        locale: AppLocale,
        localize: @escaping (String) -> String
    ) {
        self.content = content
        self.width = width
        self.imageHeight = imageHeight
        self.showMetadataLine = showMetadataLine
        self.folderPreviewStyle = folderPreviewStyle
        self.locale = locale
        self.localize = localize
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            artwork
                .frame(width: width, height: imageHeight)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(content.isSelected || content.isMultiSelected ? Color.accentColor : Color.clear, lineWidth: 2.5)
                )
                .overlay {
                    if content.isMultiSelected {
                        RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.18))
                    }
                }
                .overlay(alignment: .topLeading) {
                    if content.isMultiSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .font(.title3)
                            .padding(5)
                    }
                }
                .overlay(alignment: .topTrailing) { tagDotsView }
                .overlay(alignment: .bottomTrailing) { badgeView }
            Text(LogRedactor.sanitize(content.item.name))
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: width, height: Self.captionHeight, alignment: .leading)
            if showMetadataLine {
                Text(content.metadataLine(locale: locale, localize: localize))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: width, height: Self.metadataHeight, alignment: .leading)
            }
        }
        .frame(width: width)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.accessibilityLabel(localize: localize))
        .accessibilityAddTraits(content.isSelected || content.isMultiSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var artwork: some View {
        ZStack {
            Rectangle().fill(Color.secondary.opacity(0.14))
            switch content.item.kind {
            case .folder:
                folderArtwork
            case .archive:
                if !content.isEncrypted, let cover = content.thumbnail {
                    imageFill(cover)
                } else {
                    symbol(content.isEncrypted ? "lock.doc" : (content.archiveState == .corrupt || content.archiveState == .empty ? "doc.badge.ellipsis" : "doc.zipper"))
                }
            case .image, .video:
                if let thumb = content.thumbnail {
                    imageFill(thumb)
                } else if content.isFailed {
                    symbol("exclamationmark.triangle")
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private var folderArtwork: some View {
        let previews = content.folderPreviews
        if folderPreviewStyle == .icon || previews.isEmpty {
            symbol("folder.fill")
        } else if folderPreviewStyle == .singleCover || previews.count == 1 {
            imageFill(previews[0])
        } else {
            let cell = CGSize(width: (width - 2) / 2, height: (imageHeight - 2) / 2)
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    collageCell(previews, 0, cell)
                    collageCell(previews, 1, cell)
                }
                HStack(spacing: 2) {
                    collageCell(previews, 2, cell)
                    collageCell(previews, 3, cell)
                }
            }
        }
    }

    @ViewBuilder
    private func collageCell(_ previews: [NSImage], _ index: Int, _ size: CGSize) -> some View {
        if previews.indices.contains(index) {
            Image(nsImage: previews[index]).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
        } else {
            Rectangle().fill(Color.secondary.opacity(0.2)).frame(width: size.width, height: size.height)
        }
    }

    private func imageFill(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().scaledToFill().frame(width: width, height: imageHeight).clipped()
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: min(width, imageHeight) * 0.32))
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var tagDotsView: some View {
        let dots = content.tagDots
        if !dots.colors.isEmpty {
            HStack(spacing: 2) {
                ForEach(dots.colors, id: \.self) { color in
                    Circle().fill(color.swatch).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Color.white.opacity(0.8), lineWidth: 1))
                }
                if dots.overflow > 0 {
                    Text("+\(dots.overflow)").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                }
            }
            .padding(4)
            .background(Capsule().fill(Color.black.opacity(0.35)))
            .padding(4)
        }
    }

    @ViewBuilder
    private var badgeView: some View {
        HStack(spacing: 4) {
            if content.item.kind == .video {
                Label(content.durationSeconds.map(ContainerScanCoordinator.durationText) ?? "--:--", systemImage: "play.fill")
                    .labelStyle(.titleAndIcon)
            }
            if let key = content.badgeKey {
                if key == "card.badge.locked" {
                    Image(systemName: "lock.fill")
                } else {
                    Text(localize(key))
                }
            }
        }
        .font(.system(size: 10, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color.black.opacity(0.55)))
        .padding(5)
        .opacity(content.item.kind == .video || content.badgeKey != nil ? 1 : 0)
    }
}

extension FinderColorTag {
    /// System color for tag dots and filter chips.
    var swatch: Color {
        switch self {
        case .red: return Color(nsColor: .systemRed)
        case .orange: return Color(nsColor: .systemOrange)
        case .yellow: return Color(nsColor: .systemYellow)
        case .green: return Color(nsColor: .systemGreen)
        case .blue: return Color(nsColor: .systemBlue)
        case .purple: return Color(nsColor: .systemPurple)
        case .gray: return Color(nsColor: .systemGray)
        }
    }
}
