@preconcurrency import AVFoundation
import Combine
import Foundation
@preconcurrency import MediaPlayer
import UIKit
import UniformTypeIdentifiers

// MARK: - Player State

public enum PlayerState: Equatable {
    case idle
    case loading
    case playing
    case paused
    case error(String)
}

// MARK: - AudioPlayerManager

/// Central audio engine for Downtify iOS.
/// Manages AVQueuePlayer, AVAudioSession, MPNowPlayingInfoCenter,
/// MPRemoteCommandCenter, and authenticated streaming.
@MainActor
public final class AudioPlayerManager: NSObject, ObservableObject {

    // MARK: - Singleton
    public static let shared = AudioPlayerManager()

    // MARK: - Published State
    @Published public private(set) var currentTrack: Track?
    @Published public private(set) var queue: [Track] = []
    @Published public private(set) var queueIndex: Int = 0
    @Published public private(set) var state: PlayerState = .idle
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var isShuffled: Bool = false
    @Published public private(set) var repeatMode: RepeatMode = .off
    @Published public var volume: Float = 1.0
    @Published public var playbackContext: String = ""
    @Published public private(set) var recentlyPlayed: [Track] = []

    private let recentlyPlayedKey = "downtify_recently_played_tracks"

    public enum RepeatMode { case off, one, all }

    // MARK: - Private AV Objects
    private var player: AVPlayer = AVPlayer()
    private var timeObserverToken: Any?
    private var playerItemObserver: AnyCancellable?
    private var playerDurationObserver: AnyCancellable?
    private var activeResourceLoader: AuthenticatedAssetResourceLoader?

    // MARK: - Dependencies
    private let api = DowntifyAPI.shared
    private let nowPlayingCenter = MPNowPlayingInfoCenter.default()
    private let remoteCommandCenter = MPRemoteCommandCenter.shared()
    private let listenTracker = ListenTracker()

    // MARK: - Init
    private override init() {
        super.init()
        loadRecentlyPlayed()
        configureAudioSession()
        configureRemoteCommands()
        observeInterruptions()
        observeRouteChanges()
        addPeriodicTimeObserver()
    }

