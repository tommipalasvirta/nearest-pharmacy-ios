import CoreLocation
import Testing
@testable import NearestPharmacy

struct RouteTests {
    @Test func plansOnFootUpToThreeKilometres() {
        #expect(Route.mode(forStraightLineDistance: 3_000) == .walking)
    }

    @Test func plansByCarBeyondThreeKilometres() {
        #expect(Route.mode(forStraightLineDistance: 3_001) == .driving)
    }
}

struct RankedPharmacyTests {
    private func ranked(distance: CLLocationDistance) -> RankedPharmacy {
        let pharmacy = Pharmacy(id: "Any", name: "Any", latitude: 60.1699, longitude: 24.9384)
        return RankedPharmacy(rank: 1, pharmacy: pharmacy, distance: distance)
    }

    @Test func opensWalkingDirectionsInTheGoogleMapsApp() {
        let url = ranked(distance: 500).googleMapsAppURL

        #expect(url?.absoluteString == "comgooglemaps://?saddr=&daddr=60.1699,24.9384&directionsmode=walking")
    }

    @Test func opensDrivingDirectionsInTheGoogleMapsAppWhenFar() {
        let url = ranked(distance: 12_000).googleMapsAppURL

        #expect(url?.absoluteString == "comgooglemaps://?saddr=&daddr=60.1699,24.9384&directionsmode=driving")
    }

    @Test func linksToTheSameDirectionsOnTheGoogleMapsWebsite() {
        let origin = CLLocationCoordinate2D(latitude: 60.17, longitude: 24.94)

        let url = ranked(distance: 500).googleMapsWebURL(from: origin)

        #expect(url?.absoluteString == "https://www.google.com/maps/dir/?api=1&origin=60.17%2C24.94&destination=60.1699%2C24.9384&travelmode=walking")
    }

    /// Without a known starting point the website asks for one, rather than being sent a wrong one.
    @Test func leavesTheStartOutOfTheWebsiteLinkWhenTheUserIsNotLocated() {
        let url = ranked(distance: 500).googleMapsWebURL(from: nil)

        #expect(url?.absoluteString == "https://www.google.com/maps/dir/?api=1&destination=60.1699%2C24.9384&travelmode=walking")
    }

    /// 80 m per minute, rounded to the nearest minute and never less than one.
    @Test(arguments: [(0, 1), (30, 1), (119, 1), (120, 2), (400, 5), (1_000, 13)])
    func estimatesWalkingTime(metres: Int, minutes: Int) {
        let ranked = RankedPharmacy(
            rank: 1,
            pharmacy: Fixture.pharmacy("Any", metresNorth: 0),
            distance: CLLocationDistance(metres)
        )

        #expect(ranked.walkingMinutes == minutes)
    }
}

struct PharmacyLinkTests {
    private func pharmacy(phoneNumber: String?) -> Pharmacy {
        var pharmacy = Fixture.pharmacy("Any", metresNorth: 0)
        pharmacy.phoneNumber = phoneNumber
        return pharmacy
    }

    @Test(arguments: [("+358 9 000 0000", "tel:+35890000000"), ("(09) 123-456", "tel:09123456")])
    func dialsOnlyTheDigitsAndThePlusOfAPhoneNumber(written: String, link: String) {
        #expect(pharmacy(phoneNumber: written).phoneURL?.absoluteString == link)
    }

    @Test(arguments: [nil, "", "n/a"])
    func hasNoPhoneLinkWithoutADialableNumber(written: String?) {
        #expect(pharmacy(phoneNumber: written).phoneURL == nil)
    }
}
