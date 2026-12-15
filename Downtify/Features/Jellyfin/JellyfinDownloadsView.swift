import AVKit
import SwiftUI
import UniformTypeIdentifiers

public struct JellyfinDownloadsView: View {
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var downloadManager = JellyfinDownloadManager.shared

    @State private var playingItem: JellyfinDownloadedItem?
    @State private var showFolderPicker = false

    public init() {}

    public var body: some View {
        List {
            // Destination Folder Info
            Section("Files App Destination") {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(downloadManager.customFolderName ?? "On My iPhone → Downtify → Jellyfin Downloads")
                            .font(DowntifyFont.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(DowntifyColor.textPrimary)
                        Text("Movies & TV episodes are saved directly for offline use in Files.")
                            .font(.system(size: 11))
                            .foregroundColor(DowntifyColor.textSecondary)
                    }
                    Spacer()
                    Button("Choose") {
                        showFolderPicker = true
                    }
                    .font(DowntifyFont.caption)
                    .foregroundColor(DowntifyColor.primary)
                }

                if downloadManager.customFolderName != nil {
                    Button("Reset to Default Folder", role: .destructive) {
                        downloadManager.clearCustomDownloadFolder()
                    }
                    .font(DowntifyFont.caption)
                }
            }
            .listRowBackground(DowntifyColor.surfaceRaised)

            // Active Queue
            if !downloadManager.activeDownloads.isEmpty {
                Section("Active Transcodes & Downloads") {
                    ForEach(downloadManager.activeDownloads) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(DowntifyFont.cardTitle)
                                        .foregroundColor(DowntifyColor.textPrimary)
                                    Text(item.subtitle)
                                        .font(DowntifyFont.caption)
                                        .foregroundColor(DowntifyColor.textSecondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    downloadManager.cancelDownload(itemId: item.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 20))
                                        .foregroundColor(.red)
                                }
                                .buttonStyle(.plain)
                            }

                            if item.totalBytesExpected > 0 {
                                ProgressView(value: item.progress)
                                    .tint(DowntifyColor.primary)
                            } else {
                                ProgressView()
                                    .tint(DowntifyColor.primary)
                            }

                            HStack {
                                Text(item.downloadedMBText)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(DowntifyColor.textSecondary)
                                Spacer()
                                if case .failed(let msg) = item.state {
                                    Text(msg)
                                        .font(.system(size: 11))
                                        .foregroundColor(.red)
                                        .lineLimit(1)
                                } else {
                                    Text(item.targetSummary)
                                        .font(.system(size: 11))
                                        .foregroundColor(DowntifyColor.textTertiary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listRowBackground(DowntifyColor.surfaceRaised)
            }

            // Completed Offline Downloads
            Section("Saved in Files (\(downloadManager.completedItems.count))") {
                if downloadManager.completedItems.isEmpty {
                    Text("No downloaded Jellyfin videos yet.")
                        .font(DowntifyFont.body)
                        .foregroundColor(DowntifyColor.textSecondary)
                } else {
                    ForEach(downloadManager.completedItems) { item in
                        let fileURL = downloadManager.localVideoURL(for: item)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                JellyfinPosterImage(
                                    itemId: item.id,
                                    width: 52,
                                    height: 76,
                                    cornerRadius: 8
                                )

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(DowntifyFont.cardTitle)
                                        .foregroundColor(DowntifyColor.textPrimary)
                                        .lineLimit(2)

                                    Text(item.displaySubtitle)
                                        .font(DowntifyFont.caption)
                                        .foregroundColor(DowntifyColor.textSecondary)

                                    Text("\(item.targetSummary) · \(ByteCountFormatter.string(fromByteCount: item.fileSizeBytes, countStyle: .file))")
                                        .font(.system(size: 11))
                                        .foregroundColor(DowntifyColor.textTertiary)
                                        .lineLimit(2)
                                }
                            }

                            HStack(spacing: 10) {
                                Button {
                                    playingItem = item
                                } label: {
                                    Label("Play", systemImage: "play.fill")
                                        .font(DowntifyFont.caption)
                                        .fontWeight(.semibold)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(DowntifyColor.primary)
                                        .foregroundColor(.black)
                                        .cornerRadius(8)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    openInFiles(fileURL: fileURL)
                                } label: {
                                    Label("Files", systemImage: "folder")
                                        .font(DowntifyFont.caption)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(DowntifyColor.backgroundDark)
                                        .foregroundColor(DowntifyColor.textPrimary)
                                        .cornerRadius(8)
                                }
                                .buttonStyle(.plain)

                                ShareLink(item: fileURL) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 14))
                                        .padding(7)
                                        .background(DowntifyColor.backgroundDark)
                                        .foregroundColor(DowntifyColor.textPrimary)
                                        .cornerRadius(8)
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                Button(role: .destructive) {
                                    downloadManager.deleteDownloadedItem(item)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 14))
                                        .foregroundColor(.red)
                                        .padding(7)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .listRowBackground(DowntifyColor.surfaceRaised)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.currentBackground.ignoresSafeArea())
        .onAppear {
            downloadManager.reconcileFiles()
        }
        .sheet(item: $playingItem) { item in
            JellyfinLocalPlayerSheet(url: downloadManager.localVideoURL(for: item))
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showFolderPicker) {
            JellyfinFolderPicker { url in
                downloadManager.setCustomDownloadFolder(url: url)
            }
        }
    }

    private func openInFiles(fileURL: URL) {
        let folderURL = fileURL.deletingLastPathComponent()
        var components = URLComponents(url: folderURL, resolvingAgainstBaseURL: false)
        components?.scheme = "shareddocuments"
        if let sharedURL = components?.url {
            UIApplication.shared.open(sharedURL)
        }
    }
}

public struct JellyfinLocalPlayerSheet: UIViewControllerRepresentable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func makeUIViewController(context: Context) -> AVPlayerViewController {
        AudioPlayerManager.shared.pause()
        let controller = AVPlayerViewController()
        let player = AVPlayer(url: url)
        controller.player = player
        player.play()
        return controller
    }

    public func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {}
}

private struct JellyfinFolderPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                onPick(first)
            }
        }
    }
}