    // MARK: - Audio Session Setup

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("[AudioPlayer] AVAudioSession setup failed: \(error)")
        }
    }

    // MARK: - Playback Control

    /// Load a new queue and start playing from the given index.
    public func play(queue tracks: [Track], startingAt index: Int = 0, context: String = "") {
        self.queue = tracks
        self.queueIndex = index
        self.playbackContext = context
        playCurrentItem()
    }

    /// Convenience: play a single track immediately (replaces queue).
    public func play(track: Track, context: String = "") {
        play(queue: [track], startingAt: 0, context: context)
    }

    public func setVolume(_ newVolume: Float) {
        let clamped = max(0.0, min(newVolume, 1.0))
        self.volume = clamped
        self.player.volume = clamped
    }

    public func pause() {
        player.pause()
        state = .paused
        updateNowPlayingPlaybackState()
    }

    public func resume() {
        player.play()
        state = .playing
        updateNowPlayingPlaybackState()
    }

    public func togglePlayPause() {
        if state == .playing { pause() } else { resume() }
    }

    public func skipToNext() {
        let nextIndex: Int
        switch repeatMode {
        case .one:
            nextIndex = queueIndex
        case .all:
            nextIndex = (queueIndex + 1) % max(queue.count, 1)
        case .off:
            guard queueIndex + 1 < queue.count else {
                state = .idle
                return
            }
            nextIndex = queueIndex + 1
        }
        queueIndex = nextIndex
        playCurrentItem()
    }

    public func skipToPrevious() {
        // If more than 3 s in, restart; otherwise go back
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        guard queueIndex > 0 else {
            seek(to: 0)
            return
        }
        queueIndex -= 1
        playCurrentItem()
    }

    public func seek(to time: Double) {
        let safeTime = (time.isNaN || time.isInfinite) ? 0.0 : max(0.0, time)
        let cmTime = CMTime(seconds: safeTime, preferredTimescale: 1000)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.currentTime = safeTime
                self?.updateNowPlayingElapsedTime()
            }
        }
    }

    public func setPlaybackRate(_ rate: Float) {
        player.rate = rate
    }

    public func toggleShuffle() {
        isShuffled.toggle()
        if isShuffled, let current = currentTrack {
            var rest = queue
            rest.remove(at: queueIndex)
            rest.shuffle()
            queue = [current] + rest
            queueIndex = 0
        }
    }

    public func toggleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    // MARK: - Queue Management
    
    public var history: [Track] {
        guard queueIndex > 0 else { return [] }
        return Array(queue[0..<min(queueIndex, queue.count)])
    }
    
    public var upcoming: [Track] {
        guard queueIndex + 1 < queue.count else { return [] }
        return Array(queue[(queueIndex + 1)...])
    }
    
    public func moveUpcoming(fromOffsets: IndexSet, toOffset: Int) {
        let upcomingStart = queueIndex + 1
        guard upcomingStart < queue.count else { return }
        
        var upcomingSlice = Array(queue[upcomingStart...])
        upcomingSlice.move(fromOffsets: fromOffsets, toOffset: toOffset)
        
        self.queue = Array(queue[0...queueIndex]) + upcomingSlice
    }
    
    public func removeUpcoming(at offset: Int) {
        let actualIndex = queueIndex + 1 + offset
        guard queue.indices.contains(actualIndex) else { return }
        self.queue.remove(at: actualIndex)
    }
    
    public func clearUpcoming() {
        guard queueIndex < queue.count else { return }
        self.queue = Array(queue[0...queueIndex])
    }
    
    public func playNext(track: Track) {
        let insertPos = min(queueIndex + 1, queue.count)
        self.queue.insert(track, at: insertPos)
    }
    
    public func addToQueue(track: Track) {
        self.queue.append(track)
    }

    // MARK: - Private Playback

    private func playCurrentItem() {
        guard queueIndex < queue.count else {
            state = .idle
            return
        }
        let track = queue[queueIndex]
        currentTrack = track
        recordRecentlyPlayed(track)
        state = .loading
        currentTime = 0

        // Reset duration cleanly to track metadata duration (or 0) before new item loads
        duration = (!track.duration.isNaN && !track.duration.isInfinite && track.duration > 0) ? track.duration : 0

        // MARK: - Offline Playback Fallback
        if let localFileUrl = OfflineDownloadManager.shared.localAudioUrl(for: track.id) {
            activeResourceLoader?.invalidate()
            activeResourceLoader = nil
            let item = AVPlayerItem(url: localFileUrl)
            observePlayerItem(item, for: track)
            player.replaceCurrentItem(with: item)
            player.play()
            updateNowPlayingMetadata(for: track)
            listenTracker.trackStarted(track: track)
            return
        }

        guard NetworkMonitor.shared.isConnected else {
            state = .error("Offline — only downloaded songs can be played")
            return
        }

        guard let streamURL = api.streamUrl(trackId: track.id),
              let token = KeychainSessionStore.shared.session?.token else {
            state = .error("No stream URL or session")
            return
        }

        // Build authenticated asset via AVAssetResourceLoaderDelegate (avoids private AVURLAssetHTTPHeaderFieldsKey)
        activeResourceLoader?.invalidate()
        let loader = AuthenticatedAssetResourceLoader(token: token)
        activeResourceLoader = loader

        let item: AVPlayerItem
        if let customURL = AuthenticatedAssetResourceLoader.customSchemeURL(from: streamURL) {
            let asset = AVURLAsset(url: customURL)
            asset.resourceLoader.setDelegate(loader, queue: loader.delegateQueue)
            item = AVPlayerItem(asset: asset)
        } else {
            item = AVPlayerItem(url: streamURL)
        }

        // Observe item status and end of playback
        observePlayerItem(item, for: track)

        player.replaceCurrentItem(with: item)
        player.play()

        // Fire now-playing metadata immediately (artwork loads async)
        updateNowPlayingMetadata(for: track)
        listenTracker.trackStarted(track: track)
    }

    // MARK: - KVO & Notifications

    private func observePlayerItem(_ item: AVPlayerItem, for track: Track) {
        // Cancel previous Combine subscriptions
        playerItemObserver?.cancel()
        playerDurationObserver?.cancel()

        // Observe item status via Combine (thread-safe, no dangling KVO)
        playerItemObserver = item.publisher(for: \.status)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                guard let self else { return }
                switch status {
                case .readyToPlay:
                    let d = item.duration.seconds
                    self.state = .playing
                    if !d.isNaN && !d.isInfinite && d > 0 { self.duration = d }
                    self.updateNowPlayingMetadata(for: track)
                case .failed:
                    let msg = item.error?.localizedDescription ?? "Playback error"
                    self.state = .error(msg)
                default:
                    break
                }
            }

        playerDurationObserver = item.publisher(for: \.duration)
            .receive(on: RunLoop.main)
            .sink { [weak self] cmDuration in
                guard let self else { return }
                let d = cmDuration.seconds
                if !d.isNaN && !d.isInfinite && d > 0 {
                    self.duration = d
                }
            }

        // End of item notification
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(playerItemDidEnd),
            name: .AVPlayerItemDidPlayToEndTime,
            object: item
        )
    }

    @objc private func playerItemDidEnd() {
        listenTracker.trackFinished()
        switch repeatMode {
        case .one:
            seek(to: 0)
            player.play()
        case .all, .off:
            skipToNext()
        }
    }

    // MARK: - Periodic Time Observer

    private func addPeriodicTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.state == .playing else { return }
                let secs = time.seconds
                if !secs.isNaN && !secs.isInfinite && secs >= 0 {
                    self.currentTime = secs
                    self.listenTracker.tick(elapsed: secs, duration: self.duration)
                    EpisodeProgressTracker.shared.tick(positionSeconds: secs)
                }
            }
        }
    }

    // MARK: - Interruption Handling (calls, Siri)

    private func observeInterruptions() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        Task { @MainActor [weak self] in
            switch type {
            case .began:
                self?.pause()
            case .ended:
                if let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt {
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                    if options.contains(.shouldResume) {
                        self?.resume()
                    }
                }
            @unknown default: break
            }
        }
    }

    // MARK: - Route Change (AirPods unplug -> auto-pause)

    private func observeRouteChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        guard let info = notification.userInfo,
              let reasonValue = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else { return }

        // Pause on headphones/AirPods unplugged
        if reason == .oldDeviceUnavailable {
            Task { @MainActor [weak self] in self?.pause() }
        }
    }

    // MARK: - MPRemoteCommandCenter

    private func configureRemoteCommands() {
        remoteCommandCenter.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.resume() }
            return .success
        }
        remoteCommandCenter.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.pause() }
            return .success
        }
        remoteCommandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.togglePlayPause() }
            return .success
        }
        remoteCommandCenter.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.skipToNext() }
            return .success
        }
        remoteCommandCenter.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.skipToPrevious() }
            return .success
        }
        remoteCommandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            if let e = event as? MPChangePlaybackPositionCommandEvent {
                Task { @MainActor [weak self] in self?.seek(to: e.positionTime) }
            }
            return .success
        }

        // Enable/disable
        remoteCommandCenter.playCommand.isEnabled = true
        remoteCommandCenter.pauseCommand.isEnabled = true
        remoteCommandCenter.togglePlayPauseCommand.isEnabled = true
        remoteCommandCenter.nextTrackCommand.isEnabled = true
        remoteCommandCenter.previousTrackCommand.isEnabled = true
        remoteCommandCenter.changePlaybackPositionCommand.isEnabled = true
        remoteCommandCenter.skipForwardCommand.isEnabled = false
        remoteCommandCenter.skipBackwardCommand.isEnabled = false
    }

    // MARK: - MPNowPlayingInfoCenter

    private func updateNowPlayingMetadata(for track: Track) {
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: track.displayTitle,
            MPMediaItemPropertyArtist: track.displayArtist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: track.duration > 0 ? track.duration : duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]

        // Set placeholder artwork immediately, then fetch hi-res async
        nowPlayingCenter.nowPlayingInfo = info

        // Fetch cover art asynchronously with auth header
        if track.hasCover, let url = api.coverUrl(trackId: track.id, size: 600) {
            let token = KeychainSessionStore.shared.session?.token
            let trackId = track.id
            Task { @MainActor [weak self] in
                guard let self else { return }
                var request = URLRequest(url: url)
                if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
                if let (data, _) = try? await URLSession.shared.data(for: request),
                   let uiImage = UIImage(data: data) {
                    if self.currentTrack?.id == trackId {
                        let artwork = Self.makeMediaItemArtwork(from: uiImage)
                        var updatedInfo = info
                        updatedInfo[MPMediaItemPropertyArtwork] = artwork
                        updatedInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = self.currentTime
                        self.nowPlayingCenter.nowPlayingInfo = updatedInfo
                    }
                }
            }
        }
    }

    /// Creates `MPMediaItemArtwork` from a `nonisolated` context so MediaPlayer's
    /// background queue can invoke `requestHandler` without Swift 6 `@MainActor` traps.
    nonisolated private static func makeMediaItemArtwork(from image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func updateNowPlayingElapsedTime() {
        guard var info = nowPlayingCenter.nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = state == .playing ? 1.0 : 0.0
        nowPlayingCenter.nowPlayingInfo = info
    }

    private func updateNowPlayingPlaybackState() {
        guard var info = nowPlayingCenter.nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyPlaybackRate] = state == .playing ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        nowPlayingCenter.nowPlayingInfo = info
    }

    // MARK: - Deinit

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Recently Played Persistence

    private func recordRecentlyPlayed(_ track: Track) {
        var updated = recentlyPlayed.filter { $0.id != track.id }
        updated.insert(track, at: 0)
        if updated.count > 30 {
            updated = Array(updated.prefix(30))
        }
        recentlyPlayed = updated
        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: recentlyPlayedKey)
        }
    }

    private func loadRecentlyPlayed() {
        guard let data = UserDefaults.standard.data(forKey: recentlyPlayedKey),
              let decoded = try? JSONDecoder().decode([Track].self, from: data) else {
            return
        }
        recentlyPlayed = decoded
    }
}

