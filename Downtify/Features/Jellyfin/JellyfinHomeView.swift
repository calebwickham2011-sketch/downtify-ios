import SwiftUI

public struct JellyfinHomeView: View {
    @ObservedObject private var theme = ThemeManager.shared

    @State private var resumeItems: [JellyfinItem] = []
    @State private var nextUpItems: [JellyfinItem] = []
    @State private var latestItems: [JellyfinItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if isLoading && resumeItems.isEmpty && nextUpItems.isEmpty && latestItems.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView().tint(DowntifyColor.primary)
                        Spacer()
                    }
                    .padding(.top, 40)
                } else if let errorMessage, resumeItems.isEmpty && nextUpItems.isEmpty && latestItems.isEmpty {
                    VStack(spacing: 10) {
                        Text(errorMessage)
                            .font(DowntifyFont.caption)
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                        Button("Retry") {
                            Task { await loadHome() }
                        }
                        .foregroundColor(DowntifyColor.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                }

                if !resumeItems.isEmpty {
                    carouselSection(title: "Continue Watching", items: resumeItems, showProgress: true)
                }

                if !nextUpItems.isEmpty {
                    carouselSection(title: "Next Up", items: nextUpItems, showProgress: false)
                }

                if !latestItems.isEmpty {
                    carouselSection(title: "Latest Movies & Shows", items: latestItems, showProgress: false)
                }
            }
            .padding(.vertical, 12)
        }
        .background(theme.currentBackground.ignoresSafeArea())
        .refreshable {
            await loadHome()
        }
        .task {
            if resumeItems.isEmpty && nextUpItems.isEmpty && latestItems.isEmpty {
                await loadHome()
            }
        }
    }

    private func carouselSection(title: String, items: [JellyfinItem], showProgress: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(DowntifyFont.sectionTitle)
                .foregroundColor(DowntifyColor.textPrimary)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(items) { item in
                        NavigationLink {
                            if item.type == "Series" {
                                JellyfinSeriesDetailView(series: item)
                            } else {
                                JellyfinItemDetailView(item: item)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .bottom) {
                                    JellyfinPosterImage(
                                        itemId: item.id,
                                        tag: item.primaryImageTag,
                                        width: 120,
                                        height: 176,
                                        cornerRadius: 10
                                    )

                                    if showProgress && item.progressFraction > 0 {
                                        GeometryReader { geo in
                                            Rectangle()
                                                .fill(DowntifyColor.primary)
                                                .frame(width: geo.size.width * CGFloat(item.progressFraction), height: 4)
                                        }
                                        .frame(height: 4)
                                        .background(Color.black.opacity(0.6))
                                        .clipShape(RoundedRectangle(cornerRadius: 2))
                                        .padding(.horizontal, 4)
                                        .padding(.bottom, 4)
                                    }
                                }

                                Text(item.seriesName ?? item.name)
                                    .font(DowntifyFont.caption)
                                    .fontWeight(.semibold)
                                    .foregroundColor(DowntifyColor.textPrimary)
                                    .lineLimit(1)

                                if item.type == "Episode", let s = item.parentIndexNumber, let e = item.indexNumber {
                                    Text("S\(s)E\(e) · \(item.name)")
                                        .font(.system(size: 11))
                                        .foregroundColor(DowntifyColor.textSecondary)
                                        .lineLimit(1)
                                } else if let year = item.productionYear {
                                    Text(String(year))
                                        .font(.system(size: 11))
                                        .foregroundColor(DowntifyColor.textTertiary)
                                }
                            }
                            .frame(width: 120)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func loadHome() async {
        isLoading = true
        errorMessage = nil
        do {
            async let resume = JellyfinAPI.shared.fetchResumeItems()
            async let nextUp = JellyfinAPI.shared.fetchNextUp()
            async let latest = JellyfinAPI.shared.fetchLatestMedia()

            let (r, n, l) = try await (resume, nextUp, latest)
            self.resumeItems = r
            self.nextUpItems = n
            self.latestItems = l
        } catch {
            self.errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
