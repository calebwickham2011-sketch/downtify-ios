import Foundation
import Network
import SwiftUI

/// Monitors device network connectivity (Wi-Fi / Cellular) using `NWPathMonitor`.
@MainActor
public final class NetworkMonitor: ObservableObject {
    public static let shared = NetworkMonitor()

    @Published public private(set) var isConnected: Bool = true
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.downtify.networkmonitor")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                self?.isConnected = satisfied
            }
        }
        monitor.start(queue: queue)
    }
}

private struct CachedLibrarySnapshot: Codable {
    let tracks: [Track]
    let playlists: [Playlist]
    let likedTrackIds: [String]
    let lastSyncDate: Date?
}

@MainActor
public class LibraryService: ObservableObject {
    public static let shared = LibraryService()
    
    @Published public private(set) var tracks: [Track] = []
    @Published public private(set) var albums: [Album] = []
    @Published public private(set) var artists: [Artist] = []
    @Published public private(set) var playlists: [Playlist] = []
    @Published public private(set) var likedTrackIds: Set<String> = []
    
    @Published public private(set) var isLoading = false
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var lastSyncDate: Date?
    
    private let api = DowntifyAPI.shared
    private let liveUpdates = LiveUpdatesClient.shared
    private let cacheUrl: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        return appSupport.appendingPathComponent("downtify_library_cache.json")
    }()
    
    public init() {
        loadFromDiskCache()

        // Register WebSocket live updates triggers
        liveUpdates.onLibraryChanged = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshLibrary()
            }
        }
        liveUpdates.onLikesChanged = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshLikes()
            }
        }
    }
    
    public func startLiveSync() {
        liveUpdates.start()
    }
    
    public func stopLiveSync() {
        liveUpdates.stop()
    }
    
    public func refreshLibrary() async {
        guard !isLoading else { return }
        guard NetworkMonitor.shared.isConnected else {
            self.errorMessage = "Offline — could not update library metadata."
            return
        }
        isLoading = true
        errorMessage = nil
        
        do {
            async let fetchedLibrary = api.fetchLibrary(since: 0)
            async let fetchedPlaylists = api.fetchPlaylists()
            async let fetchedLikes = api.fetchLikes()
            
            let (libResult, playlistsResult, likesResult) = try await (fetchedLibrary, fetchedPlaylists, fetchedLikes)
            let cleanTracks = Self.filterHiddenTracks(libResult.tracks)
            
            self.tracks = cleanTracks
            self.albums = LibraryGrouping.albums(from: cleanTracks)
            self.artists = LibraryGrouping.artists(from: cleanTracks)
            self.playlists = playlistsResult
            self.likedTrackIds = Set(likesResult)
            self.lastSyncDate = Date()
            self.isLoading = false
            saveToDiskCache()
        } catch {
            self.isLoading = false
            self.errorMessage = "Failed to update library: \(error.localizedDescription)"
            print("LibraryService refresh error: \(error)")
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    // MARK: - Disk Cache

    private func loadFromDiskCache() {
        guard let data = try? Data(contentsOf: cacheUrl),
              let snapshot = try? JSONDecoder().decode(CachedLibrarySnapshot.self, from: data) else {
            return
        }
        let cleanTracks = Self.filterHiddenTracks(snapshot.tracks)
        self.tracks = cleanTracks
        self.albums = LibraryGrouping.albums(from: cleanTracks)
        self.artists = LibraryGrouping.artists(from: cleanTracks)
        self.playlists = snapshot.playlists
        self.likedTrackIds = Set(snapshot.likedTrackIds)
        self.lastSyncDate = snapshot.lastSyncDate
    }

    private static func filterHiddenTracks(_ tracks: [Track]) -> [Track] {
        tracks.filter { track in
            let fileName = (track.file as NSString).lastPathComponent
            return !track.displayTitle.hasPrefix("._")
                && !track.title.hasPrefix("._")
                && !track.displayArtist.hasPrefix("._")
                && !track.artist.hasPrefix("._")
                && !track.album.hasPrefix("._")
                && !fileName.hasPrefix("._")
        }
    }

    private func saveToDiskCache() {
        let snapshot = CachedLibrarySnapshot(
            tracks: tracks,
            playlists: playlists,
            likedTrackIds: Array(likedTrackIds),
            lastSyncDate: lastSyncDate
        )
        let url = cacheUrl
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
    
    public func refreshLikes() async {
        do {
            let likes = try await api.fetchLikes()
            self.likedTrackIds = Set(likes)
        } catch {
            print("Failed to refresh likes: \(error)")
        }
    }
    
    public func toggleLike(trackId: String) async {
        let isCurrentlyLiked = likedTrackIds.contains(trackId)
        let target = !isCurrentlyLiked
        
        // Optimistic update
        if target {
            likedTrackIds.insert(trackId)
        } else {
            likedTrackIds.remove(trackId)
        }
        
        do {
            _ = try await api.setLike(trackId: trackId, liked: target)
        } catch {
            // Rollback on failure
            if isCurrentlyLiked {
                likedTrackIds.insert(trackId)
            } else {
                likedTrackIds.remove(trackId)
            }
        }
    }
    
    public func togglePlaylistFavorite(playlist: Playlist) async {
        let target = !playlist.favorite
        do {
            _ = try await api.setPlaylistFavorite(name: playlist.name, favorite: target)
            if let index = playlists.firstIndex(where: { $0.name == playlist.name }) {
                let updated = Playlist(
                    name: playlist.name,
                    liked: playlist.liked,
                    cover: playlist.cover,
                    trackIds: playlist.trackIds,
                    favorite: target,
                    displayName: playlist.displayName,
                    favoriteSupported: true
                )
                playlists[index] = updated
            }
        } catch {
            print("Failed to toggle playlist favorite: \(error)")
        }
    }
}
