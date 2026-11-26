import CoreLocation
import Foundation
import Testing
@testable import NearestPharmacy

// Times, durations and distances are written the way the device's region writes them. The
// expected text is therefore built with the same format styles, and these tests check the
// words around them and which day and time zone they are written for.

private let helsinki = TimeZone(identifier: Fixture.timeZone)!
private let newYork = TimeZone(identifier: "America/New_York")!

private func time(_ date: Date, in timeZone: TimeZone = helsinki) -> String {
    date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
}

private func minutes(_ count: Int, _ width: Duration.UnitsFormatStyle.UnitWidth) -> String {
    Duration.seconds(count * 60).formatted(.units(allowed: [.hours, .minutes], width: width))
}

struct HoursSummaryTests {
    /// Noon on Wednesday 25 November 2026 in Helsinki.
    private let noon = Fixture.wednesday(at: 12)

    @Test func saysWhenAnOpenPharmacyClosesLaterToday() {
        let closes = Fixture.november(25, at: 20)

        let summary = OpenStatus.open(until: closes).summary(at: noon, in: helsinki)

        #expect(summary == HoursSummary(isOpen: true, text: "Open until \(time(closes))"))
    }

    @Test func callsClosingAtTheEndOfTheDayMidnight() {
        let summary = OpenStatus.open(until: Fixture.november(26, at: 0)).summary(at: noon, in: helsinki)

        #expect(summary == HoursSummary(isOpen: true, text: "Open until midnight"))
    }

    @Test func saysTomorrowWhenItClosesAfterMidnight() {
        let closes = Fixture.november(26, at: 2)

        let summary = OpenStatus.open(until: closes).summary(at: noon, in: helsinki)

        #expect(summary.text == "Open until tomorrow \(time(closes))")
    }

    @Test func saysOpen24HoursWithoutAClosingTime() {
        let summary = OpenStatus.open(until: nil).summary(at: noon, in: helsinki)

        #expect(summary == HoursSummary(isOpen: true, text: "Open 24 hours"))
    }

    @Test func saysOnlyClosedWithoutAnOpeningTime() {
        let summary = OpenStatus.closed(opens: nil).summary(at: noon, in: helsinki)

        #expect(summary == HoursSummary(isOpen: false, text: "Closed"))
    }

    @Test func saysWhenAClosedPharmacyOpensLaterToday() {
        let opens = Fixture.november(25, at: 8)

        let summary = OpenStatus.closed(opens: opens).summary(at: Fixture.november(25, at: 7), in: helsinki)

        #expect(summary == HoursSummary(isOpen: false, text: "Closed, opens \(time(opens))"))
    }

    @Test func saysTomorrowWhenItOpensTheNextDay() {
        let opens = Fixture.november(26, at: 8)

        let summary = OpenStatus.closed(opens: opens).summary(at: Fixture.november(25, at: 21), in: helsinki)

        #expect(summary.text == "Closed, opens tomorrow \(time(opens))")
    }

    @Test func namesTheWeekdayWhenItOpensLaterThanTomorrow() {
        // Closed for the weekend: from Saturday afternoon until Monday morning.
        let saturdayAfternoon = Fixture.november(28, at: 17)
        let opens = Fixture.november(30, at: 8)
        let monday = opens.formatted(Date.FormatStyle(timeZone: helsinki).weekday(.abbreviated))

        let summary = OpenStatus.closed(opens: opens).summary(at: saturdayAfternoon, in: helsinki)

        #expect(summary.text == "Closed, opens \(monday) \(time(opens))")
    }

    @Test func writesTheTimeInTheGivenTimeZone() {
        // One moment: 20:00 in Helsinki is 13:00 in New York. At most one of the two is the
        // time zone of the device running the test.
        let closes = Fixture.november(25, at: 20)
        let status = OpenStatus.open(until: closes)

        #expect(status.summary(at: noon, in: helsinki).text == "Open until \(time(closes, in: helsinki))")
        #expect(status.summary(at: noon, in: newYork).text == "Open until \(time(closes, in: newYork))")
        #expect(time(closes, in: helsinki) != time(closes, in: newYork))
    }

