import SwiftUI

public struct JellyfinItemDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var sessionStore = JellyfinSessionStore.shared
    @ObservedObject private var langPrefs = JellyfinLanguagePreferences.shared
    @ObservedObject private var downloadManager = JellyfinDownloadManager.shared

    public let item: JellyfinItem

    @State private var mediaSources: [JellyfinMediaSource] = []
    @State private var isLoadingStreams = false
    @State private var selectedAudioIndex: Int?
    @State private var selectedSubtitleIndex: Int?
    @State private var selectedSubtitleMode: JellyfinSubtitleMode = JellyfinLanguagePreferences.shared.preferredSubtitleMode
    @State private var activePlayerRequest: JellyfinPlayerRequest?
    @State private var isPlayed: Bool = false
    @State private var isFavorite: Bool = false
    @State private var similarItems: [JellyfinItem] = []
    @State private var backdropImage: UIImage?

    public init(item: JellyfinItem) {
        self.item = item
    }

    private var activeSource: JellyfinMediaSource? {
        mediaSources.first ?? item.mediaSources?.first
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Backdrop Banner
                if let backdropImage {
                    Image(uiImage: backdropImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(height: 180)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .cornerRadius(12)
                }

                // Header
                HStack(alignment: .top, spacing: 14) {
                    JellyfinPosterImage(
                        itemId: item.id,
                        tag: item.primaryImageTag,
                        width: 108,
                        height: 160,
                        cornerRadius: 12
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        if let seriesName = item.seriesName, !seriesName.isEmpty {
                            Text(seriesName)
                                .font(DowntifyFont.caption)
                                .foregroundColor(DowntifyColor.primary)
                        }

                        Text(item.name)
                            .font(DowntifyFont.sectionTitle)
                            .foregroundColor(DowntifyColor.textPrimary)

                        HStack(spacing: 10) {
                            if let year = item.productionYear {
                                Text(String(year))
                            }
                            if item.durationSeconds > 0 {
                                Text("\(Int(item.durationSeconds / 60)) min")
                            }
                            if let rating = item.officialRating, !rating.isEmpty {
                                Text(rating)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(DowntifyColor.surfaceRaised)
                                    .cornerRadius(4)
                            }
                            if let community = item.communityRating, community > 0 {
                                Label(String(format: "%.1f", community), systemImage: "star.fill")
                                    .foregroundColor(.yellow)
                            }
                            if let container = activeSource?.container {
                                Text(container.uppercased())
                            }
                        }
                        .font(DowntifyFont.caption)
                        .foregroundColor(DowntifyColor.textSecondary)

                        if let genres = item.genres, !genres.isEmpty {
                            Text(genres.prefix(3).joined(separator: " · "))
                                .font(.system(size: 11))
                                .foregroundColor(DowntifyColor.textTertiary)
                        }

                        // Watched & Favorite Toggles
                        HStack(spacing: 10) {
                            Button {
                                Task {
                                    isPlayed.toggle()
                                    try? await JellyfinAPI.shared.setPlayed(itemId: item.id, played: isPlayed)
                                }
                            } label: {
                                Label(isPlayed ? "Watched" : "Mark Watched", systemImage: isPlayed ? "checkmark.circle.fill" : "checkmark.circle")
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(isPlayed ? DowntifyColor.primary.opacity(0.2) : DowntifyColor.surfaceRaised)
                                    .foregroundColor(isPlayed ? DowntifyColor.primary : DowntifyColor.textPrimary)
                                    .cornerRadius(8)
                            }
                            .buttonStyle(.plain)

                            Button {
                                Task {
                                    isFavorite.toggle()
                                    try? await JellyfinAPI.shared.setFavorite(itemId: item.id, favorite: isFavorite)
                                }
                            } label: {
                                Image(systemName: isFavorite ? "heart.fill" : "heart")
                                    .font(.system(size: 14, weight: .semibold))
                                    .padding(7)
                                    .background(DowntifyColor.surfaceRaised)
                                    .foregroundColor(isFavorite ? .red : DowntifyColor.textSecondary)
                                    .cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.top, 2)
                    }
                }

                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(DowntifyFont.body)
                        .foregroundColor(DowntifyColor.textSecondary)
                }

                // Play / Resume Buttons
                playbackActionButtons

                // Transcode Track Selection & Summary
                if let source = activeSource {
                    transcodeOptionsSection(source: source)
                }

                // Detected Media Streams
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Detected Media Streams")
                            .font(DowntifyFont.cardTitle)
                            .foregroundColor(DowntifyColor.textPrimary)
                        Spacer()
                        if isLoadingStreams {
                            ProgressView().tint(DowntifyColor.primary)
                        }
                    }

                    if let source = activeSource {
                        if let video = source.videoStreams.first {
                            streamCard(
                                icon: "video.fill",
                                title: "Video",
                                detail: videoSummary(video)
                            )
                        }

                        if !source.audioStreams.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Audio Tracks (\(source.audioStreams.count))")
                                    .font(DowntifyFont.caption)
                                    .foregroundColor(DowntifyColor.textSecondary)
                                ForEach(source.audioStreams) { audio in
                                    streamCard(
                                        icon: "speaker.wave.2.fill",
                                        title: audio.displayTitle ?? audio.localizedLanguageName,
                                        detail: audioSummary(audio)
                                    )
                                }
                            }
                        }

                        if !source.subtitleStreams.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Subtitle Tracks (\(source.subtitleStreams.count))")
                                    .font(DowntifyFont.caption)
                                    .foregroundColor(DowntifyColor.textSecondary)
                                ForEach(source.subtitleStreams) { sub in
                                    streamCard(
                                        icon: "captions.bubble.fill",
                                        title: sub.displayTitle ?? sub.localizedLanguageName,
                                        detail: subtitleSummary(sub)
                                    )
                                }
                            }
                        }
                    } else if !isLoadingStreams {
                        Text("No stream metadata available.")
                            .font(DowntifyFont.caption)
                            .foregroundColor(DowntifyColor.textTertiary)
                    }
                }

                // Cast & Crew
                if let people = item.people, !people.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cast & Crew")
                            .font(DowntifyFont.cardTitle)
                            .foregroundColor(DowntifyColor.textPrimary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(people.prefix(12)) { person in
                                    VStack(spacing: 4) {
                                        JellyfinPosterImage(
                                            itemId: person.id,
                                            tag: person.primaryImageTag,
                                            width: 60,
                                            height: 60,
                                            cornerRadius: 30
                                        )
                                        Text(person.name)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(DowntifyColor.textPrimary)
                                            .lineLimit(1)
                                        if let role = person.role, !role.isEmpty {
                                            Text(role)
                                                .font(.system(size: 10))
                                                .foregroundColor(DowntifyColor.textTertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .frame(width: 72)
                                }
                            }
                        }
                    }
                }

                // More Like This
                if !similarItems.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("More Like This")
                            .font(DowntifyFont.cardTitle)
                            .foregroundColor(DowntifyColor.textPrimary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(similarItems) { sim in
                                    NavigationLink {
                                        if sim.type == "Series" {
                                            JellyfinSeriesDetailView(series: sim)
                                        } else {
                                            JellyfinItemDetailView(item: sim)
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            JellyfinPosterImage(
                                                itemId: sim.id,
                                                tag: sim.primaryImageTag,
                                                width: 100,
                                                height: 148,
                                                cornerRadius: 8
                                            )
                                            Text(sim.name)
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundColor(DowntifyColor.textPrimary)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 100)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(theme.currentBackground.ignoresSafeArea())
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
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
        .task {
            isPlayed = item.userData?.played ?? false
            isFavorite = item.userData?.isFavorite ?? false
            await loadPlaybackInfo()
            await loadExtras()
        }
        .fullScreenCover(item: $activePlayerRequest) { req in
            JellyfinVideoPlayerView(
                url: req.url,
                itemId: item.id,
                mediaSourceId: activeSource?.id,
                resumeSeconds: req.resumeSeconds
            )
            .ignoresSafeArea()
        }
    }

    private struct JellyfinPlayerRequest: Identifiable {
        let id = UUID()
        let url: URL
        let resumeSeconds: Double
    }

    @ViewBuilder
    private var playbackActionButtons: some View {
        let resumeSecs = item.userData?.resumeSeconds ?? 0
        HStack(spacing: 10) {
            if resumeSecs > 5 {
                Button {
                    startPlayback(resumeSeconds: resumeSecs)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                        Text("Resume (\(formatResumeTime(resumeSecs)))")
                            .font(DowntifyFont.bodyBold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(DowntifyColor.primary)
                    .foregroundColor(.black)
                    .cornerRadius(12)
                }
                .buttonStyle(.plain)

                Button {
                    startPlayback(resumeSeconds: 0)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 16, weight: .semibold))
                        .padding(12)
                        .background(DowntifyColor.surfaceRaised)
                        .foregroundColor(DowntifyColor.textPrimary)
                        .cornerRadius(12)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    startPlayback(resumeSeconds: 0)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text("Play")
                            .font(DowntifyFont.bodyBold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(DowntifyColor.primary)
                    .foregroundColor(.black)
                    .cornerRadius(12)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func formatResumeTime(_ seconds: Double) -> String {
        let total = Int(seconds)
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    private func startPlayback(resumeSeconds: Double) {
        if let downloaded = downloadManager.completedItems.first(where: { $0.id == item.id }) {
            let localURL = downloadManager.localVideoURL(for: downloaded)
            if FileManager.default.fileExists(atPath: localURL.path) {
                activePlayerRequest = JellyfinPlayerRequest(url: localURL, resumeSeconds: resumeSeconds)
                return
            }
        }
        guard let session = sessionStore.session else { return }
        let source = activeSource
        let audio = source?.audioStreams.first(where: { $0.index == selectedAudioIndex }) ?? source?.audioStreams.first
        let sub = source?.subtitleStreams.first(where: { $0.index == selectedSubtitleIndex })
        if let streamURL = JellyfinTranscodeBuilder.buildStreamingURL(
            item: item,
            source: source,
            session: session,
            audioStream: audio,
            subtitleStream: sub,
            quality: langPrefs.streamingQuality
        ) {
            activePlayerRequest = JellyfinPlayerRequest(url: streamURL, resumeSeconds: resumeSeconds)
        }
    }

    private func streamCard(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundColor(DowntifyColor.primary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DowntifyFont.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(DowntifyColor.textPrimary)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundColor(DowntifyColor.textSecondary)
                }
            }
            Spacer()
        }
        .padding(10)
        .background(DowntifyColor.surfaceRaised)
        .cornerRadius(10)
    }

    private func videoSummary(_ video: JellyfinMediaStream) -> String {
        var parts: [String] = []
        if let w = video.width, let h = video.height {
            parts.append("\(w)×\(h)")
        }
        if let codec = video.codec {
            parts.append(codec.uppercased())
        }
        if let bitrate = video.bitRate, bitrate > 0 {
            parts.append(String(format: "%.1f Mbps", Double(bitrate) / 1_000_000.0))
        }
        return parts.joined(separator: " · ")
    }

    private func audioSummary(_ audio: JellyfinMediaStream) -> String {
        var parts: [String] = [audio.localizedLanguageName]
        if let codec = audio.codec { parts.append(codec.uppercased()) }
        if let layout = audio.channelLayout, !layout.isEmpty {
            parts.append(layout)
        } else if let ch = audio.channels {
            parts.append("\(ch)ch")
        }
        if audio.isDefault == true { parts.append("Default") }
        return parts.joined(separator: " · ")
    }

    private func subtitleSummary(_ sub: JellyfinMediaStream) -> String {
        var parts: [String] = [sub.localizedLanguageName]
        if let codec = sub.codec { parts.append(codec.uppercased()) }
        if sub.isDefault == true { parts.append("Default") }
        if sub.isForced == true { parts.append("Forced") }
        return parts.joined(separator: " · ")
    }

    private func loadPlaybackInfo() async {
        if let existing = item.mediaSources, !existing.isEmpty {
            self.mediaSources = existing
            applyDefaultTrackSelections(from: existing.first)
        }
        isLoadingStreams = true
        if let fetched = try? await JellyfinAPI.shared.fetchPlaybackInfo(itemId: item.id), !fetched.isEmpty {
            self.mediaSources = fetched
            applyDefaultTrackSelections(from: fetched.first)
        }
        isLoadingStreams = false
    }

    private func loadExtras() async {
        if let url = JellyfinAPI.shared.backdropUrl(itemId: item.id) {
            if let cached = ArtworkCache.shared.image(for: url) {
                self.backdropImage = cached
            } else {
                let req = JellyfinAPI.shared.imageRequest(for: url)
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse, http.statusCode == 200,
                   let img = UIImage(data: data) {
                    ArtworkCache.shared.set(img, for: url)
                    self.backdropImage = img
                }
            }
        }
        if let sim = try? await JellyfinAPI.shared.fetchSimilarItems(itemId: item.id) {
            self.similarItems = sim
        }
    }

    private func applyDefaultTrackSelections(from source: JellyfinMediaSource?) {
        guard let source else { return }
        if selectedAudioIndex == nil {
            selectedAudioIndex = langPrefs.defaultAudioStream(from: source.audioStreams)?.index
        }
        if selectedSubtitleIndex == nil {
            let sub = langPrefs.defaultSubtitleStream(from: source.subtitleStreams)
            selectedSubtitleIndex = sub?.index
            if let sub, JellyfinTranscodeBuilder.isBitmapSubtitle(sub) {
                selectedSubtitleMode = .burnIn
            }
        }
    }

    @ViewBuilder
    private func transcodeOptionsSection(source: JellyfinMediaSource) -> some View {
        let audioStreams = source.audioStreams
        let subtitleStreams = source.subtitleStreams
        let chosenAudio = audioStreams.first(where: { $0.index == selectedAudioIndex }) ?? audioStreams.first
        let chosenSub = subtitleStreams.first(where: { $0.index == selectedSubtitleIndex })
        let plan = sessionStore.session.flatMap { session in
            JellyfinTranscodeBuilder.buildPlan(
                item: item,
                source: source,
                session: session,
                audioStream: chosenAudio,
                subtitleStream: chosenSub,
                subtitleMode: selectedSubtitleMode
            )
        }

        VStack(alignment: .leading, spacing: 12) {
            Text("Transcode & Language Options")
                .font(DowntifyFont.cardTitle)
                .foregroundColor(DowntifyColor.textPrimary)

            if !audioStreams.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Audio Track")
                        .font(DowntifyFont.caption)
                        .foregroundColor(DowntifyColor.textSecondary)

                    Picker("Audio Track", selection: Binding(
                        get: { selectedAudioIndex ?? audioStreams.first?.index ?? 0 },
                        set: { selectedAudioIndex = $0 }
                    )) {
                        ForEach(audioStreams) { audio in
                            Text(audio.displayTitle ?? audioSummary(audio))
                                .tag(audio.index)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(DowntifyColor.primary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DowntifyColor.surfaceRaised)
                    .cornerRadius(10)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Subtitle Track")
                    .font(DowntifyFont.caption)
                    .foregroundColor(DowntifyColor.textSecondary)

                Picker("Subtitle Track", selection: $selectedSubtitleIndex) {
                    Text("None").tag(Int?.none)
                    ForEach(subtitleStreams) { sub in
                        Text(sub.displayTitle ?? subtitleSummary(sub))
                            .tag(Int?.some(sub.index))
                    }
                }
                .pickerStyle(.menu)
                .tint(DowntifyColor.primary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DowntifyColor.surfaceRaised)
                .cornerRadius(10)
                .onChange(of: selectedSubtitleIndex) { _, newIdx in
                    if let newIdx,
                       let sub = subtitleStreams.first(where: { $0.index == newIdx }),
                       JellyfinTranscodeBuilder.isBitmapSubtitle(sub) {
                        selectedSubtitleMode = .burnIn
                    }
                }
            }

            if chosenSub != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Subtitle Mode")
                        .font(DowntifyFont.caption)
                        .foregroundColor(DowntifyColor.textSecondary)

                    Picker("Subtitle Mode", selection: $selectedSubtitleMode) {
                        ForEach(JellyfinSubtitleMode.allCases.filter { $0 != .none }) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            if let plan {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(DowntifyColor.primary)
                    Text(plan.targetSummary)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(DowntifyColor.textPrimary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DowntifyColor.primary.opacity(0.14))
                .cornerRadius(10)

                if downloadManager.isDownloaded(itemId: item.id) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("Saved in Files")
                            .font(DowntifyFont.bodyBold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(DowntifyColor.surfaceRaised)
                    .foregroundColor(DowntifyColor.primary)
                    .cornerRadius(12)
                } else if downloadManager.isDownloading(itemId: item.id) {
                    Button(role: .destructive) {
                        downloadManager.cancelDownload(itemId: item.id)
                    } label: {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("Downloading... (Tap to Cancel)")
                                .font(DowntifyFont.bodyBold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(DowntifyColor.surfaceRaised)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        downloadManager.enqueueDownload(item: item, plan: plan, source: source)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill")
                            Text("Download H.264 to Files")
                                .font(DowntifyFont.bodyBold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(DowntifyColor.primary)
                        .foregroundColor(.black)
                        .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
