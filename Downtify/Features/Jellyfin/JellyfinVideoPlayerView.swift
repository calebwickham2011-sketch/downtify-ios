import AVFoundation
import AVKit
import SwiftUI

public struct JellyfinVideoPlayerView: View {
    @Environment(\.dismiss) private var dismiss

    public let url: URL
    public let itemId: String?
    public let mediaSourceId: String?
    public let resumeSeconds: Double
    public let onDismiss: (() -> Void)?

    @State private var player: AVPlayer?
    @State private var segments: [JellyfinMediaSegment] = []
    @State private var activeSegment: JellyfinMediaSegment?
    @State private var playbackRate: Float = 1.0
    @State private var audioOptions: [AVMediaSelectionOption] = []
    @State private var subtitleOptions: [AVMediaSelectionOption] = []
    @State private var audioGroup: AVMediaSelectionGroup?
    @State private var subtitleGroup: AVMediaSelectionGroup?

    public init(
        url: URL,
        itemId: String? = nil,
        mediaSourceId: String? = nil,
        resumeSeconds: Double = 0,
        onDismiss: (() -> Void)? = nil
    ) {
        self.url = url
        self.itemId = itemId
        self.mediaSourceId = mediaSourceId
        self.resumeSeconds = resumeSeconds
        self.onDismiss = onDismiss
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            JellyfinAVPlayerRepresentable(
                url: url,
                itemId: itemId,
                mediaSourceId: mediaSourceId,
                resumeSeconds: resumeSeconds,
                onPlayerReady: { avPlayer in
                    self.player = avPlayer
                    Task { await loadMediaOptions(for: avPlayer) }
                },
                onTimeUpdate: { secs in
                    activeSegment = segments.first { secs >= $0.startSeconds && secs < $0.endSeconds }
                },
                onDismiss: onDismiss
            )
            .ignoresSafeArea()

            // Power-user top-right controls (Speed, Audio, Subtitles)
            HStack(spacing: 10) {
                Menu {
                    ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                        Button {
                            playbackRate = rate
                            player?.rate = rate
                        } label: {
                            Label(
                                String(format: "%.2gx", rate),
                                systemImage: playbackRate == rate ? "checkmark" : ""
                            )
                        }
                    }
                } label: {
                    Text(String(format: "%.2gx", playbackRate))
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.65))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }

                if let audioGroup, !audioOptions.isEmpty {
                    Menu {
                        ForEach(audioOptions, id: \.self) { opt in
                            Button(opt.displayName) {
                                player?.currentItem?.select(opt, in: audioGroup)
                            }
                        }
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 14))
                            .padding(8)
                            .background(Color.black.opacity(0.65))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }
                }

                if let subtitleGroup, !subtitleOptions.isEmpty {
                    Menu {
                        Button("Off") {
                            player?.currentItem?.select(nil, in: subtitleGroup)
                        }
                        ForEach(subtitleOptions, id: \.self) { opt in
                            Button(opt.displayName) {
                                player?.currentItem?.select(opt, in: subtitleGroup)
                            }
                        }
                    } label: {
                        Image(systemName: "captions.bubble.fill")
                            .font(.system(size: 14))
                            .padding(8)
                            .background(Color.black.opacity(0.65))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }
                }
            }
            .padding(.top, 52)
            .padding(.trailing, 16)

            // Skip Intro / Credits button
            if let seg = activeSegment {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            let target = CMTime(seconds: seg.endSeconds, preferredTimescale: 1000)
                            player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                            activeSegment = nil
                        } label: {
                            Label("Skip \(seg.type ?? "Intro")", systemImage: "forward.end.fill")
                                .font(.system(size: 14, weight: .bold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(DowntifyColor.primary)
                                .foregroundColor(.black)
                                .clipShape(Capsule())
                                .shadow(radius: 6)
                        }
                        .padding(.trailing, 20)
                        .padding(.bottom, 90)
                    }
                }
            }
        }
        .task {
            if let itemId {
                self.segments = await JellyfinAPI.shared.fetchMediaSegments(itemId: itemId)
            }
        }
    }

    private func loadMediaOptions(for player: AVPlayer) async {
        guard let asset = player.currentItem?.asset else { return }
        if let audible = try? await asset.loadMediaSelectionGroup(for: .audible) {
            self.audioGroup = audible
            self.audioOptions = audible.options
        }
        if let legible = try? await asset.loadMediaSelectionGroup(for: .legible) {
            self.subtitleGroup = legible
            self.subtitleOptions = legible.options
        }
    }
}

