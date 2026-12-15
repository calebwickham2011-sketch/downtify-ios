import SwiftUI

public struct JellyfinSeriesDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var langPrefs = JellyfinLanguagePreferences.shared

    public let series: JellyfinItem

    @State private var seasons: [JellyfinItem] = []
    @State private var selectedSeason: JellyfinItem?
    @State private var episodes: [JellyfinItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    public init(series: JellyfinItem) {
        self.series = series
    }

    public var body: some View {
        List {
            // Header
            HStack(alignment: .top, spacing: 14) {
                JellyfinPosterImage(
                    itemId: series.id,
                    tag: series.primaryImageTag,
                    width: 96,
                    height: 142,
                    cornerRadius: 10
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text(series.name)
                        .font(DowntifyFont.sectionTitle)
                        .foregroundColor(DowntifyColor.textPrimary)
                    if let year = series.productionYear {
                        Text(String(year))
                            .font(DowntifyFont.caption)
                            .foregroundColor(DowntifyColor.textSecondary)
                    }
                    if let overview = series.overview, !overview.isEmpty {
                        Text(overview)
                            .font(DowntifyFont.caption)
                            .foregroundColor(DowntifyColor.textSecondary)
                            .lineLimit(4)
                    }
                }
            }
            .listRowBackground(Color.clear)

            // Season Picker
            if !seasons.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(seasons) { season in
                            let isSelected = selectedSeason?.id == season.id
                            Button {
                                selectedSeason = season
                                Task { await loadEpisodes(seasonId: season.id) }
                            } label: {
                                Text(season.name)
                                    .font(DowntifyFont.caption)
                                    .fontWeight(.semibold)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(isSelected ? DowntifyColor.primary : DowntifyColor.surfaceRaised)
                                    .foregroundColor(isSelected ? .black : DowntifyColor.textPrimary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowBackground(Color.clear)
            }

            // Season Language Defaults
            if !episodes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Season Language Defaults")
                        .font(DowntifyFont.caption)
                        .foregroundColor(DowntifyColor.textSecondary)

                    HStack(spacing: 10) {
                        Picker("Audio", selection: $langPrefs.preferredAudioLanguage) {
                            ForEach(JellyfinLanguagePreferences.commonLanguages, id: \.code) { lang in
                                Text("Audio: \(lang.name)").tag(lang.code)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(DowntifyColor.primary)

                        Picker("Subtitles", selection: $langPrefs.preferredSubtitleLanguage) {
                            Text("Subs: None").tag("")
                            ForEach(JellyfinLanguagePreferences.commonLanguages.filter { !$0.code.isEmpty }, id: \.code) { lang in
                                Text("Subs: \(lang.name)").tag(lang.code)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(DowntifyColor.primary)
                    }

                    Button {
                        queueSeasonDownload()
                    } label: {
                        HStack {
                            Image(systemName: "arrow.down.circle.fill")
                            Text("Download Season (\(episodes.count) Episodes)")
                                .font(DowntifyFont.caption)
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(DowntifyColor.primary)
                        .foregroundColor(.black)
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(DowntifyColor.surfaceRaised)
                .cornerRadius(10)
                .listRowBackground(Color.clear)
            }

            if isLoading {
                HStack {
                    Spacer()
                    ProgressView().tint(DowntifyColor.primary)
                    Spacer()
                }
                .listRowBackground(Color.clear)
            } else if let errorMessage {
                Text(errorMessage)
                    .font(DowntifyFont.caption)
                    .foregroundColor(.red)
                    .listRowBackground(Color.clear)
            } else {
                ForEach(episodes) { episode in
                    NavigationLink {
                        JellyfinItemDetailView(item: episode)
                    } label: {
                        HStack(spacing: 12) {
                            JellyfinPosterImage(
                                itemId: episode.id,
                                tag: episode.primaryImageTag,
                                width: 92,
                                height: 54,
                                cornerRadius: 8
                            )

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    if episode.userData?.played == false || episode.userData?.played == nil {
                                        Circle()
                                            .fill(DowntifyColor.primary)
                                            .frame(width: 7, height: 7)
                                    }
                                    Text("E\(episode.indexNumber ?? 0) · \(episode.name)")
                                        .font(DowntifyFont.cardTitle)
                                        .foregroundColor(DowntifyColor.textPrimary)
                                        .lineLimit(2)
                                }

                                if episode.durationSeconds > 0 {
                                    Text("\(Int(episode.durationSeconds / 60)) min")
                                        .font(DowntifyFont.caption)
                                        .foregroundColor(DowntifyColor.textSecondary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .background(theme.currentBackground.ignoresSafeArea())
        .navigationTitle(series.name)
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
            if seasons.isEmpty {
                await loadSeasons()
            }
        }
    }

    private func loadSeasons() async {
        isLoading = true
        errorMessage = nil
        do {
            let fetched = try await JellyfinAPI.shared.fetchSeasons(seriesId: series.id)
            self.seasons = fetched
            if let first = fetched.first {
                self.selectedSeason = first
                await loadEpisodes(seasonId: first.id)
            } else {
                isLoading = false
            }
        } catch {
            self.errorMessage = error.localizedDescription
            self.isLoading = false
        }
    }

    private func loadEpisodes(seasonId: String) async {
        isLoading = true
        errorMessage = nil
        do {
            self.episodes = try await JellyfinAPI.shared.fetchEpisodes(seriesId: series.id, seasonId: seasonId)
        } catch {
            self.errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func queueSeasonDownload() {
        guard let session = JellyfinSessionStore.shared.session else { return }
        for episode in episodes {
            guard let source = episode.mediaSources?.first else { continue }
            let audio = langPrefs.defaultAudioStream(from: source.audioStreams)
            let sub = langPrefs.defaultSubtitleStream(from: source.subtitleStreams)
            let mode: JellyfinSubtitleMode = {
                guard let sub else { return .none }
                return JellyfinTranscodeBuilder.isBitmapSubtitle(sub) ? .burnIn : langPrefs.preferredSubtitleMode
            }()
            if let plan = JellyfinTranscodeBuilder.buildPlan(
                item: episode,
                source: source,
                session: session,
                audioStream: audio,
                subtitleStream: sub,
                subtitleMode: mode
            ) {
                JellyfinDownloadManager.shared.enqueueDownload(item: episode, plan: plan, source: source)
            }
        }
    }
}