// MARK: - AuthenticatedAssetResourceLoader

/// Handles authenticated HTTP/HTTPS audio streaming for AVURLAsset without private APIs.
/// Runs all delegate callbacks on a dedicated serial queue to remain Swift 6 concurrency safe.
private final class AuthenticatedAssetResourceLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    let delegateQueue = DispatchQueue(label: "com.downtify.audio.resourceloader")

    private static let customSchemePrefix = "downtify-"
    private let token: String
    private lazy var session: URLSession = {
        let queue = OperationQueue()
        queue.underlyingQueue = delegateQueue
        queue.maxConcurrentOperationCount = 1
        return URLSession(configuration: .default, delegate: self, delegateQueue: queue)
    }()

    private var pendingRequests: [Int: AVAssetResourceLoadingRequest] = [:]

    init(token: String) {
        self.token = token
        super.init()
    }

    static func customSchemeURL(from url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme,
              scheme == "http" || scheme == "https" else {
            return nil
        }
        components.scheme = customSchemePrefix + scheme
        return components.url
    }

    private static func originalURL(from customURL: URL) -> URL? {
        guard var components = URLComponents(url: customURL, resolvingAgainstBaseURL: false),
              let scheme = components.scheme,
              scheme.hasPrefix(customSchemePrefix) else {
            return nil
        }
        components.scheme = String(scheme.dropFirst(customSchemePrefix.count))
        return components.url
    }

    func invalidate() {
        delegateQueue.async { [weak self] in
            guard let self else { return }
            for (_, req) in self.pendingRequests {
                req.finishLoading(with: CancellationError())
            }
            self.pendingRequests.removeAll()
            self.session.invalidateAndCancel()
        }
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let customURL = loadingRequest.request.url,
              let originalURL = Self.originalURL(from: customURL) else {
            return false
        }

        var request = URLRequest(url: originalURL)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        if let dataRequest = loadingRequest.dataRequest {
            let offset = dataRequest.requestedOffset
            if dataRequest.requestsAllDataToEndOfResource {
                if offset > 0 {
                    request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
                }
            } else {
                let end = offset + Int64(dataRequest.requestedLength) - 1
                if end >= offset {
                    request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
                }
            }
        }

        let task = session.dataTask(with: request)
        pendingRequests[task.taskIdentifier] = loadingRequest
        task.resume()
        return true
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        for (taskId, req) in pendingRequests where req === loadingRequest {
            pendingRequests.removeValue(forKey: taskId)
            session.getAllTasks { tasks in
                tasks.first(where: { $0.taskIdentifier == taskId })?.cancel()
            }
            break
        }
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let loadingRequest = pendingRequests[dataTask.taskIdentifier] else {
            completionHandler(.cancel)
            return
        }

        if let httpResponse = response as? HTTPURLResponse {
            if httpResponse.statusCode >= 400 {
                let error = NSError(
                    domain: NSURLErrorDomain,
                    code: httpResponse.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "HTTP \(httpResponse.statusCode)"]
                )
                loadingRequest.finishLoading(with: error)
                pendingRequests.removeValue(forKey: dataTask.taskIdentifier)
                completionHandler(.cancel)
                return
            }

            if let infoRequest = loadingRequest.contentInformationRequest {
                if let mime = httpResponse.mimeType,
                   let uti = UTType(mimeType: mime)?.identifier {
                    infoRequest.contentType = uti
                } else {
                    infoRequest.contentType = UTType.mp3.identifier
                }

                // Prefer total length from Content-Range ("bytes 0-1/12345") when status is 206
                var totalLength = httpResponse.expectedContentLength
                if let contentRange = httpResponse.value(forHTTPHeaderField: "Content-Range"),
                   let slashIdx = contentRange.lastIndex(of: "/"),
                   let parsedTotal = Int64(contentRange[contentRange.index(after: slashIdx)...]) {
                    totalLength = parsedTotal
                }
                if totalLength > 0 {
                    infoRequest.contentLength = totalLength
                }

                let acceptRanges = httpResponse.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased()
                infoRequest.isByteRangeAccessSupported = (httpResponse.statusCode == 206) || (acceptRanges == "bytes")
            }
        }

        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let loadingRequest = pendingRequests[dataTask.taskIdentifier] else { return }
        loadingRequest.dataRequest?.respond(with: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let loadingRequest = pendingRequests.removeValue(forKey: task.taskIdentifier) else { return }
        if let error {
            loadingRequest.finishLoading(with: error)
        } else {
            loadingRequest.finishLoading()
        }
    }
}
