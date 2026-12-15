import Foundation

enum UsageAPIError: Error {
    case unauthorized
    case transport
    case badResponse(Int)
    case undecodable

    var message: String {
        switch self {
        case .unauthorized:
            return "Cursor 拒绝了当前会话。请打开 Cursor 重新登录。"
        case .transport:
            return "无法连接用量服务，请检查网络。"
        case let .badResponse(code):
            return "用量服务返回错误（HTTP \(code)）。"
        case .undecodable:
            return "用量响应无法解析。"
        }
    }
}

struct UsageSummaryDTO: Decodable {
    struct Individual: Decodable { var plan: PlanBucket? }
    var billingCycleStart: String?
    var billingCycleEnd: String?
    var membershipType: String?
    var isUnlimited: Bool?
    var individualUsage: Individual?
}

struct PlanBucket: Decodable {
    var autoPercentUsed: Double?
    var apiPercentUsed: Double?
    var totalPercentUsed: Double?

    enum CodingKeys: String, CodingKey {
        case autoPercentUsed, apiPercentUsed, totalPercentUsed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoPercentUsed = c.lossyDouble(.autoPercentUsed)
        apiPercentUsed = c.lossyDouble(.apiPercentUsed)
        totalPercentUsed = c.lossyDouble(.totalPercentUsed)
    }
}

struct PlanInfoDTO: Decodable {
    struct Info: Decodable {
        var planName: String?
        var includedUsagePeriod: String?
    }
    var planInfo: Info?
}

struct SandUsageDTO: Decodable {
    var usagePercent: Double?
    var hasNonZeroIncludedLimit: Bool?
    var nextResetTimestampUtc: String?
    var cursorPlanName: String?
}

