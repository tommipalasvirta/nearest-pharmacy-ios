import CoreLocation
import Testing
@testable import NearestPharmacy

/// The network search itself is MapKit's; these cover the filtering applied to its results.
struct MapKitPharmacySearchTests {
    private func listing(_ name: String, metresNorth: CLLocationDistance, phoneNumber: String? = "+358 9 000 0000") -> Pharmacy {
        var pharmacy = Fixture.pharmacy(name, metresNorth: metresNorth)
        pharmacy.phoneNumber = phoneNumber
        return pharmacy
    }

    @Test func dropsListingsWithoutAPhoneNumber() {
        let results = [
            listing("Real pharmacy", metresNorth: 200),
            listing("Spam listing", metresNorth: 100, phoneNumber: nil),
        ]

        let kept = MapKitPharmacySearch.plausible(results, within: 1_500, of: Fixture.origin)

        #expect(kept.map(\.name) == ["Real pharmacy"])
    }

    @Test func dropsPlacesOutsideTheSearchRadius() {
        let results = [
            listing("In range", metresNorth: 1_400),
            listing("Out of range", metresNorth: 1_600),
        ]

        let kept = MapKitPharmacySearch.plausible(results, within: 1_500, of: Fixture.origin)

        #expect(kept.map(\.name) == ["In range"])
    }
}
