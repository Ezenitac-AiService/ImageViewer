import CoreGraphics
import Foundation
import ImageViewerCore

/// Horizontal arrow key side before applying `ReadingDirection` (`020-two-page-spread-view`, FR-008).
public enum HorizontalDirection: Equatable, Sendable {
    case left
    case right
}

/// Vertical arrow key direction (`020-two-page-spread-view`, FR-008).
public enum VerticalDirection: Equatable, Sendable {
    case up
    case down
}

extension MacViewerModel {
    /// Current spread configuration derived from this window/tab's `SessionViewOptions`.
    public var spreadConfiguration: SpreadConfiguration {
        SpreadConfiguration(
            layoutMode: viewOptions.pageLayoutMode,
            readingDirection: viewOptions.readingDirection,
            pairingOffset: viewOptions.spreadPairingOffset
        )
    }

    /// Lightweight descriptors for `SpreadPlanner` combining `session.entries` with known image metadata.
    public var spreadItemDescriptors: [SpreadItemDescriptor] {
        session.entries.enumerated().map { idx, entry in
            let meta = knownSpreadMetadata[entry.id]
            return SpreadItemDescriptor(
                index: idx,
                mediaKind: entry.mediaKind,
                frameCount: meta?.frameCount ?? 1,
                pixelWidth: meta?.pixelWidth,
                pixelHeight: meta?.pixelHeight,
                exifOrientation: meta?.exifOrientation ?? .up
            )
        }
    }

    /// The resolved spread containing the current anchor page (`nil` if no entries exist).
    public var activeSpread: PageSpread? {
        guard let anchor = session.currentIndex, !session.entries.isEmpty else { return nil }
        return SpreadPlanner.resolveSpread(
            forAnchor: anchor,
            items: spreadItemDescriptors,
            configuration: spreadConfiguration,
            viewportSize: spreadViewportSize,
            quarterTurns: session.transform.quarterTurns
        )
    }

    /// Whether two-page layout is actively in effect for the current viewport (`028`, FR-002, FR-003).
    /// Returns `true` for `.twoPage`, or `.autoWhenWide` when the viewport satisfies the wide threshold;
    /// returns `false` for explicit `.single` or `.autoWhenWide` narrowed to single-page layout.
    public var isSpreadLayoutActive: Bool {
        switch viewOptions.pageLayoutMode {
        case .single:
            return false
        case .twoPage:
            return true
        case .autoWhenWide:
            return SpreadPlanner.isViewportWide(spreadViewportSize)
        }
    }

    /// Reading-order page counter label (e.g., `"1–2 / 10"` LTR, `"2–1 / 10"` RTL, `"1 / 10"` solo).
    public var spreadDisplayLabel: String? {
        guard let spread = activeSpread else { return nil }
        return SpreadPlanner.displayLabel(for: spread, totalCount: session.entries.count)
    }

    /// Localized VoiceOver announcement string describing the active spread.
    public var spreadVoiceOverLabel: String {
        guard let spread = activeSpread else { return "" }
        return SpreadPlanner.voiceOverLabel(
            for: spread,
            totalCount: session.entries.count,
            soloFormat: localized("spread.voiceOver.solo"),
            pairFormat: localized("spread.voiceOver.pair")
        )
    }

    /// Effective aspect ratio for a given entry index, falling back to `0.7` (portrait) when unknown.
    public func spreadAspectRatio(for index: Int) -> CGFloat {
        guard session.entries.indices.contains(index) else { return 0.7 }
        let entry = session.entries[index]
        if let meta = knownSpreadMetadata[entry.id] {
            let desc = SpreadItemDescriptor(
                index: index,
                mediaKind: entry.mediaKind,
                frameCount: meta.frameCount,
                pixelWidth: meta.pixelWidth,
                pixelHeight: meta.pixelHeight,
                exifOrientation: meta.exifOrientation
            )
            if let ratio = desc.effectiveAspectRatio() {
                return CGFloat(ratio)
            }
        }
        return 0.7
    }

