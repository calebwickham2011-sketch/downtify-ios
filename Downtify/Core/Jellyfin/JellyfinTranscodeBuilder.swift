import Foundation

public enum JellyfinStreamingQuality: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto = "Auto"
    case directPlay = "Direct Play (Original)"
    case transcodeH264AAC = "Transcode (H.264 / AAC)"
    case mbps20 = "20 Mbps (1080p+)"
    case mbps10 = "10 Mbps (1080p)"
    case mbps5 = "5 Mbps (720p)"
    case mbps2 = "2 Mbps (Data Saver)"

    public var id: String { rawValue }

    public var maxBitrate: Int? {
        switch self {
        case .auto, .directPlay, .transcodeH264AAC: return nil
        case .mbps20: return 20_000_000
        case .mbps10: return 10_000_000
        case .mbps5: return 5_000_000
        case .mbps2: return 2_000_000
        }
    }
}

public enum JellyfinSubtitleMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case none = "None"
    case sidecar = "Sidecar (.vtt)"
    case embed = "Embed"
    case burnIn = "Burn-In"

    public var id: String { rawValue }
}

@MainActor
public final class JellyfinLanguagePreferences: ObservableObject {
    public static let shared = JellyfinLanguagePreferences()

    private let audioKey = "jellyfin_pref_audio_lang"
    private let subtitleKey = "jellyfin_pref_sub_lang"
    private let subtitleModeKey = "jellyfin_pref_sub_mode"
    private let streamQualityKey = "jellyfin_pref_stream_quality"
    private let cellularStreamQualityKey = "jellyfin_pref_cellular_stream_quality"

    public static let commonLanguages: [(code: String, name: String)] = [
        ("", "Default / Auto"),
        ("eng", "English"),
        ("jpn", "Japanese"),
        ("spa", "Spanish"),
        ("fra", "French"),
        ("deu", "German"),
        ("por", "Portuguese"),
        ("ita", "Italian"),
        ("kor", "Korean"),
        ("zho", "Chinese")
    ]

    @Published public var preferredAudioLanguage: String {
        didSet { UserDefaults.standard.set(preferredAudioLanguage, forKey: audioKey) }
    }

    @Published public var preferredSubtitleLanguage: String {
        didSet { UserDefaults.standard.set(preferredSubtitleLanguage, forKey: subtitleKey) }
    }

    @Published public var preferredSubtitleMode: JellyfinSubtitleMode {
        didSet { UserDefaults.standard.set(preferredSubtitleMode.rawValue, forKey: subtitleModeKey) }
    }

    @Published public var streamingQuality: JellyfinStreamingQuality {
        didSet { UserDefaults.standard.set(streamingQuality.rawValue, forKey: streamQualityKey) }
    }

    @Published public var cellularStreamingQuality: JellyfinStreamingQuality {
        didSet { UserDefaults.standard.set(cellularStreamingQuality.rawValue, forKey: cellularStreamQualityKey) }
    }

    private init() {
        self.preferredAudioLanguage = UserDefaults.standard.string(forKey: audioKey) ?? "eng"
        self.preferredSubtitleLanguage = UserDefaults.standard.string(forKey: subtitleKey) ?? "eng"
        let rawMode = UserDefaults.standard.string(forKey: subtitleModeKey) ?? JellyfinSubtitleMode.sidecar.rawValue
        self.preferredSubtitleMode = JellyfinSubtitleMode(rawValue: rawMode) ?? .sidecar
        let rawQuality = UserDefaults.standard.string(forKey: streamQualityKey) ?? JellyfinStreamingQuality.auto.rawValue
        self.streamingQuality = JellyfinStreamingQuality(rawValue: rawQuality) ?? .auto
        let rawCell = UserDefaults.standard.string(forKey: cellularStreamQualityKey) ?? JellyfinStreamingQuality.mbps5.rawValue
        self.cellularStreamingQuality = JellyfinStreamingQuality(rawValue: rawCell) ?? .mbps5
    }

    public func defaultAudioStream(from streams: [JellyfinMediaStream]) -> JellyfinMediaStream? {
        if !preferredAudioLanguage.isEmpty,
           let match = streams.first(where: { ($0.language ?? "").lowercased().hasPrefix(preferredAudioLanguage.lowercased()) }) {
            return match
        }
        return streams.first(where: { $0.isDefault == true }) ?? streams.first
    }

    public func defaultSubtitleStream(from streams: [JellyfinMediaStream]) -> JellyfinMediaStream? {
        guard !preferredSubtitleLanguage.isEmpty else { return nil }
        if let match = streams.first(where: { ($0.language ?? "").lowercased().hasPrefix(preferredSubtitleLanguage.lowercased()) }) {
            return match
        }
        return streams.first(where: { $0.isDefault == true })
    }
}

