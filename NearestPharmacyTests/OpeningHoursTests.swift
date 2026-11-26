import Foundation
import Testing
@testable import NearestPharmacy

private typealias Interval = OpeningHours.Interval

private let helsinki = TimeZone(identifier: "Europe/Helsinki")!
private let newYork = TimeZone(identifier: "America/New_York")!

/// A time in the week of Monday 23 to Sunday 29 November 2026 (the 30th is the next Monday).
private func november(_ day: Int, _ hour: Int, _ minute: Int = 0, in timeZone: TimeZone = helsinki) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

struct OpeningHoursParsingTests {
    @Test func readsAWeekdayRange() throws {
        let hours = try #require(OpeningHours(osm: "Mo-Fr 08:00-20:00"))

        #expect(hours.intervals(on: .monday) == [Interval(open: 8 * 60, close: 20 * 60)])
        #expect(hours.intervals(on: .friday) == [Interval(open: 8 * 60, close: 20 * 60)])
        #expect(hours.intervals(on: .saturday).isEmpty)
    }

    @Test func readsAListOfDays() throws {
        let hours = try #require(OpeningHours(osm: "Mo-Fr,Su 09:00-17:00"))

        #expect(hours.intervals(on: .wednesday).count == 1)
        #expect(hours.intervals(on: .saturday).isEmpty)
        #expect(hours.intervals(on: .sunday).count == 1)
    }

    @Test func readsARangeThatWrapsAroundTheWeek() throws {
        let hours = try #require(OpeningHours(osm: "Sa-Mo 10:00-16:00"))

        let openDays = OpeningHours.Weekday.allCases.filter { !hours.intervals(on: $0).isEmpty }
        #expect(openDays == [.monday, .saturday, .sunday])
    }

    @Test func appliesHoursWithoutDaysToEveryDay() throws {
        let hours = try #require(OpeningHours(osm: "08:00-24:00"))

        for weekday in OpeningHours.Weekday.allCases {
            #expect(hours.intervals(on: weekday) == [Interval(open: 8 * 60, close: 24 * 60)])
        }
    }

    @Test func readsSeveralRangesInOneDaySortedByOpeningTime() throws {
        let hours = try #require(OpeningHours(osm: "Mo-Fr 13:00-17:00,08:00-12:00"))

        #expect(hours.intervals(on: .monday) == [
            Interval(open: 8 * 60, close: 12 * 60),
            Interval(open: 13 * 60, close: 17 * 60),
        ])
    }

    @Test func extendsARangePastMidnightIntoTheNextDay() throws {
        let hours = try #require(OpeningHours(osm: "Fr 22:00-02:00"))

        #expect(hours.intervals(on: .friday) == [Interval(open: 22 * 60, close: 26 * 60)])
        #expect(hours.intervals(on: .saturday).isEmpty)
    }

    @Test func readsAroundTheClock() throws {
        let hours = try #require(OpeningHours(osm: "24/7"))

        #expect(hours.intervals(on: .sunday) == [Interval(open: 0, close: 24 * 60)])
        #expect(hours == OpeningHours(osm: "00:00-24:00"))
    }

    @Test(arguments: ["off", "closed"])
    func readsClosedDays(keyword: String) throws {
        let hours = try #require(OpeningHours(osm: "Mo-Su 08:00-18:00; Sa,Su \(keyword)"))

        #expect(hours.intervals(on: .friday).count == 1)
        #expect(hours.intervals(on: .saturday).isEmpty)
        #expect(hours.intervals(on: .sunday).isEmpty)
    }

    @Test func letsALaterRuleReplaceAnEarlierOne() throws {
        let hours = try #require(OpeningHours(osm: "Mo-Su 08:00-20:00; Su 10:00-16:00"))

        #expect(hours.intervals(on: .saturday) == [Interval(open: 8 * 60, close: 20 * 60)])
        #expect(hours.intervals(on: .sunday) == [Interval(open: 10 * 60, close: 16 * 60)])
    }

    @Test func acceptsACommaBetweenRules() {
        let withComma = OpeningHours(osm: "Mo-Fr 10:00-18:00, Sa 10:00-15:00")

        #expect(withComma != nil)
        #expect(withComma == OpeningHours(osm: "Mo-Fr 10:00-18:00; Sa 10:00-15:00"))
    }

    /// Rules joined by a comma add to a day instead of replacing it: Wednesday here is open
    /// both in the morning and in the afternoon. The parser does not model that, and reading
    /// the comma as a semicolon would drop the morning.
    @Test(arguments: ["Mo-Fr 09:00-12:00, We 14:00-18:00", "08:00-20:00, Sa 10:00-16:00"])
    func doesNotGuessWhenRulesJoinedByACommaNameTheSameDay(value: String) {
        #expect(OpeningHours(osm: value) == nil)
    }

    @Test func letsRulesSeparatedByASemicolonNameTheSameDay() throws {
        let hours = try #require(OpeningHours(osm: "Mo-Fr 09:00-12:00; We 14:00-18:00"))

        #expect(hours.intervals(on: .wednesday) == [Interval(open: 14 * 60, close: 18 * 60)])
    }

    // Public and school holidays need a holiday calendar, so they are left out.

    @Test(arguments: ["PH,Su 10:00-19:00", "Su,PH 10:00-19:00", "Su,SH 10:00-19:00"])
    func appliesARuleNamingAHolidayToItsWeekdaysOnly(value: String) {
        #expect(OpeningHours(osm: value) != nil)
        #expect(OpeningHours(osm: value) == OpeningHours(osm: "Su 10:00-19:00"))
    }

    @Test(arguments: ["Mo-Fr 08:00-21:00; PH 10:00-18:00", "Mo-Fr 08:00-21:00; PH off"])
    func skipsARuleThatIsOnlyAboutHolidays(value: String) {
        #expect(OpeningHours(osm: value) != nil)
        #expect(OpeningHours(osm: value) == OpeningHours(osm: "Mo-Fr 08:00-21:00"))
    }

    @Test(arguments: [
        "",
        "PH off",                                  // nothing left once holidays are ignored
        "Mo-Fr",                                   // days without hours
        "Mo-Fr 08:00",                             // not a range
        "Mo-Fr 10:00+",                            // open-ended
        "Mo-Fr 25:00-26:00",
        "Mo-Fr 08:00-12:00 off",
        "Jun-Aug Mo-Fr 08:00-20:00",               // months
        "Dec 24 08:00-12:00",                      // dates
        "week 1-26 Mo 08:00-12:00",                // week numbers
        "sunrise-sunset",
        "Mo-Fr 08:00-20:00 \"by appointment\"",    // comments
        "Mo-Fr 08:00-12:00 || Sa 10:00-12:00",     // fallback rules
    ])
    func doesNotGuessAtUnsupportedSyntax(value: String) {
        #expect(OpeningHours(osm: value) == nil)
    }
}

