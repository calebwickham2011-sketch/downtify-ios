import Foundation
import SwiftUI
import UIKit

public enum JellyfinDownloadState: Equatable, Sendable {
    case queued
    case downloading
    case completed
    case failed(String)
}

public struct JellyfinActiveDownload: Identifiable, Equatable, Sendable {
    public let id: String // itemId
    public let title: String
    public let subtitle: String
    public let playSessionId: String
    public let targetSummary: String
    public var bytesWritten: Int64
    public var totalBytesExpected: Int64
    public var state: JellyfinDownloadState

    public var progress: Double {
        guard totalBytesExpected > 0 else { return 0 }
        return min(max(Double(bytesWritten) / Double(totalBytesExpected), 0), 1)
    }

    public var downloadedMBText: String {
        let mb = Double(bytesWritten) / 1_048_576.0
        if totalBytesExpected > 0 {
            let totalMB = Double(totalBytesExpected) / 1_048_576.0
            return String(format: "%.1f / %.1f MB", mb, totalMB)
        }
        return String(format: "%.1f MB", mb)
    }
}

public struct JellyfinDownloadedItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String // itemId
    public let title: String
    public let seriesName: String?
    public let seasonNumber: Int?
    public let episodeNumber: Int?
    public let productionYear: Int?
    public let targetSummary: String
    public let relativeVideoPath: String
    public let relativeSubtitlePath: String?
    public let fileSizeBytes: Int64
    public let downloadedAt: Date

    public var displaySubtitle: String {
        if let seriesName, let s = seasonNumber, let e = episodeNumber {
            return "\(seriesName) · S\(String(format: "%02d", s))E\(String(format: "%02d", e))"
        }
        if let year = productionYear {
            return String(year)
        }
        return "Movie"
    }
}

private struct PendingDownloadContext: Sendable {
    let item: JellyfinItem
    let plan: JellyfinTranscodePlan
    let videoDestinationURL: URL
    let relativeVideoPath: String
    let subtitleDestinationURL: URL?
    let relativeSubtitlePath: String?
}

/// Nonisolated URLSessionDownloadDelegate bridge so background callbacks never trigger Swift 6 @MainActor traps.
private final class JellyfinBackgroundSessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var onProgress: (@Sendable (Int, Int64, Int64) -> Void)?
    var onFinish: (@Sendable (Int, URL) -> Void)?
    var onError: (@Sendable (Int, Error) -> Void)?

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress?(downloadTask.taskIdentifier, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // Move to a safe temporary file before URLSession deletes `location` upon return
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")
        try? FileManager.default.removeItem(at: tempCopy)
        do {
            try FileManager.default.moveItem(at: location, to: tempCopy)
            onFinish?(downloadTask.taskIdentifier, tempCopy)
        } catch {
            onError?(downloadTask.taskIdentifier, error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            onError?(task.taskIdentifier, error)
        }
    }
}

@MainActor
public final class JellyfinDownloadManager: ObservableObject {
    public static let shared = JellyfinDownloadManager()

    @Published public private(set) var activeDownloads: [JellyfinActiveDownload] = []
    @Published public private(set) var completedItems: [JellyfinDownloadedItem] = []
    @Published public private(set) var customFolderName: String?