public struct JellyfinTranscodePlan: Sendable {
    public let videoStreamURL: URL
    public let subtitleDownloadURL: URL?
    public let playSessionId: String
    public let targetSummary: String
    public let audioMethodSummary: String
    public let subtitleMode: JellyfinSubtitleMode
}

public enum JellyfinTranscodeBuilder {
    private static let mp4CopyCompatibleAudioCodecs: Set<String> = [
        "aac", "ac3", "eac3", "alac", "mp3"
    ]

    private static let bitmapSubtitleCodecs: Set<String> = [
        "pgssub", "pgs", "dvdsub", "vobsub", "dvbsub"
    ]

    public static func isBitmapSubtitle(_ stream: JellyfinMediaStream) -> Bool {
        if stream.isTextSubtitleStream == false { return true }
        let codec = (stream.codec ?? "").lowercased()
        return bitmapSubtitleCodecs.contains(codec)
    }

    public static func isAudioCopyCompatible(_ stream: JellyfinMediaStream) -> Bool {
        let codec = (stream.codec ?? "").lowercased()
        return mp4CopyCompatibleAudioCodecs.contains(codec)
    }

    public static func buildPlan(
        item: JellyfinItem,
        source: JellyfinMediaSource,
        session: JellyfinSession,
        audioStream: JellyfinMediaStream?,
        subtitleStream: JellyfinMediaStream?,
        subtitleMode: JellyfinSubtitleMode
    ) -> JellyfinTranscodePlan? {
        let playSessionId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        guard var components = URLComponents(string: "\(session.serverUrl)/Videos/\(item.id)/stream.mp4") else {
            return nil
        }

        var query: [URLQueryItem] = [
            URLQueryItem(name: "Static", value: "false"),
            URLQueryItem(name: "MediaSourceId", value: source.id),
            URLQueryItem(name: "DeviceId", value: session.deviceId),
            URLQueryItem(name: "PlaySessionId", value: playSessionId),
            URLQueryItem(name: "api_key", value: session.accessToken),
            URLQueryItem(name: "VideoCodec", value: "h264"),
            URLQueryItem(name: "Profile", value: "high"),
            URLQueryItem(name: "MaxVideoBitDepth", value: "8")
        ]

        // Preserve source video resolution with higher H.264 compression (~30% of source bitrate, capped at 4.5 Mbps)
        let video = source.videoStreams.first
        if let w = video?.width, w > 0 {
            query.append(URLQueryItem(name: "MaxWidth", value: "\(w)"))
        }
        if let h = video?.height, h > 0 {
            query.append(URLQueryItem(name: "MaxHeight", value: "\(h)"))
        }
        let compressedVideoBitrate: Int = {
            if let vBitrate = video?.bitRate, vBitrate > 0 {
                return min(max(Int(Double(vBitrate) * 0.30), 1_200_000), 4_500_000)
            }
            return 3_500_000
        }()
        query.append(URLQueryItem(name: "VideoBitRate", value: "\(compressedVideoBitrate)"))

        // Audio track & same-as-source audio quality
        let audioMethodSummary: String
        if let audio = audioStream {
            query.append(URLQueryItem(name: "AudioStreamIndex", value: "\(audio.index)"))
            if isAudioCopyCompatible(audio) {
                query.append(URLQueryItem(name: "AudioCodec", value: "copy"))
                audioMethodSummary = "Copy Source Audio (\((audio.codec ?? "AAC").uppercased()))"
            } else {
                query.append(URLQueryItem(name: "AudioCodec", value: "aac"))
                let channels = max(audio.channels ?? 2, 2)
                let fallbackBitrate = min(channels * 192_000, 640_000)
                let targetBitrate = (audio.bitRate ?? 0) > 0 ? min(audio.bitRate!, 640_000) : fallbackBitrate
                query.append(URLQueryItem(name: "AudioBitRate", value: "\(targetBitrate)"))
                if let sampleRate = audio.sampleRate, sampleRate > 0 {
                    query.append(URLQueryItem(name: "AudioSampleRate", value: "\(sampleRate)"))
                }
                query.append(URLQueryItem(name: "MaxAudioChannels", value: "\(channels)"))
                audioMethodSummary = "AAC \(targetBitrate / 1000) kbps (\(channels)ch)"
            }
        } else {
            query.append(URLQueryItem(name: "AudioCodec", value: "aac"))
            audioMethodSummary = "Default Audio"
        }

        // Subtitle track & mode
        var subtitleDownloadURL: URL? = nil
        let effectiveSubMode: JellyfinSubtitleMode = subtitleStream == nil ? .none : subtitleMode
        if let sub = subtitleStream {
            switch effectiveSubMode {
            case .none:
                break
            case .sidecar:
                subtitleDownloadURL = URL(
                    string: "\(session.serverUrl)/Videos/\(item.id)/\(source.id)/Subtitles/\(sub.index)/0/Stream.vtt?api_key=\(session.accessToken)"
                )
            case .embed:
                query.append(URLQueryItem(name: "SubtitleStreamIndex", value: "\(sub.index)"))
                query.append(URLQueryItem(name: "SubtitleMethod", value: "Embed"))
            case .burnIn:
                query.append(URLQueryItem(name: "SubtitleStreamIndex", value: "\(sub.index)"))
                query.append(URLQueryItem(name: "SubtitleMethod", value: "Encode"))
            }
        }

        components.queryItems = query
        guard let finalURL = components.url else { return nil }

        let resText: String
        if let w = video?.width, let h = video?.height {
            resText = "\(w)×\(h) (Source)"
        } else {
            resText = "Source Res"
        }
        let targetSummary = "H.264 · \(resText) · \(audioMethodSummary)"

        return JellyfinTranscodePlan(
            videoStreamURL: finalURL,
            subtitleDownloadURL: subtitleDownloadURL,
            playSessionId: playSessionId,
            targetSummary: targetSummary,
            audioMethodSummary: audioMethodSummary,
            subtitleMode: effectiveSubMode
        )
    }

