import Foundation
import Security

enum APIError: LocalizedError {
    case invalidServer
    case notSignedIn
    case notFound
    case conflict
    case rejected(String)
    case server(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .invalidServer: "请输入有效的 HTTPS 服务地址。"
        case .notSignedIn: "请重新登录。"
        case .notFound: "未找到这条记录，它可能已在其他设备删除。"
        case .conflict: "这条记录已在其他设备修改，请选择要保留的版本。"
        case .rejected(let message): message
        case .server(let message): message
        case .invalidResponse: "服务器返回了无法识别的数据。"
        }
    }
}

enum TokenStore {
    private static let service = "com.personal.library.mobile-token"

    static func read() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String?) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service]
        guard let token, let data = token.data(using: .utf8) else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let update: [String: Any] = [kSecValueData as String: data]
        guard SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound else { return }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }
}

struct APIClient {
    var server: String
    var token: String?
    var session: URLSession = .shared
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    func endpointURL(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard let base = URL(string: server), base.scheme == "https", base.host != nil else {
            throw APIError.invalidServer
        }
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidServer
        }
        let segments = base.path.split(separator: "/") + path.split(separator: "/")
        components.path = "/" + segments.joined(separator: "/") + (path.hasSuffix("/") ? "/" : "")
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw APIError.invalidServer }
        return url
    }

    func call<T: Decodable>(_ path: String, method: String = "GET", query: [URLQueryItem] = [],
                            body: Encodable? = nil, authorized: Bool = true,
                            revision: String? = nil) async throws -> T {
        let url = try endpointURL(path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let revision { request.setValue(revision, forHTTPHeaderField: "If-Match") }
        if authorized {
            guard let token else { throw APIError.notSignedIn }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try encoder.encode(AnyEncodable(body))
        }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else {
            let message = (try? decoder.decode(ServerError.self, from: data).error) ?? "请求失败（\(response.statusCode)）。"
            if response.statusCode == 401 && authorized { throw APIError.notSignedIn }
            if response.statusCode == 404 || response.statusCode == 410 { throw APIError.notFound }
            if response.statusCode == 412 { throw APIError.conflict }
            if response.statusCode == 400 || response.statusCode == 409 { throw APIError.rejected(message) }
            throw APIError.server(message)
        }
        do { return try decoder.decode(T.self, from: data) }
        catch { throw APIError.invalidResponse }
    }

    private struct ServerError: Decodable { let error: String }
}

private struct AnyEncodable: Encodable {
    let encodeBlock: (Encoder) throws -> Void
    init(_ value: Encodable) { encodeBlock = value.encode(to:) }
    func encode(to encoder: Encoder) throws { try encodeBlock(encoder) }
}

struct BookChanges: Encodable {
    let isbn: String
    let title: String
    let author: String
    let publisher: String
    let publishedYear: Int?
    let coverUrl: String
    let tags: String
    init(_ draft: BookDraft) {
        isbn = draft.isbn; title = draft.title; author = draft.author
        publisher = draft.publisher; publishedYear = draft.publishedYear
        coverUrl = draft.coverUrl; tags = draft.tags
    }

    private enum CodingKeys: String, CodingKey { case isbn, title, author, publisher, publishedYear, coverUrl, tags }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(isbn, forKey: .isbn)
        try values.encode(title, forKey: .title)
        try values.encode(author, forKey: .author)
        try values.encode(publisher, forKey: .publisher)
        try values.encode(publishedYear, forKey: .publishedYear)
        try values.encode(coverUrl, forKey: .coverUrl)
        try values.encode(tags, forKey: .tags)
    }
}
struct CopyChanges: Encodable {
    let location: String
    let status: String
    let acquiredOn: String?
    let notes: String

    private enum CodingKeys: String, CodingKey { case location, status, acquiredOn, notes }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(location, forKey: .location)
        try values.encode(status, forKey: .status)
        try values.encode(acquiredOn, forKey: .acquiredOn)
        try values.encode(notes, forKey: .notes)
    }
}
