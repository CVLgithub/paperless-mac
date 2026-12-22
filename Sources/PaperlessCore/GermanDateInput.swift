import Foundation

/// Dates as they are typed and shown in forms (`22.12.2026`), kept as `2026-12-22` for the server.
public enum GermanDateInput {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    /// Understands `22.12.2026`, `1.2.26`, `22.12.` (this year), `22122026` and `2026-12-22`.
    /// Nothing for days that do not exist, such as the 31st of February.
    public static func isoDate(from text: String, currentYear: Int) -> String? {
        let trimmed = text.filter { !$0.isWhitespace }
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII }) else { return nil }

        if trimmed.contains("-") {
            let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0].count == 4, let numbers = numbers(parts) else { return nil }
            return iso(year: numbers[0], month: numbers[1], day: numbers[2])
        }
        if trimmed.count == 8, let all = numbers([Substring(trimmed)])?.first {
            return iso(year: all % 10_000, month: all / 10_000 % 100, day: all / 1_000_000)
        }
        var parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 3, parts[2].isEmpty { parts.removeLast() }
        guard (2...3).contains(parts.count), let numbers = numbers(parts) else { return nil }
        guard parts.count == 3 else { return iso(year: currentYear, month: numbers[1], day: numbers[0]) }
        switch parts[2].count {
        case 2: return iso(year: 2000 + numbers[2], month: numbers[1], day: numbers[0])
        case 4: return iso(year: numbers[2], month: numbers[1], day: numbers[0])
        default: return nil
        }
    }

    /// `22.12.2026` for `2026-12-22`. Anything else stays as it is, so that nothing typed gets lost.
    public static func displayText(for iso: String) -> String {
        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, isoDate(from: iso, currentYear: 0) == iso else { return iso }
        return "\(parts[2]).\(parts[1]).\(parts[0])"
    }

    public static func isValid(iso: String) -> Bool {
        isoDate(from: iso, currentYear: 0) == iso
    }

    private static func numbers(_ parts: [Substring]) -> [Int]? {
        var result: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isNumber }), let number = Int(part) else { return nil }
            result.append(number)
        }
        return result
    }

    private static func iso(year: Int, month: Int, day: Int) -> String? {
        guard (1000...9999).contains(year), (1...12).contains(month), day >= 1,
              let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: first), days.contains(day) else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
