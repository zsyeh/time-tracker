import Foundation

public enum APIError: LocalizedError {
    case invalidURL
    case unauthorized(String)
    case accountChanged
    case conflict(statusCode: Int, data: Data, detail: String)
    case httpError(statusCode: Int, detail: String)
    case offline
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的服务器地址"
        case .unauthorized(let msg): return msg.isEmpty ? "登录已过期，请重新登录" : msg
        case .accountChanged: return "账号上下文发生变化，请刷新后重试"
        case .conflict(_, _, let detail): return detail.isEmpty ? "存在版本冲突，请选择保留本地或服务端版本" : detail
        case .httpError(let code, let detail): return detail.isEmpty ? "服务器请求失败 (\(code))" : detail
        case .offline: return "当前处于离线状态"
        case .decodingError(let msg): return "数据解析失败：\(msg)"
        }
    }
}

public struct ServerConfig {
    /// Primary HTTPS-IP host for data/API operations.
    public static let defaultBaseURL = "https://47.95.10.128"
    /// Canonical domains strictly used for public sharing links.
    public static let defaultShareOrigins = ShareOrigins.default
}

public final class APIClient {
    public static let shared = APIClient()

    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public var baseURLString: String {
        didSet {
            let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if trimmed != baseURLString {
                baseURLString = trimmed
                return
            }
            KeychainStore.shared.set(trimmed, forKey: "server_base_url")
        }
    }

    public var authToken: String? {
        didSet {
            if let token = authToken, !token.isEmpty {
                KeychainStore.shared.set(token, forKey: "mobile_auth_token")
            } else {
                KeychainStore.shared.delete("mobile_auth_token")
            }
        }
    }

    public var currentUserId: Int? {
        didSet {
            if let id = currentUserId {
                KeychainStore.shared.set(String(id), forKey: "current_user_id")
            } else {
                KeychainStore.shared.delete("current_user_id")
            }
        }
    }

    public var shareOrigins: ShareOrigins = ServerConfig.defaultShareOrigins
    public var onUnauthorized: (() -> Void)?

    public init(session: URLSession? = nil) {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpMaximumConnectionsPerHost = 8
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.waitsForConnectivity = false
        config.httpCookieAcceptPolicy = .never
        self.session = session ?? URLSession(configuration: config)

        let dec = JSONDecoder()
        self.decoder = dec
        let enc = JSONEncoder()
        self.encoder = enc

        self.baseURLString = KeychainStore.shared.get("server_base_url") ?? ServerConfig.defaultBaseURL
        self.authToken = KeychainStore.shared.get("mobile_auth_token")
        if let idStr = KeychainStore.shared.get("current_user_id"), let id = Int(idStr) {
            self.currentUserId = id
        }
    }

    public var cacheScopePrefix: String {
        "\(baseURLString)|u\(currentUserId ?? 0)"
    }

    public func canonicalShareURL(rawURL: String, workspace: LearningWorkspace) -> String {
        guard let url = URL(string: rawURL), let host = url.host?.lowercased() else { return rawURL }
        if host == "47.95.10.128" || host.hasSuffix(".47-95-10-128.sslip.io") {
            let origin: String
            switch workspace {
            case .timer: origin = shareOrigins.timer
            case .drill: origin = shareOrigins.drill
            case .ei: origin = shareOrigins.ei
            }
            let cleanOrigin = origin.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let path = url.path.hasPrefix("/drill/") ? String(url.path.dropFirst(6))
                : (url.path.hasPrefix("/ei/") ? String(url.path.dropFirst(3)) : url.path)
            let query = url.query.map { "?\($0)" } ?? ""
            return "\(cleanOrigin)\(path)\(query)"
        }
        return rawURL
    }