    private let customBookmarkKey = "jellyfin_custom_download_bookmark"
    private let delegateBridge = JellyfinBackgroundSessionDelegate()
    private lazy var backgroundSession: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: "com.calebwickham.downtify.jellyfin.downloads")
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        return URLSession(configuration: config, delegate: delegateBridge, delegateQueue: nil)
    }()

    private var taskContexts: [Int: PendingDownloadContext] = [:]
    private var activeTasks: [String: URLSessionDownloadTask] = [:]

    private let appSupportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Jellyfin", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    private var registryURL: URL {
        appSupportDir.appendingPathComponent("registry.json")
    }

    public var defaultDownloadsRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let root = docs.appendingPathComponent("Jellyfin Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private init() {
        setupDelegateCallbacks()
        loadRegistry()
        reconcileFiles()
        loadCustomFolderName()
    }

    private func setupDelegateCallbacks() {
        delegateBridge.onProgress = { [weak self] taskId, written, expected in
            Task { @MainActor [weak self] in
                guard let self, let ctx = self.taskContexts[taskId] else { return }
                if let idx = self.activeDownloads.firstIndex(where: { $0.id == ctx.item.id }) {
                    self.activeDownloads[idx].bytesWritten = written
                    self.activeDownloads[idx].totalBytesExpected = expected
                    self.activeDownloads[idx].state = .downloading
                }
            }
        }

        delegateBridge.onFinish = { [weak self] taskId, tempFileURL in
            Task { @MainActor [weak self] in
                await self?.handleDownloadFinished(taskId: taskId, tempFileURL: tempFileURL)
            }
        }

        delegateBridge.onError = { [weak self] taskId, error in
            Task { @MainActor [weak self] in
                guard let self, let ctx = self.taskContexts.removeValue(forKey: taskId) else { return }
                self.activeTasks.removeValue(forKey: ctx.item.id)
                if let idx = self.activeDownloads.firstIndex(where: { $0.id == ctx.item.id }) {
                    if (error as NSError).code == NSURLErrorCancelled {
                        self.activeDownloads.remove(at: idx)
                    } else {
                        self.activeDownloads[idx].state = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }

    // MARK: - Custom Files Folder Support

    public func setCustomDownloadFolder(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: customBookmarkKey)
            customFolderName = url.lastPathComponent
        }
    }

    public func clearCustomDownloadFolder() {
        UserDefaults.standard.removeObject(forKey: customBookmarkKey)
        customFolderName = nil
    }

    private func loadCustomFolderName() {
        if let url = resolveCustomFolderURL() {
            customFolderName = url.lastPathComponent
        } else {
            customFolderName = nil
        }
    }

    private func resolveCustomFolderURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: customBookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &isStale) else { return nil }
        return url
    }

    public func activeRootURL() -> URL {
        resolveCustomFolderURL() ?? defaultDownloadsRoot
    }

    // MARK: - Enqueue Download

    public func isDownloaded(itemId: String) -> Bool {
        completedItems.contains(where: { $0.id == itemId })
    }

    public func isDownloading(itemId: String) -> Bool {
        activeDownloads.contains(where: {
            if case .failed = $0.state { return false }
            return $0.id == itemId
        })
    }

    public func enqueueDownload(item: JellyfinItem, plan: JellyfinTranscodePlan, source: JellyfinMediaSource) {
        guard !isDownloading(itemId: item.id) else { return }

        let root = activeRootURL()
        let accessed = root.startAccessingSecurityScopedResource()
        defer { if accessed { root.stopAccessingSecurityScopedResource() } }

        let (relVideo, videoURL, relSub, subURL) = buildDestinationPaths(item: item, source: source, root: root, hasSidecarSub: plan.subtitleDownloadURL != nil)

        try? FileManager.default.createDirectory(at: videoURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let task = backgroundSession.downloadTask(with: plan.videoStreamURL)
        let context = PendingDownloadContext(
            item: item,
            plan: plan,
            videoDestinationURL: videoURL,
            relativeVideoPath: relVideo,
            subtitleDestinationURL: subURL,
            relativeSubtitlePath: relSub
        )
        taskContexts[task.taskIdentifier] = context
        activeTasks[item.id] = task

        let active = JellyfinActiveDownload(
            id: item.id,
            title: item.name,
            subtitle: item.seriesName ?? (item.productionYear.map { String($0) } ?? "Movie"),
            playSessionId: plan.playSessionId,
            targetSummary: plan.targetSummary,
            bytesWritten: 0,
            totalBytesExpected: 0,
            state: .queued
        )
        activeDownloads.removeAll(where: { $0.id == item.id })
        activeDownloads.append(active)
        task.resume()
    }

    public func cancelDownload(itemId: String) {
        if let task = activeTasks.removeValue(forKey: itemId) {
            if let ctx = taskContexts.removeValue(forKey: task.taskIdentifier) {
                let playSessionId = ctx.plan.playSessionId
                Task {
                    await stopServerTranscode(playSessionId: playSessionId)
                }
            }
            task.cancel()
        }
        activeDownloads.removeAll(where: { $0.id == itemId })
    }

    private func stopServerTranscode(playSessionId: String) async {
        guard let session = JellyfinSessionStore.shared.session else { return }
        guard let url = URL(string: "\(session.serverUrl)/Videos/ActiveEncodings?deviceId=\(session.deviceId)&playSessionId=\(playSessionId)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue("MediaBrowser Client=\"Downtify\", Device=\"iPhone\", DeviceId=\"\(session.deviceId)\", Version=\"1.0\", Token=\"\(session.accessToken)\"", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: req)
    }

    // MARK: - Completion

    private func handleDownloadFinished(taskId: Int, tempFileURL: URL) async {
        guard let ctx = taskContexts.removeValue(forKey: taskId) else {
            try? FileManager.default.removeItem(at: tempFileURL)
            return
        }
        activeTasks.removeValue(forKey: ctx.item.id)

        let root = activeRootURL()
        let accessed = root.startAccessingSecurityScopedResource()
        defer { if accessed { root.stopAccessingSecurityScopedResource() } }

        do {
            try FileManager.default.createDirectory(at: ctx.videoDestinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: ctx.videoDestinationURL)
            try FileManager.default.moveItem(at: tempFileURL, to: ctx.videoDestinationURL)

            if let subURL = ctx.plan.subtitleDownloadURL, let subDest = ctx.subtitleDestinationURL {
                if let (data, _) = try? await URLSession.shared.data(from: subURL) {
                    try? data.write(to: subDest, options: .atomic)
                }
            }

            let attrs = try? FileManager.default.attributesOfItem(atPath: ctx.videoDestinationURL.path)
            let fileSize = (attrs?[.size] as? Int64) ?? 0

            let record = JellyfinDownloadedItem(
                id: ctx.item.id,
                title: ctx.item.name,
                seriesName: ctx.item.seriesName,
                seasonNumber: ctx.item.parentIndexNumber,
                episodeNumber: ctx.item.indexNumber,
                productionYear: ctx.item.productionYear,
                targetSummary: ctx.plan.targetSummary,
                relativeVideoPath: ctx.relativeVideoPath,
                relativeSubtitlePath: ctx.relativeSubtitlePath,
                fileSizeBytes: fileSize,
                downloadedAt: Date()
            )

            completedItems.removeAll(where: { $0.id == record.id })
            completedItems.insert(record, at: 0)
            activeDownloads.removeAll(where: { $0.id == ctx.item.id })
            saveRegistry()
        } catch {
            try? FileManager.default.removeItem(at: tempFileURL)
            if let idx = activeDownloads.firstIndex(where: { $0.id == ctx.item.id }) {
                activeDownloads[idx].state = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - File Resolution & Deletion

    public func localVideoURL(for item: JellyfinDownloadedItem) -> URL {
        activeRootURL().appendingPathComponent(item.relativeVideoPath)
    }

    public func deleteDownloadedItem(_ item: JellyfinDownloadedItem) {
        let root = activeRootURL()
        let accessed = root.startAccessingSecurityScopedResource()
        defer { if accessed { root.stopAccessingSecurityScopedResource() } }

        try? FileManager.default.removeItem(at: root.appendingPathComponent(item.relativeVideoPath))
        if let relSub = item.relativeSubtitlePath {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(relSub))
        }
        completedItems.removeAll(where: { $0.id == item.id })
        saveRegistry()
    }

    public func reconcileFiles() {
        let root = activeRootURL()
        let accessed = root.startAccessingSecurityScopedResource()
        defer { if accessed { root.stopAccessingSecurityScopedResource() } }

        let beforeCount = completedItems.count
        completedItems.removeAll { !FileManager.default.fileExists(atPath: root.appendingPathComponent($0.relativeVideoPath).path) }
        if completedItems.count != beforeCount {
            saveRegistry()
        }
    }

    // MARK: - Path Helpers

    private func sanitize(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        return name.components(separatedBy: invalid).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func buildDestinationPaths(
        item: JellyfinItem,
        source: JellyfinMediaSource,
        root: URL,
        hasSidecarSub: Bool
    ) -> (String, URL, String?, URL?) {
        let height = source.videoStreams.first?.height ?? 1080
        let cleanTitle = sanitize(item.name)

        let relativeFolder: String
        let baseFilename: String

        if item.type == "Episode", let series = item.seriesName, !series.isEmpty {
            let cleanSeries = sanitize(series)
            let seasonNum = item.parentIndexNumber ?? 1
            let epNum = item.indexNumber ?? 1
            let seasonFolder = String(format: "Season %02d", seasonNum)
            let code = String(format: "S%02dE%02d", seasonNum, epNum)
            relativeFolder = "Shows/\(cleanSeries)/\(seasonFolder)"
            baseFilename = "\(cleanSeries) - \(code) - \(cleanTitle) [H264 \(height)p]"
        } else {
            let yearPart = item.productionYear.map { " (\($0))" } ?? ""
            relativeFolder = "Movies/\(cleanTitle)\(yearPart)"
            baseFilename = "\(cleanTitle)\(yearPart) [H264 \(height)p]"
        }

        let relVideo = "\(relativeFolder)/\(baseFilename).mp4"
        let videoURL = root.appendingPathComponent(relVideo)

        if hasSidecarSub {
            let relSub = "\(relativeFolder)/\(baseFilename).vtt"
            let subURL = root.appendingPathComponent(relSub)
            return (relVideo, videoURL, relSub, subURL)
        }
        return (relVideo, videoURL, nil, nil)
    }

    // MARK: - Registry Persistence

    private func loadRegistry() {
        guard let data = try? Data(contentsOf: registryURL),
              let decoded = try? JSONDecoder().decode([JellyfinDownloadedItem].self, from: data) else {
            return
        }
        self.completedItems = decoded
    }

    private func saveRegistry() {
        if let data = try? JSONEncoder().encode(completedItems) {
            try? data.write(to: registryURL, options: .atomic)
        }
    }
}
