import Foundation

public struct JellyfinSession: Codable, Equatable, Hashable, Sendable {
    public let serverUrl: String
    public let serverId: String
    public let serverName: String
    public let userId: String
    public let username: String
    public let accessToken: String
    public let deviceId: String

    public init(
        serverUrl: String,
        serverId: String,
        serverName: String,
        userId: String,
        username: String,
        accessToken: String,
        deviceId: String
    ) {
        self.serverUrl = serverUrl
        self.serverId = serverId
        self.serverName = serverName
        self.userId = userId
        self.username = username
        self.accessToken = accessToken
        self.deviceId = deviceId
    }
}

public struct JellyfinServerInfo: Codable, Equatable, Sendable {
    public let id: String?
    public let serverName: String?
    public let version: String?
    public let productName: String?
    public let localAddress: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case serverName = "ServerName"
        case version = "Version"
        case productName = "ProductName"
        case localAddress = "LocalAddress"
    }
}

public struct JellyfinUser: Codable, Equatable, Sendable {
    public let id: String
    public let name: String

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
    }
}

public struct JellyfinAuthResponse: Codable, Equatable, Sendable {
    public let user: JellyfinUser
    public let accessToken: String
    public let serverId: String?

    enum CodingKeys: String, CodingKey {
        case user = "User"
        case accessToken = "AccessToken"
        case serverId = "ServerId"
    }
}

public enum JellyfinAPIError: LocalizedError, Sendable {
    case invalidURL
    case invalidResponse
    case httpError(Int, String?)
    case notAuthenticated

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid Jellyfin server URL."
        case .invalidResponse:
            return "Invalid response from Jellyfin server."
        case .httpError(let code, let message):
            if let message, !message.isEmpty {
                return "Server error (\(code)): \(message)"
            }
            return "Server returned HTTP \(code)."
        case .notAuthenticated:
            return "Not signed in to Jellyfin."
        }
    }
}

// MARK: - Library & Media Models

public struct JellyfinItemsResponse<T: Decodable & Sendable>: Decodable, Sendable {
    public let items: [T]
    public let totalRecordCount: Int?

    enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
    }
}

public struct JellyfinLibraryFolder: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let collectionType: String?
    public let imageTags: [String: String]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case collectionType = "CollectionType"
        case imageTags = "ImageTags"
    }
}

public struct JellyfinMediaStream: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let index: Int
    public let type: String?
    public let codec: String?
    public let profile: String?
    public let language: String?
    public let displayTitle: String?
    public let title: String?
    public let width: Int?
    public let height: Int?
    public let bitRate: Int?
    public let averageFrameRate: Double?
    public let channels: Int?
    public let channelLayout: String?
    public let sampleRate: Int?
    public let isDefault: Bool?
    public let isForced: Bool?
    public let isExternal: Bool?
    public let isTextSubtitleStream: Bool?
    public let supportsExternalStream: Bool?

    public var id: Int { index }

    public var localizedLanguageName: String {
        guard let language, !language.isEmpty else { return "Unknown" }
        return Locale.current.localizedString(forLanguageCode: language) ?? language.uppercased()
    }

    enum CodingKeys: String, CodingKey {
        case index = "Index"
        case type = "Type"
        case codec = "Codec"
        case profile = "Profile"
        case language = "Language"
        case displayTitle = "DisplayTitle"
        case title = "Title"
        case width = "Width"
        case height = "Height"
        case bitRate = "BitRate"
        case averageFrameRate = "AverageFrameRate"
        case channels = "Channels"
        case channelLayout = "ChannelLayout"
        case sampleRate = "SampleRate"
        case isDefault = "IsDefault"
        case isForced = "IsForced"
        case isExternal = "IsExternal"
        case isTextSubtitleStream = "IsTextSubtitleStream"
        case supportsExternalStream = "SupportsExternalStream"
    }
}