    /// Updates live viewport size for `autoWhenWide` mode without losing the current anchor page.
    public func updateSpreadViewportSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        let oldWide = SpreadPlanner.isViewportWide(spreadViewportSize)
        spreadViewportSize = size
        let newWide = SpreadPlanner.isViewportWide(size)
        if viewOptions.pageLayoutMode == .autoWhenWide, oldWide != newWide {
            syncSpreadPartnerDecode()
        }
    }

    public func setPageLayoutMode(_ mode: PageLayoutMode) {
        guard !shortcutContext.hasBlockingFocus else { return }
        guard viewOptions.pageLayoutMode != mode else { return }
        applySpreadSetting { $0.pageLayoutMode = mode }
        syncSpreadPartnerDecode()
        announceActiveSpread()
    }

    public func setReadingDirection(_ direction: ReadingDirection) {
        guard !shortcutContext.hasBlockingFocus else { return }
        guard viewOptions.readingDirection != direction else { return }
        applySpreadSetting { $0.readingDirection = direction }
        syncSpreadPartnerDecode()
        announceActiveSpread()
    }

    public func setSpreadPairingOffset(_ offset: SpreadPairingOffset) {
        guard !shortcutContext.hasBlockingFocus else { return }
        guard viewOptions.spreadPairingOffset != offset else { return }
        applySpreadSetting { $0.spreadPairingOffset = offset }
        syncSpreadPartnerDecode()
        announceActiveSpread()
    }

    /// Single-page pairing offset toggle (`FR-007`, `⌥⌘P`).
    public func shiftPagePairing() {
        guard !shortcutContext.hasBlockingFocus else { return }
        let next = viewOptions.spreadPairingOffset.toggled
        applySpreadSetting { $0.spreadPairingOffset = next }
        syncSpreadPartnerDecode()
        let noticeKey = next == .oddEven ? "spread.notice.shiftedOddEven" : "spread.notice.shiftedEvenOdd"
        gallery.post(.pagePairing, .key(noticeKey), after: spreadVoiceOverLabel.isEmpty ? nil : spreadVoiceOverLabel)
    }

    private func applySpreadSetting(_ mutate: (inout AppSettings) -> Void) {
        var updated = settings
        mutate(&updated)
        settings = updated
        do {
            try context.settings.save()
        } catch {
            diagnostic = .settingsError(error)
        }
    }

    /// Maps `←`/`→` through the active `ReadingDirection` (`FR-008`).
    public func navigateHorizontal(_ side: HorizontalDirection) async {
        let direction: FolderNavigationDirection
        switch (viewOptions.readingDirection, side) {
        case (.leftToRight, .left), (.rightToLeft, .right):
            direction = .previous
        case (.leftToRight, .right), (.rightToLeft, .left):
            direction = .next
        }
        await navigateSpreadStep(direction)
    }

    /// Maps plain `↑`/`↓` consistently regardless of reading direction when at fit zoom (`FR-008`).
    /// Preserves vertical pan when zoomed beyond fit.
    public func navigateVertical(_ direction: VerticalDirection) async {
        guard !shortcutContext.hasBlockingFocus, viewMode == .singleImage else { return }
        guard !shortcutContext.isZoomedBeyondFit else {
            let deltaY: CGFloat = direction == .up ? 40 : -40
            panBy(delta: CGPoint(x: 0, y: deltaY))
            return
        }
        await navigateSpreadStep(direction == .up ? .previous : .next)
    }

    /// Advances or rewinds by a full displayed spread when paired, delegating to `navigateItem` at boundaries.
    public func navigateSpreadStep(_ direction: FolderNavigationDirection) async {
        let command: GalleryCommand = direction == .next ? .nextItem : .previousItem
        guard ShortcutGate.allows(command, context: shortcutContext) else { return }
        guard let anchor = session.currentIndex,
              let spread = activeSpread,
              spread.isPaired else {
            await navigateItem(direction)
            return
        }
        let target: Int? = direction == .next
            ? SpreadPlanner.nextAnchor(
                from: anchor,
                items: spreadItemDescriptors,
                configuration: spreadConfiguration,
                viewportSize: spreadViewportSize,
                quarterTurns: session.transform.quarterTurns
            )
            : SpreadPlanner.previousAnchor(
                from: anchor,
                items: spreadItemDescriptors,
                configuration: spreadConfiguration,
                viewportSize: spreadViewportSize,
                quarterTurns: session.transform.quarterTurns
            )
        if let target {
            selectEntry(at: target)
        } else {
            // At a container boundary, defer to existing `017` boundary behavior.
            await navigateItem(direction)
        }
    }

    /// Cancels any in-flight partner decode and releases partner display buffers.
    func clearSpreadPartner() {
        spreadPartnerDecodeTask?.cancel()
        spreadPartnerDecodeTask = nil
        endDecodeWaitingNotice(isPartner: true)
        secondaryImage = nil
        secondarySurface = nil
        secondaryEntryID = nil
    }

    /// Ensures the partner page of an active paired spread is decoded using the same generation token.
    func syncSpreadPartnerDecode(generationToken: UInt64? = nil) {
        spreadPartnerDecodeTask?.cancel()
        if activeSpread?.isPaired == true { endRecognition() }  // its marks are those of one picture
        guard viewMode == .singleImage,
              !isTabHidden,
              let anchor = session.currentIndex,
              let spread = activeSpread,
              let partnerIndex = spread.partner(of: anchor),
              session.entries.indices.contains(partnerIndex) else {
            clearSpreadPartner()
            return
        }
        let partnerEntry = session.entries[partnerIndex]
        let decodeToHDR = shouldDecodeToHDR
        if secondaryEntryID == partnerEntry.id, secondarySurface != nil || secondaryImage != nil {
            if secondarySurface?.metadata.colorProfile?.dynamicRange != .hdrGainMap || lastDecodedToHDR == decodeToHDR {
                return
            }
        }
        let limits = ResourceLimits(maxPixelCount: Int64(settings.maxPixelMegapixels) * 1_000_000)
        let coordinator = self.generationCoordinator
        let decoderClient = self.isolatedDecoderClient
        let archivePassword = activeArchivePassword
        let partnerDescriptor = partnerEntry.archiveDescriptor
        let partnerURL = partnerEntry.url
        let partnerID = partnerEntry.id
        let expectedToken = generationToken ?? lastSpreadDecodeToken
        let partnerNoticeID = beginDecodeWaitingNotice(
            name: partnerEntry.id,
            isSlideshowAdvance: false,
            isPartner: true
        )

        spreadPartnerDecodeTask = Task { [weak self] in
            let token = expectedToken
            do {
                let frame: IsolatedDecodedFrame
                if let partnerDescriptor {
                    frame = try await decoderClient.decodeArchiveEntry(
                        url: partnerURL,
                        generationID: token,
                        descriptor: partnerDescriptor,
                        passwordData: archivePassword,
                        limits: limits,
                        decodeToHDR: decodeToHDR
                    )
                } else {
                    frame = try await decoderClient.decodeFrame(
                        url: partnerURL,
                        generationID: token,
                        frameIndex: 0,
                        limits: limits,
                        decodeToHDR: decodeToHDR
                    )
                }
                guard await coordinator.isCurrent(token), !Task.isCancelled else {
                    self?.endDecodeWaitingNotice(id: partnerNoticeID, isPartner: true)
                    return
                }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.endDecodeWaitingNotice(id: partnerNoticeID, isPartner: true)
                    guard !Task.isCancelled,
                          self.viewMode == .singleImage,
                          !self.isTabHidden,
                          self.session.entries.indices.contains(partnerIndex),
                          self.session.entries[partnerIndex].id == partnerID else {
                        return
                    }
                    self.knownSpreadMetadata[partnerID] = frame.metadata.imageMetadata
                    // Re-check spread pairing after learning partner metadata (e.g., GIF or wide scan forces solo).
                    guard let currentAnchor = self.session.currentIndex,
                          let refreshedSpread = self.activeSpread,
                          refreshedSpread.partner(of: currentAnchor) == partnerIndex else {
                        self.secondaryImage = nil
                        self.secondarySurface = nil
                        self.secondaryEntryID = nil
                        // If a different partner is now paired (e.g., skipping an animated page), decode it.
                        if let currentAnchor = self.session.currentIndex,
                           self.activeSpread?.partner(of: currentAnchor) != nil {
                            self.syncSpreadPartnerDecode(generationToken: token)
                        }
                        return
                    }
                    self.secondaryImage = nil
                    self.secondarySurface = frame
                    self.secondaryEntryID = partnerID
                }
            } catch {
                self?.endDecodeWaitingNotice(id: partnerNoticeID, isPartner: true)
                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self,
                          !Task.isCancelled,
                          self.secondaryEntryID != partnerID else { return }
                    self.secondaryImage = nil
                    self.secondarySurface = nil
                    self.secondaryEntryID = nil
                }
            }
        }
    }

    func announceActiveSpread() {
        let label = spreadVoiceOverLabel
        guard !label.isEmpty else { return }
        gallery.announce(label, .high)
    }
}
