import Foundation

@MainActor
public final class JellyfinAPI {
    public static let shared = JellyfinAPI()

    private let urlSession: URLSession
    private let sessionStore = JellyfinSessionStore.shared
    private let deviceIdKey = "jellyfin_device_id"

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        self.urlSession = URLSession(configuration: config)
    }

    public var deviceId: String {
        if let existing = UserDefaults.standard.string(forKey: deviceIdKey), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: deviceIdKey)
        return created
    }

    public func normalizeServerUrl(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if !trimmed.isEmpty && !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "http://\(trimmed)"
        }
        return trimmed
    }

    private func authorizationHeader(token: String? = nil) -> String {
        var header = "MediaBrowser Client=\"Downtify\", Device=\"iPhone\", DeviceId=\"\(deviceId)\", Version=\"1.0\""
        if let token, !token.isEmpty {
            header += ", Token=\"\(token)\""
        }
        return header
    }

    // MARK: - Server Info & Auth

    public func fetchPublicServerInfo(serverUrl rawUrl: String) async throws -> JellyfinServerInfo {
        let baseUrl = normalizeServerUrl(rawUrl)
        guard let url = URL(string: "\(baseUrl)/System/Info/Public") else {
            throw JellyfinAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw JellyfinAPIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8)
            throw JellyfinAPIError.httpError(http.statusCode, msg)
        }
        return try JSONDecoder().decode(JellyfinServerInfo.self, from: data)
    }

    public func authenticateByName(serverUrl rawUrl: String, username: String, password: String) async throws -> JellyfinSession {
        let baseUrl = normalizeServerUrl(rawUrl)
        guard let url = URL(string: "\(baseUrl)/Users/AuthenticateByName") else {
            throw JellyfinAPIError.invalidURL
        }

        let serverInfo = try? await fetchPublicServerInfo(serverUrl: baseUrl)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")

        let payload: [String: String] = [
            "Username": username.trimmingCharacters(in: .whitespacesAndNewlines),
            "Pw": password
        ]
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw JellyfinAPIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8)
            throw JellyfinAPIError.httpError(http.statusCode, msg)
        }

        let auth = try JSONDecoder().decode(JellyfinAuthResponse.self, from: data)
        let session = JellyfinSession(
            serverUrl: baseUrl,
            serverId: auth.serverId ?? serverInfo?.id ?? "",
            serverName: serverInfo?.serverName ?? "Jellyfin",
            userId: auth.user.id,
            username: auth.user.name,
            accessToken: auth.accessToken,
            deviceId: deviceId
        )
        sessionStore.save(session: session)
        return session
    }

    // MARK: - Quick Connect

    public func isQuickConnectEnabled(serverUrl rawUrl: String) async -> Bool {
        let baseUrl = normalizeServerUrl(rawUrl)
        guard let url = URL(string: "\(baseUrl)/QuickConnect/Enabled") else { return false }
        var req = URLRequest(url: url)
        req.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await urlSession.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let enabled = try? JSONDecoder().decode(Bool.self, from: data) else {
            return false
        }
        return enabled
    }

    public func initiateQuickConnect(serverUrl rawUrl: String) async throws -> JellyfinQuickConnectResult {
        let baseUrl = normalizeServerUrl(rawUrl)
        guard let url = URL(string: "\(baseUrl)/QuickConnect/Initiate") else {
            throw JellyfinAPIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")
        return try await perform(req)
    }

    public func checkQuickConnect(serverUrl rawUrl: String, secret: String) async throws -> JellyfinQuickConnectResult {
        let baseUrl = normalizeServerUrl(rawUrl)
        guard var components = URLComponents(string: "\(baseUrl)/QuickConnect/Connect") else {
            throw JellyfinAPIError.invalidURL
        }
        components.queryItems = [URLQueryItem(name: "secret", value: secret)]
        guard let url = components.url else { throw JellyfinAPIError.invalidURL }
        var req = URLRequest(url: url)
        req.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")
        return try await perform(req)
    }

    public func authenticateWithQuickConnect(serverUrl rawUrl: String, secret: String) async throws -> JellyfinSession {
        let baseUrl = normalizeServerUrl(rawUrl)
        guard let url = URL(string: "\(baseUrl)/Users/AuthenticateWithQuickConnect") else {
            throw JellyfinAPIError.invalidURL
        }
        let serverInfo = try? await fetchPublicServerInfo(serverUrl: baseUrl)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(authorizationHeader(), forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(["Secret": secret])

        let auth: JellyfinAuthResponse = try await perform(req)
        let session = JellyfinSession(
            serverUrl: baseUrl,
            serverId: auth.serverId ?? serverInfo?.id ?? "",
            serverName: serverInfo?.serverName ?? "Jellyfin",
            userId: auth.user.id,
            username: auth.user.name,
            accessToken: auth.accessToken,
            deviceId: deviceId
        )
        sessionStore.save(session: session)
        return session
    }

    // MARK: - Authenticated Requests

    private func makeAuthenticatedRequest(endpoint: String, method: String = "GET", queryItems: [URLQueryItem] = []) throws -> URLRequest {
        guard let session = sessionStore.session else {
            throw JellyfinAPIError.notAuthenticated
        }
        guard var components = URLComponents(string: "\(session.serverUrl)/\(endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")))") else {
            throw JellyfinAPIError.invalidURL
        }
        if !queryItems.isEmpty {
            components.queryItems = (components.queryItems ?? []) + queryItems
        }
        guard let url = components.url else {
            throw JellyfinAPIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(authorizationHeader(token: session.accessToken), forHTTPHeaderField: "Authorization")
        return request
    }

    private func perform<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw JellyfinAPIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8)
            throw JellyfinAPIError.httpError(http.statusCode, msg)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Library & Metadata

    public func fetchViews() async throws -> [JellyfinLibraryFolder] {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let req = try makeAuthenticatedRequest(endpoint: "Users/\(session.userId)/Views")
        let response: JellyfinItemsResponse<JellyfinLibraryFolder> = try await perform(req)
        return response.items
    }

    public func fetchItems(
        parentId: String? = nil,
        searchTerm: String? = nil,
        includeItemTypes: String = "Movie,Series",
        genres: String? = nil,
        limit: Int = 60
    ) async throws -> [JellyfinItem] {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        var query: [URLQueryItem] = [
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "IncludeItemTypes", value: includeItemTypes),
            URLQueryItem(name: "Fields", value: "MediaSources,MediaStreams,Overview,PrimaryImageAspectRatio,Genres,People,CommunityRating,CriticRating,OfficialRating,BackdropImageTags"),
            URLQueryItem(name: "SortBy", value: "SortName"),
            URLQueryItem(name: "SortOrder", value: "Ascending"),
            URLQueryItem(name: "Limit", value: "\(limit)")
        ]
        if let parentId, !parentId.isEmpty {
            query.append(URLQueryItem(name: "ParentId", value: parentId))
        }
        if let genres, !genres.isEmpty {
            query.append(URLQueryItem(name: "Genres", value: genres))
        }
        if let searchTerm, !searchTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            query.append(URLQueryItem(name: "SearchTerm", value: searchTerm.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        let req = try makeAuthenticatedRequest(endpoint: "Users/\(session.userId)/Items", queryItems: query)
        let response: JellyfinItemsResponse<JellyfinItem> = try await perform(req)
        return response.items
    }

    public func fetchSeasons(seriesId: String) async throws -> [JellyfinItem] {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let query = [
            URLQueryItem(name: "UserId", value: session.userId),
            URLQueryItem(name: "Fields", value: "PrimaryImageAspectRatio")
        ]
        let req = try makeAuthenticatedRequest(endpoint: "Shows/\(seriesId)/Seasons", queryItems: query)
        let response: JellyfinItemsResponse<JellyfinItem> = try await perform(req)
        return response.items
    }

    public func fetchEpisodes(seriesId: String, seasonId: String) async throws -> [JellyfinItem] {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let query = [
            URLQueryItem(name: "UserId", value: session.userId),
            URLQueryItem(name: "SeasonId", value: seasonId),
            URLQueryItem(name: "Fields", value: "MediaSources,MediaStreams,Overview")
        ]
        let req = try makeAuthenticatedRequest(endpoint: "Shows/\(seriesId)/Episodes", queryItems: query)
        let response: JellyfinItemsResponse<JellyfinItem> = try await perform(req)
        return response.items
    }

    public func fetchPlaybackInfo(itemId: String) async throws -> [JellyfinMediaSource] {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let query = [URLQueryItem(name: "UserId", value: session.userId)]
        let req = try makeAuthenticatedRequest(endpoint: "Items/\(itemId)/PlaybackInfo", method: "POST", queryItems: query)
        let response: JellyfinPlaybackInfoResponse = try await perform(req)
        return response.mediaSources ?? []
    }

    public func fetchResumeItems(limit: Int = 20) async throws -> [JellyfinItem] {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let query = [
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "Fields", value: "MediaSources,MediaStreams,Overview,PrimaryImageAspectRatio"),
            URLQueryItem(name: "MediaTypes", value: "Video"),
            URLQueryItem(name: "Limit", value: "\(limit)")
        ]
        let req = try makeAuthenticatedRequest(endpoint: "Users/\(session.userId)/Items/Resume", queryItems: query)
        let response: JellyfinItemsResponse<JellyfinItem> = try await perform(req)
        return response.items
    }

    public func fetchNextUp(limit: Int = 20) async throws -> [JellyfinItem] {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let query = [
            URLQueryItem(name: "UserId", value: session.userId),
            URLQueryItem(name: "Fields", value: "MediaSources,MediaStreams,Overview,PrimaryImageAspectRatio"),
            URLQueryItem(name: "Limit", value: "\(limit)")
        ]
        let req = try makeAuthenticatedRequest(endpoint: "Shows/NextUp", queryItems: query)
        let response: JellyfinItemsResponse<JellyfinItem> = try await perform(req)
        return response.items
    }

    public func fetchLatestMedia(limit: Int = 20) async throws -> [JellyfinItem] {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let query = [
            URLQueryItem(name: "Fields", value: "MediaSources,MediaStreams,Overview,PrimaryImageAspectRatio"),
            URLQueryItem(name: "IncludeItemTypes", value: "Movie,Series"),
            URLQueryItem(name: "Limit", value: "\(limit)")
        ]
        let req = try makeAuthenticatedRequest(endpoint: "Users/\(session.userId)/Items/Latest", queryItems: query)
        return try await perform(req)
    }

    public func imageUrl(itemId: String, tag: String? = nil, maxWidth: Int = 400) -> URL? {
        guard let session = sessionStore.session else { return nil }
        var urlString = "\(session.serverUrl)/Items/\(itemId)/Images/Primary?maxWidth=\(maxWidth)&quality=90"
        if let tag, !tag.isEmpty {
            urlString += "&tag=\(tag)"
        }
        return URL(string: urlString)
    }

    public func imageRequest(for url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        if let token = sessionStore.session?.accessToken {
            req.setValue(authorizationHeader(token: token), forHTTPHeaderField: "Authorization")
        }
        return req
    }

    public func backdropUrl(itemId: String, maxWidth: Int = 1000) -> URL? {
        guard let session = sessionStore.session else { return nil }
        return URL(string: "\(session.serverUrl)/Items/\(itemId)/Images/Backdrop?maxWidth=\(maxWidth)&quality=85")
    }

    public func fetchSimilarItems(itemId: String, limit: Int = 12) async throws -> [JellyfinItem] {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let query = [
            URLQueryItem(name: "UserId", value: session.userId),
            URLQueryItem(name: "Fields", value: "PrimaryImageAspectRatio"),
            URLQueryItem(name: "Limit", value: "\(limit)")
        ]
        let req = try makeAuthenticatedRequest(endpoint: "Items/\(itemId)/Similar", queryItems: query)
        let response: JellyfinItemsResponse<JellyfinItem> = try await perform(req)
        return response.items
    }

    public func fetchMediaSegments(itemId: String) async -> [JellyfinMediaSegment] {
        guard let req = try? makeAuthenticatedRequest(endpoint: "MediaSegments/\(itemId)") else { return [] }
        let response: JellyfinItemsResponse<JellyfinMediaSegment>? = try? await perform(req)
        return response?.items ?? []
    }

    // MARK: - User Data & Playback Reporting

    public func setPlayed(itemId: String, played: Bool) async throws {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let req = try makeAuthenticatedRequest(
            endpoint: "Users/\(session.userId)/PlayedItems/\(itemId)",
            method: played ? "POST" : "DELETE"
        )
        _ = try await urlSession.data(for: req)
    }

    public func setFavorite(itemId: String, favorite: Bool) async throws {
        guard let session = sessionStore.session else { throw JellyfinAPIError.notAuthenticated }
        let req = try makeAuthenticatedRequest(
            endpoint: "Users/\(session.userId)/FavoriteItems/\(itemId)",
            method: favorite ? "POST" : "DELETE"
        )
        _ = try await urlSession.data(for: req)
    }

    public func reportPlaybackStart(itemId: String, mediaSourceId: String?, playSessionId: String?, positionTicks: Int64) async {
        await sendPlaybackReport(
            endpoint: "Sessions/Playing",
            itemId: itemId,
            mediaSourceId: mediaSourceId,
            playSessionId: playSessionId,
            positionTicks: positionTicks,
            isPaused: false
        )
    }

    public func reportPlaybackProgress(itemId: String, mediaSourceId: String?, playSessionId: String?, positionTicks: Int64, isPaused: Bool) async {
        await sendPlaybackReport(
            endpoint: "Sessions/Playing/Progress",
            itemId: itemId,
            mediaSourceId: mediaSourceId,
            playSessionId: playSessionId,
            positionTicks: positionTicks,
            isPaused: isPaused
        )
    }

    public func reportPlaybackStopped(itemId: String, mediaSourceId: String?, playSessionId: String?, positionTicks: Int64) async {
        await sendPlaybackReport(
            endpoint: "Sessions/Playing/Stopped",
            itemId: itemId,
            mediaSourceId: mediaSourceId,
            playSessionId: playSessionId,
            positionTicks: positionTicks,
            isPaused: false
        )
    }

    private func sendPlaybackReport(
        endpoint: String,
        itemId: String,
        mediaSourceId: String?,
        playSessionId: String?,
        positionTicks: Int64,
        isPaused: Bool
    ) async {
        guard var req = try? makeAuthenticatedRequest(endpoint: endpoint, method: "POST") else { return }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "ItemId": itemId,
            "PositionTicks": positionTicks,
            "IsPaused": isPaused
        ]
        if let mediaSourceId { body["MediaSourceId"] = mediaSourceId }
        if let playSessionId { body["PlaySessionId"] = playSessionId }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        _ = try? await urlSession.data(for: req)
    }
}