    public func buildURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard var components = URLComponents(string: baseURLString + normalizedPath) else {
            throw APIError.invalidURL
        }
        if !queryItems.isEmpty {
            let existing = components.queryItems ?? []
            components.queryItems = existing + queryItems
        }
        guard let url = components.url else { throw APIError.invalidURL }
        return url
    }

    public func makeRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        workspace: LearningWorkspace? = nil,
        body: Data? = nil,
        idempotencyKey: String? = nil,
        ifNoneMatch: String? = nil,
        includeAuth: Bool = true
    ) throws -> URLRequest {
        let url = try buildURL(path: path, queryItems: queryItems)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if includeAuth, let token = authToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if includeAuth, let uid = currentUserId, !path.hasPrefix("/api/mobile/auth/") {
            req.setValue(String(uid), forHTTPHeaderField: "X-Learning-User-ID")
        }
        if let ws = workspace?.practiceHeaderValue {
            req.setValue(ws, forHTTPHeaderField: "X-Learning-Workspace")
        }
        if let idem = idempotencyKey, !idem.isEmpty {
            req.setValue(idem, forHTTPHeaderField: "Idempotency-Key")
        }
        if let etag = ifNoneMatch, !etag.isEmpty {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        return req
    }

    public func requestRaw(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        workspace: LearningWorkspace? = nil,
        body: Data? = nil,
        idempotencyKey: String? = nil,
        ifNoneMatch: String? = nil,
        includeAuth: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        let req = try makeRequest(
            method: method,
            path: path,
            queryItems: queryItems,
            workspace: workspace,
            body: body,
            idempotencyKey: idempotencyKey,
            ifNoneMatch: ifNoneMatch,
            includeAuth: includeAuth
        )
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let urlErr as URLError where
            urlErr.code == .notConnectedToInternet ||
            urlErr.code == .networkConnectionLost ||
            urlErr.code == .timedOut ||
            urlErr.code == .cannotConnectToHost ||
            urlErr.code == .cannotFindHost {
            throw APIError.offline
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.httpError(statusCode: 0, detail: "无效的 HTTP 响应")
        }

        if http.statusCode == 304 {
            return (data, http)
        }

        let detail = Self.extractDetail(from: data)
        if http.statusCode == 401 || (http.statusCode == 403 && detail.localizedCaseInsensitiveContains("mobile token")) {
            if includeAuth {
                DispatchQueue.main.async { [weak self] in self?.onUnauthorized?() }
            }
            throw APIError.unauthorized(detail)
        }
        if http.statusCode == 409 {
            if detail.localizedCaseInsensitiveContains("Account changed") {
                throw APIError.accountChanged
            }
            throw APIError.conflict(statusCode: 409, data: data, detail: detail)
        }
        guard (200...299).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: http.statusCode, detail: detail)
        }
        return (data, http)
    }

    public func request<T: Decodable>(
        _ type: T.Type,
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        workspace: LearningWorkspace? = nil,
        jsonBody: [String: Any]? = nil,
        idempotencyKey: String? = nil,
        includeAuth: Bool = true
    ) async throws -> T {
        let bodyData = try jsonBody.map { try JSONSerialization.data(withJSONObject: $0) }
        let (data, _) = try await requestRaw(
            method: method,
            path: path,
            queryItems: queryItems,
            workspace: workspace,
            body: bodyData,
            idempotencyKey: idempotencyKey,
            includeAuth: includeAuth
        )
        do {
            return try decoder.decode(T.self, from: data)
        } catch let decodingErr as DecodingError {
            throw APIError.decodingError(Self.describeDecodingError(decodingErr))
        } catch {
            throw APIError.decodingError(error.localizedDescription)
        }
    }

    public func requestJSON(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        workspace: LearningWorkspace? = nil,
        jsonBody: [String: Any]? = nil,
        idempotencyKey: String? = nil
    ) async throws -> JSONValue {
        try await request(
            JSONValue.self,
            method: method,
            path: path,
            queryItems: queryItems,
            workspace: workspace,
            jsonBody: jsonBody,
            idempotencyKey: idempotencyKey
        )
    }

    public struct MultipartFilePart {
        public let fieldName: String
        public let filename: String
        public let mimeType: String
        public let data: Data

        public init(fieldName: String, filename: String, mimeType: String, data: Data) {
            self.fieldName = fieldName
            self.filename = filename
            self.mimeType = mimeType
            self.data = data
        }
    }

    public func requestMultipart(
        method: String = "PUT",
        path: String,
        workspace: LearningWorkspace? = nil,
        fields: [String: String] = [:],
        files: [MultipartFilePart] = [],
        includeAuth: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        for (key, value) in fields.sorted(by: { $0.key < $1.key }) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        for file in files {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(file.fieldName)\"; filename=\"\(file.filename)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: \(file.mimeType)\r\n\r\n".data(using: .utf8)!)
            body.append(file.data)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        var req = try makeRequest(
            method: method,
            path: path,
            workspace: workspace,
            body: nil,
            includeAuth: includeAuth
        )
        req.httpBody = body
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let urlErr as URLError where
            urlErr.code == .notConnectedToInternet ||
            urlErr.code == .networkConnectionLost ||
            urlErr.code == .timedOut ||
            urlErr.code == .cannotConnectToHost ||
            urlErr.code == .cannotFindHost {
            throw APIError.offline
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.httpError(statusCode: 0, detail: "无效的 HTTP 响应")
        }
        let detail = Self.extractDetail(from: data)
        if http.statusCode == 401 || (http.statusCode == 403 && detail.localizedCaseInsensitiveContains("mobile token")) {
            if includeAuth {
                DispatchQueue.main.async { [weak self] in self?.onUnauthorized?() }
            }
            throw APIError.unauthorized(detail)
        }
        guard (200...299).contains(http.statusCode) else {
            throw APIError.httpError(statusCode: http.statusCode, detail: detail)
        }
        return (data, http)
    }

    public func requestEmpty(
        method: String,
        path: String,
        workspace: LearningWorkspace? = nil,
        jsonBody: [String: Any]? = nil,
        idempotencyKey: String? = nil
    ) async throws {
        let bodyData = try jsonBody.map { try JSONSerialization.data(withJSONObject: $0) }
        _ = try await requestRaw(
            method: method,
            path: path,
            workspace: workspace,
            body: bodyData,
            idempotencyKey: idempotencyKey
        )
    }

    private static func extractDetail(from data: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let d = obj["detail"] as? String { return d }
            if let first = obj.values.first as? [String], let msg = first.first { return msg }
            if let msg = obj["error"] as? String { return msg }
        }
        return String(data: data, encoding: .utf8)?.prefix(200).description ?? ""
    }

    private static func describeDecodingError(_ error: DecodingError) -> String {
        func formatPath(_ path: [CodingKey]) -> String {
            let joined = path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return joined.isEmpty ? "root" : joined
        }
        switch error {
        case .keyNotFound(let key, let ctx):
            let path = formatPath(ctx.codingPath + [key])
            return "缺少字段 \(path)"
        case .typeMismatch(let type, let ctx):
            return "字段类型不匹配 \(formatPath(ctx.codingPath))（期望 \(type)）"
        case .valueNotFound(let type, let ctx):
            return "字段为空 \(formatPath(ctx.codingPath))（期望 \(type)）"
        case .dataCorrupted(let ctx):
            return "数据格式损坏 \(formatPath(ctx.codingPath)): \(ctx.debugDescription)"
        @unknown default:
            return error.localizedDescription
        }
    }
}
