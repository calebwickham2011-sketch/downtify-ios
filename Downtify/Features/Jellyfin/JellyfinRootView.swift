import SwiftUI

public enum JellyfinRootTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case browse = "Browse"
    case downloads = "Downloads"
    case server = "Server"

    public var id: String { rawValue }
}

/// Top-left menu button shared across Downtify root tabs (Home, Search, Library).
public struct JellyfinTopLeftMenu: View {
    @ObservedObject private var sessionStore = JellyfinSessionStore.shared
    @ObservedObject private var downloadManager = JellyfinDownloadManager.shared
    @State private var presentedTab: JellyfinRootTab?

    public init() {}

    private var activeCount: Int {
        downloadManager.activeDownloads.filter {
            if case .failed = $0.state { return false }
            return true
        }.count
    }

    public var body: some View {
        Menu {
            Button {
                presentedTab = .home
            } label: {
                Label("Jellyfin Client", systemImage: "film.stack")
            }

            Button {
                presentedTab = .downloads
            } label: {
                Label(
                    activeCount > 0 ? "Jellyfin Downloads (\(activeCount))" : "Jellyfin Downloads",
                    systemImage: "arrow.down.circle"
                )
            }

            Button {
                presentedTab = .server
            } label: {
                Label(
                    sessionStore.session == nil ? "Connect Jellyfin Server" : "Jellyfin Server Settings",
                    systemImage: "server.rack"
                )
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(DowntifyColor.textPrimary)
                    .frame(width: 36, height: 36, alignment: .center)
                    .background(Circle().fill(DowntifyColor.surfaceRaised))
                    .contentShape(Circle())

                if activeCount > 0 {
                    Text("\(activeCount)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(DowntifyColor.primary)
                        .clipShape(Capsule())
                        .offset(x: 4, y: -4)
                }
            }
        }
        .accessibilityLabel("Menu")
        .fullScreenCover(item: $presentedTab) { tab in
            JellyfinRootView(initialTab: tab)
        }
    }
}

public struct JellyfinRootView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var sessionStore = JellyfinSessionStore.shared
    @ObservedObject private var langPrefs = JellyfinLanguagePreferences.shared

    @State private var selectedTab: JellyfinRootTab

    public init(initialTab: JellyfinRootTab = .home) {
        _selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        NavigationStack {
            Group {
                if let session = sessionStore.session {
                    VStack(spacing: 0) {
                        Picker("Section", selection: $selectedTab) {
                            ForEach(JellyfinRootTab.allCases) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                        switch selectedTab {
                        case .home:
                            JellyfinHomeView()
                        case .browse:
                            JellyfinLibraryView()
                        case .downloads:
                            JellyfinDownloadsView()
                        case .server:
                            serverStatusView(session: session)
                        }
                    }
                } else {
                    JellyfinConnectView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.currentBackground.ignoresSafeArea())
            .navigationTitle(sessionStore.session?.serverName ?? "Jellyfin")
            .navigationBarTitleDisplayMode(.inline)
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
        }
    }

    private func placeholderView(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundColor(DowntifyColor.primary)
            Text(title)
                .font(DowntifyFont.sectionTitle)
                .foregroundColor(DowntifyColor.textPrimary)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(DowntifyFont.body)
                .foregroundColor(DowntifyColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Spacer()
        }
    }

    private func serverStatusView(session: JellyfinSession) -> some View {
        List {
            Section("Connected Server") {
                LabeledContent("Server", value: session.serverName)
                LabeledContent("Address", value: session.serverUrl)
                LabeledContent("User", value: session.username)
                LabeledContent("Files Folder", value: "On My iPhone → Downtify")
            }
            .listRowBackground(DowntifyColor.surfaceRaised)

            Section("Preferred Transcode Languages") {
                Picker("Default Audio", selection: $langPrefs.preferredAudioLanguage) {
                    ForEach(JellyfinLanguagePreferences.commonLanguages, id: \.code) { lang in
                        Text(lang.name).tag(lang.code)
                    }
                }

                Picker("Default Subtitles", selection: $langPrefs.preferredSubtitleLanguage) {
                    Text("None").tag("")
                    ForEach(JellyfinLanguagePreferences.commonLanguages.filter { !$0.code.isEmpty }, id: \.code) { lang in
                        Text(lang.name).tag(lang.code)
                    }
                }

                Picker("Default Subtitle Mode", selection: $langPrefs.preferredSubtitleMode) {
                    ForEach(JellyfinSubtitleMode.allCases.filter { $0 != .none }) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                Picker("Wi-Fi Streaming Quality", selection: $langPrefs.streamingQuality) {
                    ForEach(JellyfinStreamingQuality.allCases) { q in
                        Text(q.rawValue).tag(q)
                    }
                }

                Picker("Cellular Streaming Quality", selection: $langPrefs.cellularStreamingQuality) {
                    ForEach(JellyfinStreamingQuality.allCases) { q in
                        Text(q.rawValue).tag(q)
                    }
                }
            }
            .listRowBackground(DowntifyColor.surfaceRaised)

            Section {
                Button(role: .destructive) {
                    sessionStore.clear()
                } label: {
                    Label("Sign Out of Jellyfin", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
            .listRowBackground(DowntifyColor.surfaceRaised)
        }
        .scrollContentBackground(.hidden)
    }
}