public struct JellyfinMediaSource: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String?
    public let path: String?
    public let container: String?
    public let size: Int64?
    public let bitrate: Int?
    public let mediaStreams: [JellyfinMediaStream]?

    public var videoStreams: [JellyfinMediaStream] {
        (mediaStreams ?? []).filter { $0.type == "Video" }
    }

    public var audioStreams: [JellyfinMediaStream] {
        (mediaStreams ?? []).filter { $0.type == "Audio" }
    }

    public var subtitleStreams: [JellyfinMediaStream] {
        (mediaStreams ?? []).filter { $0.type == "Subtitle" }
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case path = "Path"
        case container = "Container"
        case size = "Size"
        case bitrate = "Bitrate"
        case mediaStreams = "MediaStreams"
    }
}

public struct JellyfinPerson: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let role: String?
    public let type: String?
    public let primaryImageTag: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case role = "Role"
        case type = "Type"
        case primaryImageTag = "PrimaryImageTag"
    }
}

public struct JellyfinUserData: Codable, Equatable, Hashable, Sendable {
    public let playbackPositionTicks: Int64?
    public let played: Bool?
    public let isFavorite: Bool?
    public let playedPercentage: Double?

    public var resumeSeconds: Double {
        guard let ticks = playbackPositionTicks, ticks > 0 else { return 0 }
        return Double(ticks) / 10_000_000.0
    }

    enum CodingKeys: String, CodingKey {
        case playbackPositionTicks = "PlaybackPositionTicks"
        case played = "Played"
        case isFavorite = "IsFavorite"
        case playedPercentage = "PlayedPercentage"
    }
}

public struct JellyfinItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let type: String
    public let seriesName: String?
    public let seriesId: String?
    public let seasonName: String?
    public let seasonId: String?
    public let indexNumber: Int?
    public let parentIndexNumber: Int?
    public let productionYear: Int?
    public let overview: String?
    public let runTimeTicks: Int64?
    public let imageTags: [String: String]?
    public let backdropImageTags: [String]?
    public let mediaSources: [JellyfinMediaSource]?
    public let userData: JellyfinUserData?
    public let communityRating: Double?
    public let criticRating: Int?
    public let officialRating: String?
    public let genres: [String]?
    public let people: [JellyfinPerson]?

    public var durationSeconds: Double {
        guard let ticks = runTimeTicks, ticks > 0 else { return 0 }
        return Double(ticks) / 10_000_000.0
    }

    public var primaryImageTag: String? {
        imageTags?["Primary"]
    }

    public var progressFraction: Double {
        if let pct = userData?.playedPercentage, pct > 0 {
            return min(max(pct / 100.0, 0), 1)
        }
        let pos = userData?.resumeSeconds ?? 0
        let dur = durationSeconds
        guard dur > 0, pos > 0 else { return 0 }
        return min(max(pos / dur, 0), 1)
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case type = "Type"
        case seriesName = "SeriesName"
        case seriesId = "SeriesId"
        case seasonName = "SeasonName"
        case seasonId = "SeasonId"
        case indexNumber = "IndexNumber"
        case parentIndexNumber = "ParentIndexNumber"
        case productionYear = "ProductionYear"
        case overview = "Overview"
        case runTimeTicks = "RunTimeTicks"
        case imageTags = "ImageTags"
        case backdropImageTags = "BackdropImageTags"
        case mediaSources = "MediaSources"
        case userData = "UserData"
        case communityRating = "CommunityRating"
        case criticRating = "CriticRating"
        case officialRating = "OfficialRating"
        case genres = "Genres"
        case people = "People"
    }
}

public struct JellyfinPlaybackInfoResponse: Decodable, Sendable {
    public let mediaSources: [JellyfinMediaSource]?

    enum CodingKeys: String, CodingKey {
        case mediaSources = "MediaSources"
    }
}

public struct JellyfinQuickConnectResult: Codable, Equatable, Sendable {
    public let secret: String
    public let code: String
    public let authenticated: Bool?

    enum CodingKeys: String, CodingKey {
        case secret = "Secret"
        case code = "Code"
        case authenticated = "Authenticated"
    }
}

public struct JellyfinMediaSegment: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let itemId: String?
    public let type: String?
    public let startTicks: Int64?
    public let endTicks: Int64?

    public var startSeconds: Double {
        Double(startTicks ?? 0) / 10_000_000.0
    }

    public var endSeconds: Double {
        Double(endTicks ?? 0) / 10_000_000.0
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case itemId = "ItemId"
        case type = "Type"
        case startTicks = "StartTicks"
        case endTicks = "EndTicks"
    }
}
