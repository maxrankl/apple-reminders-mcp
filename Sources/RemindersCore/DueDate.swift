import Foundation

/// A reminder due date. Reminders distinguish between a calendar day without a time
/// ("all-day", stored as `dueDateComponents` without hour/minute) and a concrete point
/// in time.
public enum DueDate: Sendable, Equatable {
    /// A calendar day without a time of day.
    case date(year: Int, month: Int, day: Int)
    /// A concrete instant.
    case dateTime(Date)

    public var isDateOnly: Bool {
        if case .date = self { return true }
        return false
    }
}

/// Parses ISO 8601 input and formats output in a fixed time zone (the system time zone
/// in production; injectable for tests).
///
/// Accepted input:
/// - `YYYY-MM-DD` → date-only
/// - `YYYY-MM-DDTHH:MM`, `YYYY-MM-DDTHH:MM:SS`, optionally with fractional seconds,
///   followed by an optional offset `Z`, `±HH:MM` or `±HHMM`. A space may replace `T`.
///   Without an offset the time is interpreted in the codec's time zone.
///
/// Output:
/// - date-only → `YYYY-MM-DD`
/// - date-time → `YYYY-MM-DDTHH:MM:SS±HH:MM` in the codec's time zone (never `Z`).
public struct DateCodec: Sendable {
    public let timeZone: TimeZone
    private let calendar: Calendar

    public init(timeZone: TimeZone = .current) {
        self.timeZone = timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    // MARK: Parsing

    public func parse(_ input: String) throws -> DueDate {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var scanner = Cursor(text)

        guard let year = scanner.digits(4), scanner.consume("-"),
            let month = scanner.digits(2), scanner.consume("-"),
            let day = scanner.digits(2)
        else { throw invalid(input) }

        guard (1...12).contains(month), (1...31).contains(day), isValidDay(year, month, day) else {
            throw invalid(input, reason: "the date does not exist")
        }

        if scanner.atEnd {
            return .date(year: year, month: month, day: day)
        }

        guard scanner.consume("T") || scanner.consume("t") || scanner.consume(" "),
            let hour = scanner.digits(2), scanner.consume(":"),
            let minute = scanner.digits(2)
        else { throw invalid(input) }

        var second = 0
        var nanosecond = 0
        if scanner.consume(":") {
            guard let s = scanner.digits(2) else { throw invalid(input) }
            second = s
            if scanner.consume(".") || scanner.consume(",") {
                guard let fraction = scanner.digitString(), !fraction.isEmpty else { throw invalid(input) }
                let padded = String((fraction + "000000000").prefix(9))
                nanosecond = Int(padded) ?? 0
            }
        }
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else {
            throw invalid(input, reason: "the time is out of range")
        }

        var zone = timeZone
        if !scanner.atEnd {
            if scanner.consume("Z") || scanner.consume("z") {
                zone = TimeZone(secondsFromGMT: 0)!
            } else if let sign = scanner.sign() {
                guard let oh = scanner.digits(2) else { throw invalid(input) }
                _ = scanner.consume(":")
                guard let om = scanner.digits(2), oh <= 23, om <= 59 else { throw invalid(input) }
                guard let tz = TimeZone(secondsFromGMT: sign * (oh * 3600 + om * 60)) else {
                    throw invalid(input)
                }
                zone = tz
            } else {
                throw invalid(input)
            }
        }
        guard scanner.atEnd else { throw invalid(input) }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let components = DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute, second: second,
            nanosecond: nanosecond)
        guard let date = cal.date(from: components) else { throw invalid(input) }
        return .dateTime(date)
    }

    private func isValidDay(_ year: Int, _ month: Int, _ day: Int) -> Bool {
        let components = DateComponents(year: year, month: month, day: 1)
        guard let first = calendar.date(from: components),
            let range = calendar.range(of: .day, in: .month, for: first)
        else { return false }
        return range.contains(day)
    }

    private func invalid(_ input: String, reason: String? = nil) -> ToolError {
        var message =
            "Invalid date '\(input)'. Use ISO 8601: YYYY-MM-DD for a date without time, "
            + "or YYYY-MM-DDTHH:MM[:SS][Z|±HH:MM] for a date with time."
        if let reason { message += " (\(reason))" }
        return ToolError(.invalidArgument, message)
    }

    // MARK: Formatting

    public func format(_ due: DueDate) -> String {
        switch due {
        case .date(let y, let m, let d):
            return String(format: "%04d-%02d-%02d", y, m, d)
        case .dateTime(let date):
            return format(date)
        }
    }

    /// Formats an instant as `YYYY-MM-DDTHH:MM:SS±HH:MM` in the codec's time zone.
    public func format(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let offset = timeZone.secondsFromGMT(for: date)
        let sign = offset < 0 ? "-" : "+"
        let absOffset = abs(offset)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d%@%02d:%02d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0,
            sign, absOffset / 3600, (absOffset % 3600) / 60)
    }

    // MARK: Comparison helpers

    /// The instant used to compare due dates. Date-only values start at 00:00 in the
    /// codec's time zone.
    public func instant(of due: DueDate) -> Date? {
        switch due {
        case .dateTime(let date):
            return date
        case .date(let y, let m, let d):
            return calendar.date(from: DateComponents(year: y, month: m, day: d))
        }
    }

    /// Components of an instant in the codec's time zone (used by the EventKit layer).
    public func components(of date: Date) -> DateComponents {
        var components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date)
        components.timeZone = timeZone
        return components
    }
}

/// Tiny character cursor for the ISO 8601 parser.
private struct Cursor {
    private let chars: [Character]
    private var index = 0

    init(_ text: String) { chars = Array(text) }

    var atEnd: Bool { index >= chars.count }

    mutating func consume(_ c: Character) -> Bool {
        guard index < chars.count, chars[index] == c else { return false }
        index += 1
        return true
    }

    mutating func digits(_ count: Int) -> Int? {
        guard index + count <= chars.count else { return nil }
        let slice = chars[index..<(index + count)]
        guard slice.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        index += count
        return Int(String(slice))
    }

    mutating func digitString() -> String? {
        let start = index
        while index < chars.count, chars[index].isASCII, chars[index].isNumber { index += 1 }
        return String(chars[start..<index])
    }

    mutating func sign() -> Int? {
        if consume("+") { return 1 }
        if consume("-") { return -1 }
        return nil
    }
}
