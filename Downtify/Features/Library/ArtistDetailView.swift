import SwiftUI

public struct ArtistDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var downloadManager = OfflineDownloadManager.shared

    public let artist: Artist

    public init(artist: Artist) {
        self.artist = artist
    }

    private var sortedAlbums: [Album] {
        artist.albums.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var sortedTracks: [Track] {
        artist.tracks.sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
    }

    public var body: some View {
        List {
            // Artist Header
            VStack(spacing: 14) {
                let coverUrl = artist.coverTrackId.flatMap { DowntifyAPI.shared.coverUrl(trackId: $0, size: 400) }
                AuthenticatedArtworkImage(url: coverUrl, size: 150, cornerRadius: 75)
                    .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)

                VStack(spacing: 4) {
                    Text(artist.name)
                        .font(DowntifyFont.sectionTitle)
                        .foregroundColor(DowntifyColor.textPrimary)
                        .multilineTextAlignment(.center)

                    Text("\(artist.albums.count) albums · \(artist.tracks.count) tracks")
                        .font(DowntifyFont.caption)
                        .foregroundColor(DowntifyColor.textSecondary)
                }

                // Play & Shuffle
                if !sortedTracks.isEmpty {
                    HStack(spacing: 12) {
                        Button {
                            AudioPlayerManager.shared.play(queue: sortedTracks.shuffled(), startingAt: 0, context: "Artist: \(artist.name)")
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: DowntifyIcons.shuffle)
                                Text("Shuffle")
                            }
                            .font(DowntifyFont.bodyBold)
                            .foregroundColor(DowntifyColor.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(DowntifyColor.surfaceRaised)
                            .cornerRadius(10)
                        }
                        .buttonStyle(.plain)

                        Button {
                            AudioPlayerManager.shared.play(queue: sortedTracks, startingAt: 0, context: "Artist: \(artist.name)")
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: DowntifyIcons.play)
                                Text("Play")
                            }
                            .font(DowntifyFont.bodyBold)
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(DowntifyColor.primary)
                            .cornerRadius(10)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
            }
            .listRowBackground(Color.clear)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            // Albums Section
            if !sortedAlbums.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(sortedAlbums) { album in
                                NavigationLink(destination: AlbumDetailView(album: album)) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        let coverUrl = album.coverTrackId.flatMap { DowntifyAPI.shared.coverUrl(trackId: $0, size: 300) }
                                        AuthenticatedArtworkImage(
                                            url: coverUrl,
                                            size: 132,
                                            cornerRadius: DowntifyShape.coverRadius
                                        )
                                        Text(album.title)
                                            .font(DowntifyFont.caption)
                                            .fontWeight(.semibold)
                                            .foregroundColor(DowntifyColor.textPrimary)
                                            .lineLimit(1)
                                        if !album.year.isEmpty {
                                            Text(album.year)
                                                .font(.system(size: 11))
                                                .foregroundColor(DowntifyColor.textTertiary)
                                        }
                                    }
                                    .frame(width: 132)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color.clear)
                } header: {
                    Text("Albums")
                        .font(DowntifyFont.sectionTitle)
                        .foregroundColor(DowntifyColor.textPrimary)
                        .textCase(nil)
                }
            }

            // Songs Section
            if !sortedTracks.isEmpty {
                Section {
                    ForEach(Array(sortedTracks.enumerated()), id: \.element.id) { idx, track in
                        HStack(spacing: 12) {
                            Button {
                                AudioPlayerManager.shared.play(queue: sortedTracks, startingAt: idx, context: "Artist: \(artist.name)")
                            } label: {
                                HStack(spacing: 12) {
                                    let coverUrl = track.hasCover ? DowntifyAPI.shared.coverUrl(trackId: track.id, size: 120) : nil
                                    AuthenticatedArtworkImage(url: coverUrl, size: 46, cornerRadius: 8)

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.displayTitle)
                                            .font(DowntifyFont.cardTitle)
                                            .foregroundColor(
                                                player.currentTrack?.id == track.id
                                                    ? DowntifyColor.primary
                                                    : DowntifyColor.textPrimary
                                            )
                                            .lineLimit(1)

                                        HStack(spacing: 6) {
                                            if downloadManager.isDownloaded(trackId: track.id) {
                                                Image(systemName: "arrow.down.circle.fill")
                                                    .font(.system(size: 11))
                                                    .foregroundColor(DowntifyColor.primary)
                                            }
                                            Text(track.album)
                                                .font(DowntifyFont.caption)
                                                .foregroundColor(DowntifyColor.textSecondary)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Menu {
                                if downloadManager.isDownloaded(trackId: track.id) {
                                    Button(role: .destructive) {
                                        downloadManager.removeDownload(trackId: track.id)
                                    } label: {
                                        Label("Remove from Downloads", systemImage: "trash")
                                    }
                                } else if downloadManager.isDownloading(trackId: track.id) {
                                    Label("Downloading...", systemImage: "arrow.down.circle")
                                } else {
                                    Button {
                                        downloadManager.downloadTrack(track: track)
                                    } label: {
                                        Label("Download", systemImage: "arrow.down.circle")
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundColor(DowntifyColor.textSecondary)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Text(formatDuration(track.duration))
                                .font(DowntifyFont.caption.monospacedDigit())
                                .foregroundColor(DowntifyColor.textTertiary)
                        }
                        .listRowBackground(Color.clear)
                    }
                } header: {
                    Text("Songs")
                        .font(DowntifyFont.sectionTitle)
                        .foregroundColor(DowntifyColor.textPrimary)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: 84)
        }
        .background(DowntifyColor.backgroundDark.ignoresSafeArea())
        .navigationTitle(artist.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: { dismiss() }) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(DowntifyColor.primary)
                        .frame(width: 36, height: 36, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        let m = Int(seconds) / 60
        let s = Int(seconds) % 60
        return String(format: "%d:%02d", m, s)
    }
}