    @Test func countsDaysInTheGivenTimeZone() {
        // Half past midnight in Helsinki is tomorrow there, and still this afternoon in New York.
        let lateEvening = Fixture.november(25, at: 23, minute: 30)
        let closes = Fixture.november(26, at: 0, minute: 30)
        let status = OpenStatus.open(until: closes)

        #expect(status.summary(at: lateEvening, in: helsinki).text == "Open until tomorrow \(time(closes, in: helsinki))")
        #expect(status.summary(at: lateEvening, in: newYork).text == "Open until \(time(closes, in: newYork))")
    }
}

struct RankedPharmacyTextTests {
    private func ranked(_ rank: Int = 1, metres: CLLocationDistance) -> RankedPharmacy {
        RankedPharmacy(rank: rank, pharmacy: Fixture.pharmacy("Kampin Apteekki", metresNorth: 0), distance: metres)
    }

    /// 3 km is as far as a route is planned on foot; at 80 m per minute that is 38 minutes.
    @Test func estimatesAWalkingTimeUpToWalkingDistance() {
        #expect(ranked(metres: 400).walkingTimeText == "About \(minutes(5, .abbreviated)) walk")
        #expect(ranked(metres: 3_000).walkingTimeText == "About \(minutes(38, .abbreviated)) walk")
    }

    /// Further away the route is planned by car, and a walking time would mislead.
    @Test func givesNoWalkingTimeBeyondWalkingDistance() {
        #expect(ranked(metres: 3_001).walkingTimeText == nil)
    }

    @Test func readsARowAsOneSentence() {
        let item = ranked(2, metres: 400)

        #expect(item.accessibilityDescription == "Number 2, Kampin Apteekki, \(item.spokenDistanceText) away, about \(minutes(5, .wide)) on foot")
    }

    @Test func leavesTheWalkingTimeOutOfTheSentenceBeyondWalkingDistance() {
        let item = ranked(7, metres: 3_001)

        #expect(item.accessibilityDescription == "Number 7, Kampin Apteekki, \(item.spokenDistanceText) away")
    }

    @Test func addsTheOpenStateToTheSentenceWhenItIsKnown() {
        let item = ranked(metres: 400)
        let hours = HoursSummary(isOpen: true, text: "Open 24 hours")

        #expect(item.accessibilityDescription(hours: hours) == "\(item.accessibilityDescription), Open 24 hours")
        #expect(item.accessibilityDescription(hours: nil) == item.accessibilityDescription)
    }
}

struct RouteTextTests {
    private func makeRoute(_ mode: Route.Mode, metres: CLLocationDistance, seconds: TimeInterval) -> Route {
        Route(mode: mode, distance: metres, travelTime: seconds, path: [], steps: [])
    }

    @Test func summarisesAWalkingRoute() {
        let route = makeRoute(.walking, metres: 450, seconds: 360)

        #expect(route.summaryText == "\(minutes(6, .abbreviated)) walk · \(Route.distanceText(450))")
        #expect(route.spokenSummaryText == "\(minutes(6, .wide)) walk, \(Route.distanceText(450, width: .wide))")
        #expect(route.symbolName == "figure.walk")
    }

    @Test func summarisesADrivingRoute() {
        let route = makeRoute(.driving, metres: 12_000, seconds: 900)

        #expect(route.summaryText == "\(minutes(15, .abbreviated)) drive · \(Route.distanceText(12_000))")
        #expect(route.symbolName == "car.fill")
    }

    /// A route of a few seconds is "1 min", never "0 min".
    @Test(arguments: [(10, 1), (60, 1), (61, 2), (359, 6)])
    func roundsTravelTimeUpToAWholeMinute(seconds: Int, minutes wholeMinutes: Int) {
        let route = makeRoute(.walking, metres: 100, seconds: TimeInterval(seconds))

        #expect(route.summaryText.hasPrefix("\(minutes(wholeMinutes, .abbreviated)) walk"))
    }
}
