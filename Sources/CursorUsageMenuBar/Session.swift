import Foundation
import SQLite3

struct SessionCredential: Equatable {
    var cookie: String
    var email: String?
}

enum AuthFailure: Error, Equatable {
    case missing
    case expired
    case encrypted
    case keychain
    case unreadable

    var message: String {
        switch self {
        case .missing:
            return "本机 Cursor 未登录。请先打开 Cursor 并完成登录。"
        case .expired:
            return "本机 Cursor 会话已过期。请打开 Cursor 重新登录。"
        case .encrypted:
            return "Cursor 会话已加密，但无法用钥匙串密钥解开。请打开 Cursor 重新登录。"
        case .keychain:
            return "需要钥匙串权限以读取 Cursor Safe Storage。请点击刷新并在系统弹窗中允许。"
        case .unreadable:
            return "无法读取 Cursor 会话数据库。"
        }
    }
}

enum JWTClaims {
    struct Payload {
        var subject: String
        var expiresAt: Date?
        var userId: String?

        var isExpired: Bool {
            guard let expiresAt else { return false }
            return expiresAt.timeIntervalSinceNow < 60
        }
    }

    static func decode(_ jwt: String) -> Payload? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        guard let data = base64URLDecode(String(parts[1])) else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let subject = json["sub"] as? String, !subject.isEmpty else { return nil }
        let expires: Date?
        if let exp = json["exp"] as? TimeInterval {
            expires = Date(timeIntervalSince1970: exp)
        } else if let exp = json["exp"] as? Int {
            expires = Date(timeIntervalSince1970: TimeInterval(exp))
        } else if let exp = json["exp"] as? String, let number = TimeInterval(exp) {
            expires = Date(timeIntervalSince1970: number)
        } else {
            expires = nil
        }
        let tail = subject.split(separator: "|").last.map(String.init) ?? subject
        let userId = tail.contains("user_") ? tail : nil
        return Payload(subject: subject, expiresAt: expiresAt(expires), userId: userId)
    }

    private static func expiresAt(_ date: Date?) -> Date? { date }

    private static func base64URLDecode(_ text: String) -> Data? {
        var encoded = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = encoded.count % 4
        if remainder > 0 {
            encoded.append(String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: encoded)
    }
}

enum SessionCookie {
    static func value(fromJWT jwt: String) -> String? {
        let trimmed = jwt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let claims = JWTClaims.decode(trimmed), let userId = claims.userId, !claims.isExpired else {
            return nil
        }
        return "\(userId)%3A%3A\(trimmed)"
    }
}

enum SessionResolver {
    static func resolve() -> Result<SessionCredential, AuthFailure> {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let db = home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        guard FileManager.default.fileExists(atPath: db.path) else {
            return .failure(.missing)
        }

        switch readAccessToken(at: db) {
        case let .token(jwt):
            guard let cookie = SessionCookie.value(fromJWT: jwt) else { return .failure(.expired) }
            let email = readString(at: db, key: "cursorAuth/cachedEmail")
            return .success(SessionCredential(cookie: cookie, email: email))
        case .expired:
            return .failure(.expired)
        case .encrypted:
            return .failure(.encrypted)
        case .keychain:
            return .failure(.keychain)
        case .missing:
            return .failure(.missing)
        case .unreadable:
            return .failure(.unreadable)
        }
    }

    private enum TokenOutcome {
        case token(String)
        case expired, encrypted, keychain, missing, unreadable
    }

    private static func readAccessToken(at url: URL) -> TokenOutcome {
        guard let raw = readString(at: url, key: "cursorAuth/accessToken") else {
            return .missing
        }
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            value = String(value.dropFirst().dropLast())
        }
        guard !value.isEmpty else { return .missing }

        if value.hasPrefix("cursor-safe-storage:") {
            switch CursorSafeStorage.unseal(value, interactive: true) {
            case let .opened(plain):
                value = plain
            case .needsConsent:
                return .keychain
            case .failed:
                return .encrypted
            }
        }

        guard let claims = JWTClaims.decode(value) else { return .unreadable }
        if claims.isExpired { return .expired }
        return .token(value)
    }

    private static func readString(at url: URL, key: String) -> String? {
        var database: OpaquePointer?
        var components = URLComponents()
        components.scheme = "file"
        components.path = url.path
        components.queryItems = [URLQueryItem(name: "mode", value: "ro")]
        guard let uri = components.string else { return nil }
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        guard sqlite3_open_v2(uri, &database, flags, nil) == SQLITE_OK, let database else {
            sqlite3_close(database)
            return nil
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 300)

        var statement: OpaquePointer?
        let sql = "SELECT value FROM ItemTable WHERE key = ? LIMIT 1"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            return nil
        }
        defer { sqlite3_finalize(statement) }

        return key.withCString { pointer in
            guard sqlite3_bind_text(statement, 1, pointer, -1, nil) == SQLITE_OK else { return nil }
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            guard let raw = sqlite3_column_text(statement, 0) else { return nil }
            return String(cString: raw)
        }
    }
}