private struct JellyfinAVPlayerRepresentable: UIViewControllerRepresentable {
    let url: URL
    let itemId: String?
    let mediaSourceId: String?
    let resumeSeconds: Double
    let onPlayerReady: (AVPlayer) -> Void
    let onTimeUpdate: (Double) -> Void
    let onDismiss: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            itemId: itemId,
            mediaSourceId: mediaSourceId,
            playSessionId: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
            onTimeUpdate: onTimeUpdate,
            onDismiss: onDismiss
        )
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        AudioPlayerManager.shared.pause()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)

        let controller = AVPlayerViewController()
        controller.allowsPictureInPicturePlayback = true

        let player = AVPlayer(url: url)
        player.allowsExternalPlayback = true
        controller.player = player
        context.coordinator.attach(to: player)
        onPlayerReady(player)

        if resumeSeconds > 1 {
            let target = CMTime(seconds: resumeSeconds, preferredTimescale: 1000)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                player.play()
            }
        } else {
            player.play()
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.stopAndReport()
        uiViewController.player?.pause()
        uiViewController.player = nil
    }

    @MainActor
    final class Coordinator {
        private let itemId: String?
        private let mediaSourceId: String?
        private let playSessionId: String
        private let onTimeUpdate: (Double) -> Void
        private let onDismiss: (() -> Void)?
        private weak var player: AVPlayer?
        private var timeObserver: Any?
        private var lastProgressReport: Double = -10

        init(
            itemId: String?,
            mediaSourceId: String?,
            playSessionId: String,
            onTimeUpdate: @escaping (Double) -> Void,
            onDismiss: (() -> Void)?
        ) {
            self.itemId = itemId
            self.mediaSourceId = mediaSourceId
            self.playSessionId = playSessionId
            self.onTimeUpdate = onTimeUpdate
            self.onDismiss = onDismiss
        }

        func attach(to player: AVPlayer) {
            self.player = player
            if let itemId {
                Task {
                    await JellyfinAPI.shared.reportPlaybackStart(
                        itemId: itemId,
                        mediaSourceId: mediaSourceId,
                        playSessionId: playSessionId,
                        positionTicks: 0
                    )
                }
            }

            let interval = CMTime(seconds: 2, preferredTimescale: 1)
            timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let secs = time.seconds
                    guard !secs.isNaN, !secs.isInfinite else { return }
                    self.onTimeUpdate(secs)

                    if let itemId = self.itemId, abs(secs - self.lastProgressReport) >= 10 {
                        self.lastProgressReport = secs
                        let ticks = Int64(secs * 10_000_000)
                        let isPaused = (self.player?.rate ?? 0) == 0
                        await JellyfinAPI.shared.reportPlaybackProgress(
                            itemId: itemId,
                            mediaSourceId: self.mediaSourceId,
                            playSessionId: self.playSessionId,
                            positionTicks: ticks,
                            isPaused: isPaused
                        )
                    }
                }
            }
        }

        func stopAndReport() {
            if let token = timeObserver, let player {
                player.removeTimeObserver(token)
            }
            timeObserver = nil
            let secs = player?.currentTime().seconds ?? 0
            let ticks = (!secs.isNaN && !secs.isInfinite && secs > 0) ? Int64(secs * 10_000_000) : 0
            if let itemId {
                let sourceId = mediaSourceId
                let sessionId = playSessionId
                Task {
                    await JellyfinAPI.shared.reportPlaybackStopped(
                        itemId: itemId,
                        mediaSourceId: sourceId,
                        playSessionId: sessionId,
                        positionTicks: ticks
                    )
                }
            }
            onDismiss?()
        }
    }
}