    // MARK: - Live Streaming (Direct Play / HLS)

    public static func buildStreamingURL(
        item: JellyfinItem,
        source: JellyfinMediaSource?,
        session: JellyfinSession,
        audioStream: JellyfinMediaStream?,
        subtitleStream: JellyfinMediaStream?,
        quality: JellyfinStreamingQuality
    ) -> URL? {
        let container = (source?.container ?? "").lowercased()
        let isNativeContainer = (container == "mp4" || container == "mov" || container == "m4v")

        if quality == .directPlay, isNativeContainer, let source {
            var components = URLComponents(string: "\(session.serverUrl)/Videos/\(item.id)/stream.\(container)")
            components?.queryItems = [
                URLQueryItem(name: "Static", value: "true"),
                URLQueryItem(name: "MediaSourceId", value: source.id),
                URLQueryItem(name: "api_key", value: session.accessToken)
            ]
            return components?.url
        }

        let playSessionId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        guard var components = URLComponents(string: "\(session.serverUrl)/Videos/\(item.id)/master.m3u8") else {
            return nil
        }

        let videoCodec = (quality == .transcodeH264AAC) ? "h264" : "h264,hevc"
        let audioCodec = (quality == .transcodeH264AAC) ? "aac" : "aac,ac3,eac3"

        var query: [URLQueryItem] = [
            URLQueryItem(name: "Static", value: "false"),
            URLQueryItem(name: "DeviceId", value: session.deviceId),
            URLQueryItem(name: "PlaySessionId", value: playSessionId),
            URLQueryItem(name: "api_key", value: session.accessToken),
            URLQueryItem(name: "VideoCodec", value: videoCodec),
            URLQueryItem(name: "AudioCodec", value: audioCodec),
            URLQueryItem(name: "SegmentContainer", value: "ts"),
            URLQueryItem(name: "TranscodingContainer", value: "ts"),
            URLQueryItem(name: "BreakOnNonKeyFrames", value: "true")
        ]
        if quality == .transcodeH264AAC {
            query.append(URLQueryItem(name: "AllowVideoStreamCopy", value: "false"))
            query.append(URLQueryItem(name: "AllowAudioStreamCopy", value: "false"))
            query.append(URLQueryItem(name: "RequireAvc", value: "true"))
            query.append(URLQueryItem(name: "Profile", value: "high"))
            query.append(URLQueryItem(name: "MaxVideoBitDepth", value: "8"))
            query.append(URLQueryItem(name: "VideoBitRate", value: "8000000"))
            query.append(URLQueryItem(name: "MaxStreamingBitrate", value: "8000000"))
            query.append(URLQueryItem(name: "AudioBitRate", value: "192000"))
            query.append(URLQueryItem(name: "TranscodingMaxAudioChannels", value: "2"))
        }
        if let sourceId = source?.id {
            query.append(URLQueryItem(name: "MediaSourceId", value: sourceId))
        }
        if let audio = audioStream {
            query.append(URLQueryItem(name: "AudioStreamIndex", value: "\(audio.index)"))
        }
        if let sub = subtitleStream {
            query.append(URLQueryItem(name: "SubtitleStreamIndex", value: "\(sub.index)"))
            let method = isBitmapSubtitle(sub) ? "Encode" : "Hls"
            query.append(URLQueryItem(name: "SubtitleMethod", value: method))
        }
        if let maxBitrate = quality.maxBitrate {
            query.append(URLQueryItem(name: "VideoBitRate", value: "\(maxBitrate)"))
            query.append(URLQueryItem(name: "MaxStreamingBitrate", value: "\(maxBitrate)"))
        }
        components.queryItems = query
        return components.url
    }
}
