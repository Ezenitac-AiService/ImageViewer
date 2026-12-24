import AVFoundation
import Foundation
import ImageViewerCore

/// Manages native Apple `AVQueuePlayer` + `AVPlayerLooper` video playback with strict
/// validation (`VideoMagicByteSniffer`, `V3`) and explicit leak-free teardown (`V2`).
/// Clean-room UX inspired by `IINA` (`Q6`): muted autoplay/loop defaults, Space play/pause.
@MainActor
public final class VideoPlayerController: ObservableObject {
    @Published public private(set) var player: AVQueuePlayer?
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var activeURL: URL?

    private var playerLooper: AVPlayerLooper?
    private var resumeTask: Task<Void, Never>?

    public init() {}

    /// Validates and loads a local regular video file. Returns `false` and tears down on rejection.
    @discardableResult
    public func load(url: URL, autoplay: Bool, muted: Bool, loop: Bool) -> Bool {
        teardown()
        guard url.isFileURL,
              (try? PathGuard.rejectSymlink(at: url)) != nil,
              (try? VideoMagicByteSniffer.detect(url: url)) != nil else {
            return false
        }

        let asset = AVURLAsset(url: url)
        let templateItem = AVPlayerItem(asset: asset)
        let queuePlayer = AVQueuePlayer()
        queuePlayer.isMuted = muted
        queuePlayer.actionAtItemEnd = loop ? .none : .pause

        if loop {
            playerLooper = AVPlayerLooper(player: queuePlayer, templateItem: templateItem)
        } else {
            queuePlayer.insert(templateItem, after: nil)
        }

        player = queuePlayer
        activeURL = url
        if autoplay {
            queuePlayer.play()
            isPlaying = true
        } else {
            isPlaying = false
        }
        return true
    }

    /// Where the video stands now, to go on there later.
    var position: CMTime? { player?.currentItem.map { $0.currentTime() } }

    /// Goes to `position` as soon as the video can be played, and then plays if it did before.
    func resume(at position: CMTime, playing: Bool) {
        guard let player else { return }
        player.pause()
        isPlaying = playing
        resumeTask = Task { [weak self] in
            for _ in 0..<200 where player.currentItem?.status != .readyToPlay { try? await Task.sleep(for: .milliseconds(10)) }
            guard !Task.isCancelled, let self, self.player === player else { return }
            await player.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero)
            if !Task.isCancelled, self.player === player, isPlaying { player.play() }
        }
    }

    public func togglePlayPause() {
        guard let player else { return }
        if player.rate > 0 {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    /// Strict teardown sequence preventing `AVPlayerLooper` / `AVQueuePlayer` retain cycles
    /// and lingering audio (`V2`, `FR-005`).
    public func teardown() {
        resumeTask?.cancel()
        resumeTask = nil
        player?.pause()
        playerLooper?.disableLooping()
        playerLooper = nil
        player?.removeAllItems()
        player = nil
        activeURL = nil
        isPlaying = false
    }
}