struct OpeningHoursStatusTests {
    private let weekdaysAndSaturday = OpeningHours(osm: "Mo-Fr 08:00-20:00; Sa 10:00-16:00")!

    private func status(_ hours: OpeningHours, at date: Date, in timeZone: TimeZone = helsinki) -> OpenStatus {
        hours.status(at: date, in: timeZone)
    }

    @Test func isOpenDuringOpeningHoursUntilClosingTime() {
        let thursdayNoon = november(26, 12)

        #expect(status(weekdaysAndSaturday, at: thursdayNoon) == .open(until: november(26, 20)))
    }

    @Test func opensAtTheOpeningTimeAndIsClosedAtTheClosingTime() {
        #expect(status(weekdaysAndSaturday, at: november(26, 8)).isOpen)
        #expect(!status(weekdaysAndSaturday, at: november(26, 20)).isOpen)
    }

    @Test func isClosedBeforeOpeningAndOpensLaterThatDay() {
        let thursdayMorning = november(26, 7)

        #expect(status(weekdaysAndSaturday, at: thursdayMorning) == .closed(opens: november(26, 8)))
    }

    @Test func isClosedAfterClosingAndOpensTheNextDay() {
        let thursdayEvening = november(26, 21)

        #expect(status(weekdaysAndSaturday, at: thursdayEvening) == .closed(opens: november(27, 8)))
    }

    @Test func skipsADayWithoutHoursWhenLookingForTheNextOpening() {
        let sundayNoon = november(29, 12)

        #expect(status(weekdaysAndSaturday, at: sundayNoon) == .closed(opens: november(30, 8)))
    }

    @Test func staysOpenPastMidnightFromTheDayBefore() throws {
        let lateNights = try #require(OpeningHours(osm: "Fr,Sa 22:00-02:00"))

        // 01:00 on Saturday belongs to Friday's hours; on Friday there is no night before.
        #expect(status(lateNights, at: november(28, 1)) == .open(until: november(28, 2)))
        #expect(status(lateNights, at: november(28, 3)) == .closed(opens: november(28, 22)))
        #expect(status(lateNights, at: november(27, 1)) == .closed(opens: november(27, 22)))
    }

    @Test func reportsTheEndOfAContinuousRunAcrossMidnight() throws {
        let hours = try #require(OpeningHours(osm: "Fr 18:00-24:00; Sa 00:00-04:00"))

        #expect(status(hours, at: november(27, 23)) == .open(until: november(28, 4)))
    }

    @Test(arguments: ["24/7", "Mo-Su 00:00-24:00"])
    func hasNoClosingTimeWhenOpenAroundTheClock(value: String) throws {
        let hours = try #require(OpeningHours(osm: value))

        #expect(status(hours, at: november(26, 3)) == .open(until: nil))
    }

    @Test func hasNoOpeningTimeWhenItNeverOpens() throws {
        let hours = try #require(OpeningHours(osm: "Mo-Su off"))

        #expect(status(hours, at: november(26, 12)) == .closed(opens: nil))
    }

    // In Helsinki the clocks go forward on Sunday 29 March 2026: 03:00 becomes 04:00, so
    // that day is 23 hours long. Opening hours are wall-clock times and must not shift.

    private func march(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = helsinki
        return calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    @Test func keepsWallClockTimesOnTheDayTheClocksChange() throws {
        let everyDay = try #require(OpeningHours(osm: "Mo-Su 08:00-20:00"))

        #expect(status(everyDay, at: march(29, 12)) == .open(until: march(29, 20)))
        // From half past two that night, 08:00 is four and a half hours away, not five and a half.
        #expect(status(everyDay, at: march(29, 2, 30)) == .closed(opens: march(29, 8)))
        #expect(march(29, 8).timeIntervalSince(march(29, 2, 30)) == 4.5 * 3_600)
    }

    @Test func findsTheNextOpeningAcrossTheNightTheClocksChange() throws {
        let everyDay = try #require(OpeningHours(osm: "Mo-Su 08:00-20:00"))

        #expect(status(everyDay, at: march(28, 21)) == .closed(opens: march(29, 8)))
    }

    @Test func evaluatesHoursInThePlacesTimeZone() {
        // One instant: 09:00 on Thursday in Helsinki is 02:00 in New York.
        let instant = november(26, 9, in: helsinki)

        #expect(status(weekdaysAndSaturday, at: instant, in: helsinki) == .open(until: november(26, 20, in: helsinki)))
        #expect(status(weekdaysAndSaturday, at: instant, in: newYork) == .closed(opens: november(26, 8, in: newYork)))
    }
}
