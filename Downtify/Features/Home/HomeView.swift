import SwiftUI

public struct HomeView: View {
    @ObservedObject var theme = ThemeManager.shared
    @ObservedObject var library = LibraryService.shared
    @ObservedObject var sessionStore = KeychainSessionStore.shared
    @ObservedObject var player = AudioPlayerManager.shared
    @State private var showSettings = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Header Greeting
                    HStack(spacing: 12) {
                        JellyfinTopLeftMenu()

                        VStack(alignment: .leading, spacing: 4) {
                            Text(greetingText)
                                .font(DowntifyFont.hero)
                                .foregroundColor(DowntifyColor.textPrimary)
                            
                            if let session = sessionStore.session {
                                Text("Connected to \(session.serverName.isEmpty ? "Downtify" : session.serverName)")
                                    .font(DowntifyFont.body)
                                    .foregroundColor(DowntifyColor.textSecondary)
                            }
                        }
                        Spacer()
                        
                        if library.isLoading {
                            ProgressView()
                                .tint(DowntifyColor.primary)
                                .padding(.trailing, 8)
                        }
                        
                        Button(action: { showSettings = true }) {
                            Image(systemName: DowntifyIcons.settings)
                                .font(.system(size: 19))
                                .foregroundColor(DowntifyColor.textPrimary)
                                .padding(10)
                                .background(Circle().fill(DowntifyColor.surfaceRaised))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    
                    // Quick Picks Grid (top playlists or albums)
                    if !quickPicks.isEmpty {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            ForEach(quickPicks, id: \.id) { pick in
                                HStack(spacing: 10) {
                                    if let coverUrl = pick.coverUrl {
                                        AuthenticatedArtworkImage(
                                            url: coverUrl,
                                            size: 52,
                                            cornerRadius: 6
                                        )
                                    } else {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 52, height: 52)
                                            .overlay(
                                                Image(systemName: "music.note")
                                                    .foregroundColor(.white.opacity(0.8))
                                            )
                                    }
                                    
                                    Text(pick.title)
                                        .font(DowntifyFont.cardTitle)
                                        .foregroundColor(DowntifyColor.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    
                                    Spacer(minLength: 0)
                                }
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(DowntifyColor.surfaceRaised)
                                )
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    
                    // Recently Played Tracks Carousel
                    if !player.recentlyPlayed.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: "Recently Played")

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(Array(player.recentlyPlayed.prefix(15).enumerated()), id: \.element.id) { idx, track in
                                        Button {
                                            AudioPlayerManager.shared.play(queue: player.recentlyPlayed, startingAt: idx, context: "Recently Played")
                                        } label: {
                                            VStack(alignment: .leading, spacing: 8) {
                                                let coverUrl = track.hasCover ? DowntifyAPI.shared.coverUrl(trackId: track.id, size: 300) : nil
                                                AuthenticatedArtworkImage(
                                                    url: coverUrl,
                                                    size: 132,
                                                    cornerRadius: DowntifyShape.coverRadius
                                                )

                                                Text(track.displayTitle)
                                                    .font(DowntifyFont.cardTitle)
                                                    .foregroundColor(DowntifyColor.textPrimary)
                                                    .lineLimit(1)
                                                    .frame(width: 132, alignment: .leading)

                                                Text(track.displayArtist)
                                                    .font(DowntifyFont.cardSubtitle)
                                                    .foregroundColor(DowntifyColor.textSecondary)
                                                    .lineLimit(1)
                                                    .frame(width: 132, alignment: .leading)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }

                    // Recently Added Albums Carousel
                    if !library.albums.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: "Recently Added")
                            
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(library.albums.prefix(10)) { album in
                                        NavigationLink(destination: AlbumDetailView(album: album)) {
                                            VStack(alignment: .leading, spacing: 8) {
                                                let coverUrl = album.coverTrackId.flatMap { DowntifyAPI.shared.coverUrl(trackId: $0, size: 300) }
                                                AuthenticatedArtworkImage(
                                                    url: coverUrl,
                                                    size: 140,
                                                    cornerRadius: DowntifyShape.coverRadius
                                                )
                                                
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(album.title)
                                                        .font(DowntifyFont.cardTitle)
                                                        .foregroundColor(DowntifyColor.textPrimary)
                                                        .lineLimit(1)
                                                    
                                                    Text(album.artist)
                                                        .font(DowntifyFont.cardSubtitle)
                                                        .foregroundColor(DowntifyColor.textSecondary)
                                                        .lineLimit(1)
                                                }
                                                .frame(width: 140, alignment: .leading)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                    
                    // Featured Artists Carousel
                    if !library.artists.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: "Artists in Your Library")
                            
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 16) {
                                    ForEach(library.artists.prefix(10)) { artist in
                                        VStack(spacing: 8) {
                                            let coverUrl = artist.coverTrackId.flatMap { DowntifyAPI.shared.coverUrl(trackId: $0, size: 300) }
                                            AuthenticatedArtworkImage(
                                                url: coverUrl,
                                                size: 110,
                                                cornerRadius: 55 // Circular avatar
                                            )
                                            
                                            Text(artist.name)
                                                .font(DowntifyFont.cardSubtitle)
                                                .foregroundColor(DowntifyColor.textPrimary)
                                                .lineLimit(1)
                                                .frame(width: 110)
                                        }
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                    
                    // Empty state if server has no music yet
                    if library.tracks.isEmpty && !library.isLoading {
                        VStack(spacing: 12) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 48))
                                .foregroundColor(DowntifyColor.textSecondary)
                            Text("No tracks found on server")
                                .font(DowntifyFont.sectionTitle)
                                .foregroundColor(DowntifyColor.textPrimary)
                            Text("Pull down to refresh or check your music folders.")
                                .font(DowntifyFont.caption)
                                .foregroundColor(DowntifyColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    }
                    
                    Spacer(minLength: 80)
                }
            }
            .background(theme.currentBackground.ignoresSafeArea())
            .refreshable {
                await library.refreshLibrary()
            }
            .task {
                library.startLiveSync()
                await library.refreshLibrary()
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
        }
    }
    
    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 { return "Good morning" }
        if hour < 18 { return "Good afternoon" }
        return "Good evening"
    }
    
    private struct QuickPickItem: Identifiable {
        let id: String
        let title: String
        let coverUrl: URL?
    }
    
    private var quickPicks: [QuickPickItem] {
        var items: [QuickPickItem] = []
        // Add Liked Songs
        if !library.likedTrackIds.isEmpty {
            items.append(QuickPickItem(id: "liked_songs", title: "Liked Songs", coverUrl: nil))
        }
        // Add top playlists
        for p in library.playlists.prefix(3) {
            let coverUrl = DowntifyAPI.shared.playlistCoverUrl(path: p.cover)
            items.append(QuickPickItem(id: "playlist_\(p.name)", title: p.title, coverUrl: coverUrl))
        }
        // Add top albums if space left
        for a in library.albums.prefix(6 - items.count) {
            let coverUrl = a.coverTrackId.flatMap { DowntifyAPI.shared.coverUrl(trackId: $0, size: 150) }
            items.append(QuickPickItem(id: "album_\(a.id)", title: a.title, coverUrl: coverUrl))
        }
        return items
    }
}