extension KeyedDecodingContainer {
    func lossyDouble(_ key: Key) -> Double? {
        if let v = try? decodeIfPresent(Double.self, forKey: key), v.isFinite { return v }
        if let v = try? decodeIfPresent(Int.self, forKey: key) { return Double(v) }
        if let t = try? decodeIfPresent(String.self, forKey: key) { return Double(t.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}

final class UsageAPIClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 25
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }

    func fetch(cookie: String, emailHint: String?) async throws -> UsageSnapshot {
        let summaryData = try await send(
            url: URL(string: "https://cursor.com/api/usage-summary")!,
            method: "GET",
            cookie: cookie,
            referer: "https://cursor.com/dashboard/usage"
        )
        let decoder = JSONDecoder()
        let summary: UsageSummaryDTO
        do {
            summary = try decoder.decode(UsageSummaryDTO.self, from: summaryData)
        } catch {
            throw UsageAPIError.undecodable
        }

        async let planData = optional(
            url: URL(string: "https://cursor.com/api/dashboard/get-plan-info")!,
            method: "POST",
            cookie: cookie,
            referer: "https://cursor.com/dashboard/usage"
        )
        async let sandData = optional(
            url: URL(string: "https://cursor.com/api/dashboard/get-sand-usage-status")!,
            method: "POST",
            cookie: cookie,
            referer: "https://cursor.com/bot"
        )

        let plan = (try? await planData).flatMap { try? decoder.decode(PlanInfoDTO.self, from: $0) }
        let sand = (try? await sandData).flatMap { try? decoder.decode(SandUsageDTO.self, from: $0) }

        return UsageSnapshotBuilder.build(
            summary: summary,
            plan: plan,
            sand: sand,
            email: emailHint
        )
    }

    func fetchTokenTotals(cookie: String, cycleStart: Date, cycleEnd: Date?, now: Date = Date()) async -> (cycle: Int64?, today: Int64?) {
        let cycleStop = min(now, cycleEnd ?? now)
        async let cycle = fetchCSVTotal(cookie: cookie, start: cycleStart, end: cycleStop)
        async let today = fetchCSVTotal(cookie: cookie, start: TokenUsage.shanghaiDayStart(now), end: now)
        return (try? await cycle, try? await today)
    }

    private func fetchCSVTotal(cookie: String, start: Date, end: Date) async throws -> Int64 {
        let startMs = String(Int(start.timeIntervalSince1970 * 1000))
        let endMs = String(Int(max(end, start).timeIntervalSince1970 * 1000))
        let url = URL(string: "https://cursor.com/api/dashboard/export-usage-events-csv?startDate=\(startMs)&endDate=\(endMs)&strategy=tokens")!
        let data = try await send(url: url, method: "GET", cookie: cookie, referer: "https://cursor.com/dashboard/usage")
        guard let total = TokenUsage.sumTotalTokens(csv: data) else { throw UsageAPIError.undecodable }
        return total
    }

    private func optional(url: URL, method: String, cookie: String, referer: String) async throws -> Data {
        try await send(url: url, method: method, cookie: cookie, referer: referer)
    }

    private func send(url: URL, method: String, cookie: String, referer: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("WorkosCursorSessionToken=\(cookie)", forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://cursor.com", forHTTPHeaderField: "Origin")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("CursorUsageMenuBar/0.1", forHTTPHeaderField: "User-Agent")
        if method == "POST" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UsageAPIError.transport
        }
        guard let http = response as? HTTPURLResponse else { throw UsageAPIError.transport }
        switch http.statusCode {
        case 200:
            break
        case 401, 403, 300..<400:
            throw UsageAPIError.unauthorized
        default:
            throw UsageAPIError.badResponse(http.statusCode)
        }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = (object["error"] as? String)?.lowercased(),
           ["not_authenticated", "unauthorized", "unauthenticated"].contains(error) {
            throw UsageAPIError.unauthorized
        }
        return data
    }
}

enum UsageSnapshotBuilder {
    static func build(
        summary: UsageSummaryDTO,
        plan: PlanInfoDTO?,
        sand: SandUsageDTO?,
        email: String?
    ) -> UsageSnapshot {
        let planBucket = summary.individualUsage?.plan
        let auto = normalizePercent(planBucket?.autoPercentUsed)
        let api = normalizePercent(planBucket?.apiPercentUsed)
        let billingEnd = DateParser.parse(summary.billingCycleEnd)
        let billingStart = DateParser.parse(summary.billingCycleStart)
        let grokPercent = normalizePercent(sand?.usagePercent)
        let grokReset = DateParser.parse(sand?.nextResetTimestampUtc)
        let planName = plan?.planInfo?.planName ?? sand?.cursorPlanName ?? summary.membershipType
        let period = plan?.planInfo?.includedUsagePeriod?.uppercased() ?? ""
        let weeklyShared = period.contains("WEEKLY")

        var rings: [UsageRing] = []
        if weeklyShared {
            // X / weekly shared pool: avoid duplicate rings for the same percentage.
            if let auto {
                rings.append(UsageRing(id: "shared", title: "共享周用量", percent: auto, resetsAt: billingEnd))
            }
            if let api, let auto, abs(api - auto) >= 0.5 {
                rings.append(UsageRing(id: "other", title: "其他模型", percent: api, resetsAt: billingEnd))
            } else if let api, auto == nil {
                rings.append(UsageRing(id: "other", title: "其他模型", percent: api, resetsAt: billingEnd))
            }
            if let grokPercent, sand?.hasNonZeroIncludedLimit != false {
                let same = auto.map { abs($0 - grokPercent) < 0.5 } ?? false
                if !same {
                    rings.append(UsageRing(id: "grok", title: "Grok Bot", percent: grokPercent, resetsAt: grokReset))
                }
            }
        } else {
            if let auto {
                rings.append(UsageRing(id: "cursor", title: "Cursor", percent: auto, resetsAt: billingEnd))
            }
            if let api {
                rings.append(UsageRing(id: "other", title: "其他模型", percent: api, resetsAt: billingEnd))
            }
            if let grokPercent, sand?.hasNonZeroIncludedLimit != false {
                rings.append(UsageRing(id: "grok", title: "Grok Bot", percent: grokPercent, resetsAt: grokReset))
            }
        }

        let resetLines = makeResetLines(billingEnd: billingEnd, grokReset: grokReset, weeklyShared: weeklyShared)

        return UsageSnapshot(
            planName: displayPlan(planName),
            email: email,
            rings: rings,
            resetLines: resetLines,
            weeklySharedPool: weeklyShared,
            billingCycleStart: billingStart,
            billingCycleEnd: billingEnd
        )
    }

    /// Dashboard values are already percent points (e.g. 70.7). Never multiply by 100.
    private static func normalizePercent(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        if value < 0 { return 0 }
        // If a future payload ever returns 0...1 fractions, lift them — but only when clearly fractional.
        if value > 0, value <= 1.0 {
            // Ambiguous: treat as percent points when typical usage can be under 1%.
            // Keep as-is (already percent points). Spec: do not multiply already-percent by 100.
            return value
        }
        return min(value, 999)
    }

    private static func displayPlan(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        switch raw.lowercased() {
        case "pro_plus", "pro+": return "Pro+"
        case "pro": return "Pro"
        case "free": return "Free"
        case "ultra": return "Ultra"
        default: return raw
        }
    }

    private static func makeResetLines(billingEnd: Date?, grokReset: Date?, weeklyShared: Bool) -> [String] {
        switch (billingEnd, grokReset) {
        case let (b?, g?):
            if ChineseTime.sameLocalDay(b, g) {
                return ["重置于 \(ChineseTime.weekdayHM(b))"]
            }
            return [
                "重置于 \(ChineseTime.weekdayHM(b)) · 其他模型",
                "重置于 \(ChineseTime.weekdayHM(g)) · Grok Bot"
            ]
        case let (b?, nil):
            return ["重置于 \(ChineseTime.weekdayHM(b))" + (weeklyShared ? "" : " · 其他模型")]
        case let (nil, g?):
            return ["重置于 \(ChineseTime.weekdayHM(g)) · Grok Bot"]
        default:
            return []
        }
    }
}
