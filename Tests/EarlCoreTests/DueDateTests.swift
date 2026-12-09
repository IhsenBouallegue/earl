import Foundation
import Testing
@testable import EarlCore

// T-2: deadlines read from a to-do's own words, counted from when it was said.
struct DueDateTests {
    static var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// Wednesday 9 December 2026, 10:00.
    static let said = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 10))!

    static func day(_ m: Int, _ d: Int, _ y: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d))!
    }

    func due(_ text: String) -> Date? { DueDate.parse(text, said: Self.said, calendar: Self.cal) }

    @Test func relativeDays() {
        #expect(due("Finish the onboarding copy today") == Self.day(12, 9))
        #expect(due("Send the deck tomorrow") == Self.day(12, 10))
        #expect(due("Angebot heute noch schicken") == Self.day(12, 9))
    }

    @Test func weekdaysNeedADeadlineWord() {
        #expect(due("Send the final copy to Tom by Wednesday") == Self.day(12, 16)) // said on a Wednesday: next week's
        #expect(due("Send the take-home exercise to Jamie by Friday") == Self.day(12, 11))
        #expect(due("Angebot bis Montag überarbeiten") == Self.day(12, 14))
        #expect(due("Prepare the Monday meeting") == nil)
        #expect(due("Book rooms for the January training") == nil)
    }

    @Test func weeksAndMonths() {
        #expect(due("Update the scanner firmware this week") == Self.day(12, 11))
        #expect(due("Share the numbers next week") == Self.day(12, 18))
        #expect(due("Close the books by end of the month") == Self.day(12, 31))
    }

    @Test func calendarDates() {
        #expect(due("Fill in the engagement survey by Friday the 24th") == Self.day(12, 11)) // the weekday wins
        #expect(due("Fill in the survey by the 24th") == Self.day(12, 24))
        #expect(due("Ship the beta on 3 Jan") == Self.day(1, 3, 2027))
        #expect(due("Ship the beta on Dec 18") == Self.day(12, 18))
        #expect(due("Vertrag bis 15.12. prüfen") == Self.day(12, 15))
        #expect(due("Release 2.4.1 notes") == nil)
        #expect(due("Book a usability session with two beta customers") == nil)
    }
}
