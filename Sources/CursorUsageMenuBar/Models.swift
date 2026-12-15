import Foundation

struct UsageRing: Identifiable, Equatable {
    var id: String
    var title: String
    var percent: Double
    var resetsAt: Date?
}

struct UsageSnapshot: Equatable {
    var planName: String?
    var email: String?
    var rings: [UsageRing]
    var resetLines: [String]
    var weeklySharedPool: Bool
    var billingCycleStart: Date?
    var billingCycleEnd: Date?
}

enum UsageTone {
    case normal, warning, danger

    static func tone(for percent: Double) -> UsageTone {
        if percent >= 90 { return .danger }
        if percent >= 75 { return .warning }
        return .normal
    }
}

enum ChineseTime {
    private static let shanghai = TimeZone(identifier: "Asia/Shanghai") ?? .current

    static func weekdayHM(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = shanghai
        let weekday = calendar.component(.weekday, from: date)
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let name = names[(weekday - 1 + 7) % 7]
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        return String(format: "%d 月 %d 日 %@ %02d:%02d", month, day, name, hour, minute)
    }

    static func sameLocalDay(_ a: Date, _ b: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = shanghai
        return calendar.isDate(a, inSameDayAs: b)
    }
}

enum DateParser {
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let basic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let number = Double(trimmed) { return parse(number) }
        return fractional.date(from: trimmed) ?? basic.date(from: trimmed)
    }

    static func parse(_ number: Double) -> Date? {
        guard number.isFinite, number > 0 else { return nil }
        if number > 10_000_000_000 { return Date(timeIntervalSince1970: number / 1000) }
        if number > 1_000_000_000 { return Date(timeIntervalSince1970: number) }
        return nil
    }
}
