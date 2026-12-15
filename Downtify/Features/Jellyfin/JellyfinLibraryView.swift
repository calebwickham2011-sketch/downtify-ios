import SwiftUI

public struct JellyfinPosterImage: View {
    public let itemId: String
    public let tag: String?
    public let width: CGFloat
    public let height: CGFloat
    public let cornerRadius: CGFloat

    @State private var uiImage: UIImage?

    public init(itemId: String, tag: String? = nil, width: CGFloat, height: CGFloat, cornerRadius: CGFloat = 10) {
        self.itemId = itemId
        self.tag = tag
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        ZStack {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(DowntifyColor.surfaceRaised)
                    .frame(width: width, height: height)
                    .overlay(
                        Image(systemName: "film")
                            .font(.system(size: min(width, height) * 0.28))
                            .foregroundColor(DowntifyColor.textTertiary)
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: itemId) {
            await load()
        }
    }

    private func load() async {
        guard let url = JellyfinAPI.shared.imageUrl(itemId: itemId, tag: tag, maxWidth: Int(width * 2)) else { return }
        if let cached = ArtworkCache.shared.image(for: url) {
            self.uiImage = cached
            return
        }
        let req = JellyfinAPI.shared.imageRequest(for: url)
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let img = UIImage(data: data) {
            ArtworkCache.shared.set(img, for: url)
            self.uiImage = img
        }
    }
}

public struct JellyfinLibraryView: View {
    @ObservedObject private var theme = ThemeManager.shared

    @State private var views: [JellyfinLibraryFolder] = []
    @State private var selectedViewId: String? = nil
    @State private var showCollectionsOnly: Bool = false
    @State private var selectedGenre: String? = nil
    @State private var searchText: String = ""
    @State private var items: [JellyfinItem] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            // Search Bar
            HStack(spacing: 8) {
                Image(systemName: DowntifyIcons.search)
                    .foregroundColor(DowntifyColor.textSecondary)
                TextField("Search Jellyfin...", text: $searchText)
                    .font(DowntifyFont.body)
                    .foregroundColor(DowntifyColor.textPrimary)
                    .autocorrectionDisabled()
                    .onSubmit {
                        Task { await loadItems() }
                    }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        Task { await loadItems() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(DowntifyColor.textTertiary)
                    }
                }
            }
            .padding(10)
            .background(DowntifyColor.surfaceRaised)
            .cornerRadius(10)
            .padding(.horizontal, 16)
            .padding(.top, 4)

            // Library Filter Pills
            if !views.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterPill(title: "All", viewId: nil, collections: false)
                        filterPill(title: "Collections", viewId: nil, collections: true)
                        ForEach(views) { view in
                            filterPill(title: view.name, viewId: view.id, collections: false)
                        }
                        Menu {
                            Button("All Genres") {
                                selectedGenre = nil
                                Task { await loadItems() }
                            }
                            ForEach(["Action", "Adventure", "Animation", "Comedy", "Drama", "Fantasy", "Horror", "Sci-Fi", "Thriller"], id: \.self) { g in
                                Button(g) {
                                    selectedGenre = g
                                    Task { await loadItems() }
                                }
                            }
                        } label: {
                            Text(selectedGenre ?? "Genre")
                                .font(DowntifyFont.caption)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(selectedGenre != nil ? DowntifyColor.primary : DowntifyColor.surfaceRaised)
                                .foregroundColor(selectedGenre != nil ? .black : DowntifyColor.textPrimary)
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }

            if isLoading && items.isEmpty {
                Spacer()
                ProgressView()
                    .tint(DowntifyColor.primary)
                Spacer()
            } else if let errorMessage, items.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Text(errorMessage)
                        .font(DowntifyFont.caption)
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        Task { await loadInitial() }
                    }
                    .foregroundColor(DowntifyColor.primary)
                }
                .padding()
                Spacer()
            } else if items.isEmpty {
                Spacer()
                Text("No movies or shows found.")
                    .font(DowntifyFont.body)
                    .foregroundColor(DowntifyColor.textSecondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(items) { item in
                            NavigationLink {
                                if item.type == "Series" {
                                    JellyfinSeriesDetailView(series: item)
                                } else {
                                    JellyfinItemDetailView(item: item)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    JellyfinPosterImage(
                                        itemId: item.id,
                                        tag: item.primaryImageTag,
                                        width: 110,
                                        height: 162,
                                        cornerRadius: 10
                                    )

                                    Text(item.name)
                                        .font(DowntifyFont.caption)
                                        .fontWeight(.semibold)
                                        .foregroundColor(DowntifyColor.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)

                                    if let year = item.productionYear {
                                        Text(String(year))
                                            .font(.system(size: 11))
                                            .foregroundColor(DowntifyColor.textTertiary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .refreshable {
                    await loadItems()
                }
            }
        }
        .background(theme.currentBackground.ignoresSafeArea())
        .task {
            if views.isEmpty && items.isEmpty {
                await loadInitial()
            }
        }
    }

    private func filterPill(title: String, viewId: String?, collections: Bool) -> some View {
        let isSelected = (selectedViewId == viewId) && (showCollectionsOnly == collections)
        return Button {
            selectedViewId = viewId
            showCollectionsOnly = collections
            Task { await loadItems() }
        } label: {
            Text(title)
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

    private func loadInitial() async {
        isLoading = true
        errorMessage = nil
        do {
            let fetchedViews = try await JellyfinAPI.shared.fetchViews()
            self.views = fetchedViews.filter {
                let t = $0.collectionType?.lowercased() ?? ""
                return t == "movies" || t == "tvshows" || t.isEmpty
            }
            await loadItems()
        } catch {
            self.errorMessage = error.localizedDescription
            self.isLoading = false
        }
    }

    private func loadItems() async {
        isLoading = true
        errorMessage = nil
        do {
            self.items = try await JellyfinAPI.shared.fetchItems(
                parentId: selectedViewId,
                searchTerm: searchText,
                includeItemTypes: showCollectionsOnly ? "BoxSet" : "Movie,Series",
                genres: selectedGenre
            )
        } catch {
            self.errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}
