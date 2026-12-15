
import Foundation

enum TokenUsage {
    static func format(_ tokens: Int64) -> String {
        let value = Double(tokens)
        if value >= 100_000_000 {
            return scaled(value / 100_000_000) + "亿 tokens"
        }
        if value >= 10_000_000 {
            return scaled(value / 10_000_000) + "千万 tokens"
        }
        if value >= 1_000_000 {
            return scaled(value / 1_000_000) + "百万 tokens"
        }
        if value >= 10_000 {
            return scaled(value / 10_000) + "万 tokens"
        }
        return "\(tokens) tokens"
    }

    private static func scaled(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    static func shanghaiDayStart(_ date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar.startOfDay(for: date)
    }

    static func sumTotalTokens(csv data: Data) -> Int64? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let rows = text.split(whereSeparator: \.isNewline)
        guard let header = rows.first else { return nil }
        let columns = splitCSV(String(header))
        guard let totalIndex = columns.firstIndex(of: "Total Tokens") else { return nil }
        var sum: Int64 = 0
        for row in rows.dropFirst() {
            let cells = splitCSV(String(row))
            guard totalIndex < cells.count else { continue }
            let raw = cells[totalIndex].replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            if let value = Int64(raw) {
                sum += value
            } else if let value = Double(raw), value.isFinite {
                sum += Int64(value.rounded())
            }
        }
        return sum
    }

    private static func splitCSV(_ line: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quoted = false
        for ch in line {
            if ch == "\"" {
                quoted.toggle()
                continue
            }
            if ch == ",", !quoted {
                out.append(current)
                current = ""
                continue
            }
            current.append(ch)
        }
        out.append(current)
        return out
    }
}
