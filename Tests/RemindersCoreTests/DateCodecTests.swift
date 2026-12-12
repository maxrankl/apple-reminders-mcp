import Foundation
import Testing

@testable import RemindersCore

@Suite("Date parsing and formatting")
struct DateCodecTests {
    let berlin = DateCodec(timeZone: TimeZone(identifier: "Europe/Berlin")!)

    @Test func dateOnlyStaysDateOnly() throws {
        #expect(try berlin.parse("2026-12-24") == .date(year: 2026, month: 12, day: 24))
        #expect(berlin.format(.date(year: 2026, month: 12, day: 24)) == "2026-12-24")
    }

    @Test func dateTimeWithoutOffsetUsesSystemZone() throws {
        let due = try berlin.parse("2026-12-24T18:30")
        // Berlin is UTC+1 in December.
        #expect(due == .dateTime(Date(timeIntervalSince1970: 1_798_133_400)))
        #expect(berlin.format(due) == "2026-12-24T18:30:00+01:00")
    }

    @Test func dateTimeWithZuluOrOffset() throws {
        let zulu = try berlin.parse("2026-07-01T10:00:00Z")
        #expect(berlin.format(zulu) == "2026-07-01T12:00:00+02:00")  // summer time
        let offset = try berlin.parse("2026-07-01T10:00:00-05:00")
        #expect(berlin.format(offset) == "2026-07-01T17:00:00+02:00")
        let compact = try berlin.parse("2026-07-01T10:00:00+0530")
        #expect(berlin.format(compact) == "2026-07-01T06:30:00+02:00")
    }

    @Test func fractionalSecondsAndSpaceSeparator() throws {
        let a = try berlin.parse("2026-03-01 08:00:05.250Z")
        guard case .dateTime(let date) = a else {
            Issue.record("expected date-time")
            return
        }
        #expect(abs(date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) - 0.25) < 0.001)
    }

    @Test func outputAlwaysHasExplicitOffsetNeverZ() {
        let utc = DateCodec(timeZone: TimeZone(identifier: "UTC")!)
        #expect(utc.format(Date(timeIntervalSince1970: 0)) == "1970-01-01T00:00:00+00:00")
        let ny = DateCodec(timeZone: TimeZone(identifier: "America/New_York")!)
        #expect(ny.format(Date(timeIntervalSince1970: 0)) == "1969-12-31T19:00:00-05:00")
    }

    @Test(arguments: [
        "", "2026", "2026-1-01", "2026-02-30", "2025-02-29", "2026-13-01", "2026-12-24T25:00",
        "2026-12-24T10:60", "2026-12-24T10:00+25:00", "tomorrow", "2026-12-24T10:00:00Zjunk",
        "2026-12-24T", "24.12.2026",
    ])
    func rejectsInvalidInput(_ input: String) {
        #expect(throws: ToolError.self) { try berlin.parse(input) }
    }

    @Test func leapDayIsAccepted() throws {
        #expect(try berlin.parse("2028-02-29") == .date(year: 2028, month: 2, day: 29))
    }

    @Test func instantOfDateOnlyIsLocalMidnight() throws {
        let instant = berlin.instant(of: .date(year: 2026, month: 12, day: 24))
        #expect(instant.map(berlin.format) == "2026-12-24T00:00:00+01:00")
    }
}
