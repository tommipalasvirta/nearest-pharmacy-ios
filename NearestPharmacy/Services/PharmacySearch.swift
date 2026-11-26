import Contacts
import CoreLocation
import MapKit

/// Finds pharmacies around a point. The view model depends on this protocol, so tests can
/// inject a mock and the data source can be swapped without touching the UI.
protocol PharmacySearching: Sendable {
    /// Pharmacies within `radius` metres of `location`, in any order.
    /// An area with no pharmacies is an empty array, not an error.
    func pharmacies(near location: CLLocation, radius: CLLocationDistance) async throws -> [Pharmacy]
}

/// Apple Maps as the data source, using two MapKit searches that cover each other's gaps:
///
/// - The points-of-interest request returns everything in the pharmacy category nearest first,
///   so it does not miss the closest one. It only reaches 2 km, so a wider search still runs
///   it at that reach to keep the nearest pharmacies in the result.
/// - The text search reaches any distance, but returns at most 25 places ordered by relevance,
///   and in a dense city that list can leave out the pharmacy across the street.
struct MapKitPharmacySearch: PharmacySearching {
    func pharmacies(near location: CLLocation, radius: CLLocationDistance) async throws -> [Pharmacy] {
        async let byCategory = categorySearch(near: location, radius: min(radius, MKLocalPointsOfInterestRequest.maxRadius))
        async let byName = textSearch(near: location, radius: radius)

        return Self.plausible(try await byCategory + byName, within: radius, of: location)
    }

    /// Keeps the results that are in range and look like real pharmacies, each one once:
    /// the same place usually comes back from both searches.
    ///
    /// Any business can list itself under the pharmacy category in Apple Maps, and the category
    /// contains listings that are not pharmacies. Across the cities tried during development
    /// those almost never had a phone number, while every actual pharmacy did, so a listing
    /// without one is dropped. MapKit also treats a search region as a hint and can return
    /// places far outside it, hence the distance check.
    static func plausible(_ pharmacies: [Pharmacy], within radius: CLLocationDistance, of location: CLLocation) -> [Pharmacy] {
        var seen = Set<Pharmacy.ID>()
        return pharmacies.filter { pharmacy in
            pharmacy.phoneNumber != nil
                && pharmacy.location.distance(from: location) <= radius
                && seen.insert(pharmacy.id).inserted
        }
    }

    private func categorySearch(near location: CLLocation, radius: CLLocationDistance) async throws -> [Pharmacy] {
        let request = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: radius)
        request.pointOfInterestFilter = .pharmacies
        return try await run(MKLocalSearch(request: request))
    }

    private func textSearch(near location: CLLocation, radius: CLLocationDistance) async throws -> [Pharmacy] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "pharmacy"
        request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = .pharmacies
        return try await run(MKLocalSearch(request: request))
    }

    private func run(_ search: MKLocalSearch) async throws -> [Pharmacy] {
        do {
            return try await search.start().mapItems.compactMap(Pharmacy.init(mapItem:))
        } catch let error as MKError where error.code == .placemarkNotFound {
            // MapKit reports "nothing in this area" as an error; for this app it is a valid answer.
            return []
        }
    }
}

private extension MKPointOfInterestFilter {
    static var pharmacies: MKPointOfInterestFilter {
        MKPointOfInterestFilter(including: [.pharmacy])
    }
}

extension Pharmacy {
    init?(mapItem: MKMapItem) {
        guard let name = mapItem.name, !name.isEmpty else { return nil }
        let placemark = mapItem.placemark
        let coordinate = placemark.coordinate

        self.init(
            // Name plus position is stable between searches, which keeps list and map selection steady.
            id: "\(name)@\(coordinate.latitude),\(coordinate.longitude)",
            name: name,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            address: Self.shortAddress(from: placemark.postalAddress),
            phoneNumber: mapItem.phoneNumber,
            website: mapItem.url,
            placeID: nil,
            timeZoneIdentifier: mapItem.timeZone?.identifier
        )
        if #available(iOS 18.0, *) {
            placeID = mapItem.identifier?.rawValue
        }
    }

    /// "Mannerheimintie 5, Helsinki". `CNPostalAddress.street` already has the house number
    /// in the order the country uses.
    private static func shortAddress(from address: CNPostalAddress?) -> String? {
        guard let address else { return nil }
        let parts = [address.street, address.city].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
