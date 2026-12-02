import CryptoKit
import SwiftUI

public final class ArtworkCache: @unchecked Sendable {
    public static let shared = ArtworkCache()
    private let cache = NSCache<NSURL, UIImage>()
    private let diskDirectory: URL
    private let ioQueue = DispatchQueue(label: "com.downtify.artworkcache", qos: .utility)
    
    private init() {
        cache.countLimit = 200
        cache.totalCostLimit = 100 * 1024 * 1024 // 100MB
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDirectory = caches.appendingPathComponent("ArtworkCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    private func diskUrl(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent("\(hex).img")
    }
    
    public func image(for url: URL) -> UIImage? {
        if let mem = cache.object(forKey: url as NSURL) {
            return mem
        }
        let fileUrl = diskUrl(for: url)
        if let data = try? Data(contentsOf: fileUrl),
           let diskImage = UIImage(data: data) {
            cache.setObject(diskImage, forKey: url as NSURL)
            return diskImage
        }
        return nil
    }
    
    public func set(_ image: UIImage, for url: URL) {
        cache.setObject(image, forKey: url as NSURL)
        let fileUrl = diskUrl(for: url)
        ioQueue.async {
            if let data = image.jpegData(compressionQuality: 0.85) ?? image.pngData() {
                try? data.write(to: fileUrl, options: .atomic)
            }
        }
    }
}

public struct AuthenticatedArtworkImage: View {
    public let url: URL?
    public let size: CGFloat
    public let cornerRadius: CGFloat
    
    @State private var uiImage: UIImage?
    @State private var isLoading = false
    
    public init(url: URL?, size: CGFloat, cornerRadius: CGFloat = 12) {
        self.url = url
        self.size = size
        self.cornerRadius = cornerRadius
    }
    
    public var body: some View {
        ZStack {
            if let image = uiImage {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipped()
            } else {
                // Placeholder gradient
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.purple.opacity(0.7), Color.blue.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: size, height: size)
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: size * 0.35))
                            .foregroundColor(.white.opacity(0.5))
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onAppear {
            loadImage()
        }
        .onChange(of: url) { _, _ in
            loadImage()
        }
    }
    
    private func loadImage() {
        guard let url = url else { return }
        if let cached = ArtworkCache.shared.image(for: url) {
            self.uiImage = cached
            return
        }
        guard NetworkMonitor.shared.isConnected else { return }
        guard !isLoading else { return }
        isLoading = true
        
        let token = KeychainSessionStore.shared.session?.token
        var request = URLRequest(url: url)
        if let token = token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        
        Task {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let image = UIImage(data: data) else {
                    await MainActor.run { isLoading = false }
                    return
                }
                ArtworkCache.shared.set(image, for: url)
                await MainActor.run {
                    self.uiImage = image
                    self.isLoading = false
                }
            } catch {
                await MainActor.run { isLoading = false }
            }
        }
    }
}
