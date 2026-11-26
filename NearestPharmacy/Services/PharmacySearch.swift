import Contacts
import CoreLocation
import MapKit

/// Finds pharmacies around a point. The view model depends on this protocol, so tests can
/// inject a mock and the data source can be swapped without touching the UI.
protocol PharmacySearching: Sendable {
    /// Pharmacies within roughly `radius` metres of `location`, in any order.
    /// An area with no pharmacies is an empty array, not an error.
    func pharmacies(near location: CLLocation, radius: CLLocationDistance) async throws -> [Pharmacy]
}

/// Apple Maps points of interest, filtered to the pharmacy category.
struct MapKitPharmacySearch: PharmacySearching {
    func pharmacies(near location: CLLocation, radius: CLLocationDistance) async throws -> [Pharmacy] {
        let request = MKLocalPointsOfInterestRequest(
            center: location.coordinate,
            radius: min(radius, MKLocalPointsOfInterestRequest.maxRadius)
        )
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.pharmacy])

        do {
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems.compactMap(Pharmacy.init(mapItem:))
        } catch let error as MKError where error.code == .placemarkNotFound {
            // MapKit reports "nothing in this area" as an error; for this app it is a valid answer.
            return []
        }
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
            website: mapItem.url
        )
    }

    /// "Mannerheimintie 5, Helsinki". `CNPostalAddress.street` already has the house number
    /// in the order the country uses.
    private static func shortAddress(from address: CNPostalAddress?) -> String? {
        guard let address else { return nil }
        let parts = [address.street, address.city].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
