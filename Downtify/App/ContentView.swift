import SwiftUI

public enum TabDestination: Hashable {
    case home
    case search
    case library
}

public struct ContentView: View {
    @ObservedObject var theme = ThemeManager.shared
    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var library = LibraryService.shared
    @State private var selectedTab: TabDestination = .home
    @State private var isNowPlayingExpanded = false

    public init() {}

    public var body: some View {
        ZStack(alignment: .bottom) {
            // Main Tab View
            TabView(selection: $selectedTab) {
                HomeView()
                    .tabItem {
                        Label("Home", systemImage: selectedTab == .home ? DowntifyIcons.home : DowntifyIcons.homeOutline)
                    }
                    .tag(TabDestination.home)

                SearchView()
                    .tabItem {
                        Label("Search", systemImage: DowntifyIcons.search)
                    }
                    .tag(TabDestination.search)

                LibraryView()
                    .tabItem {
                        Label("Library", systemImage: selectedTab == .library ? DowntifyIcons.library : DowntifyIcons.libraryOutline)
                    }
                    .tag(TabDestination.library)
            }
            .tint(DowntifyColor.primary)
            .toolbar(isNowPlayingExpanded ? .hidden : .visible, for: .tabBar)

            // Docked MiniPlayer — visible right above the TabBar when a track is active
            if player.currentTrack != nil && !isNowPlayingExpanded {
                MiniPlayerView(onExpand: {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) {
                        isNowPlayingExpanded = true
                    }
                })
                .padding(.horizontal, 10)
                .padding(.bottom, 54)
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .opacity
                ))
            }
            
            // Full-screen Expandable NowPlayingView (Opaque & covers entire screen)
            if isNowPlayingExpanded && player.currentTrack != nil {
                NowPlayingView(onDismiss: {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        isNowPlayingExpanded = false
                    }
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom),
                    removal: .move(edge: .bottom).combined(with: .opacity)
                ))
                .zIndex(100)
            }
        }
        .overlay(alignment: .top) {
            if let errorMessage = library.errorMessage, !isNowPlayingExpanded {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(errorMessage)
                        .font(DowntifyFont.caption)
                        .foregroundColor(DowntifyColor.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Retry") {
                        Task { await library.refreshLibrary() }
                    }
                    .font(DowntifyFont.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(DowntifyColor.primary)
                    Button {
                        library.clearError()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(DowntifyColor.textSecondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(DowntifyColor.surfaceRaised.opacity(0.96))
                .cornerRadius(12)
                .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 4)
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.35), value: player.currentTrack?.id)
        .animation(.spring(response: 0.38, dampingFraction: 0.85), value: isNowPlayingExpanded)
    }
}
