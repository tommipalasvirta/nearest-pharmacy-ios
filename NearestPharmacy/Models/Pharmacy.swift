import CoreLocation

/// A pharmacy as a search returns it, before it is ranked against the user's position.
///
/// Plain values only, so the type is `Sendable`, `Hashable` and easy to build in tests.
struct Pharmacy: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let latitude: CLLocationDegrees
    let longitude: CLLocationDegrees
    var address: String?
    var phoneNumber: String?
    var website: URL?
    /// Apple Maps' identifier for the place, used to show Apple's own place card.
    /// Only available from iOS 18.
    var placeID: String?
    /// The time zone the pharmacy is in, which its opening hours are written in.
    var timeZoneIdentifier: String?

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var location: CLLocation {
        CLLocation(latitude: latitude, longitude: longitude)
    }
}

/// A pharmacy with its place in the distance-sorted list.
struct RankedPharmacy: Identifiable, Hashable, Sendable {
    /// 1 for the nearest pharmacy. The same number is shown in the list and on the map.
    let rank: Int
    let pharmacy: Pharmacy
    /// Straight-line distance from the user, in metres.
    let distance: CLLocationDistance

    var id: Pharmacy.ID { pharmacy.id }

    /// Rough walking time for the straight-line distance at about 4.8 km/h.
    /// Real routes are longer, so this is a lower bound.
    var walkingMinutes: Int {
        max(1, Int((distance / Self.walkingMetresPerMinute).rounded()))
    }

    private static let walkingMetresPerMinute: CLLocationDistance = 80
}

extension Sequence where Element == Pharmacy {
    /// Sorts pharmacies nearest first from `origin` and numbers them from 1.
    /// A pharmacy that appears more than once keeps a single entry.
    func ranked(from origin: CLLocation) -> [RankedPharmacy] {
        var seen = Set<Pharmacy.ID>()
        return self
            .filter { seen.insert($0.id).inserted }
            .map { (pharmacy: $0, distance: $0.location.distance(from: origin)) }
            .sorted { $0.distance < $1.distance }
            .enumerated()
            .map { RankedPharmacy(rank: $0.offset + 1, pharmacy: $0.element.pharmacy, distance: $0.element.distance) }
    }
}
