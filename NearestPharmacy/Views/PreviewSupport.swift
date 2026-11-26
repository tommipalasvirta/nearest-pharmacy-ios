#if DEBUG
import CoreLocation

// Stand-ins for the real services. They let SwiftUI previews, and the `-demoState` launch
// argument, show every state without location permission or a network connection.

@MainActor
final class PreviewLocation: LocationProviding {
    enum Behaviour {
        case succeeds, fails, neverFinishes
    }

    private(set) var authorization: LocationAuthorization
    private let behaviour: Behaviour

    init(authorization: LocationAuthorization = .authorized, behaviour: Behaviour = .succeeds) {
        self.authorization = authorization
        self.behaviour = behaviour
    }

    func requestAuthorization() async -> LocationAuthorization {
        authorization = .authorized
        return authorization
    }

    func currentLocation() async throws -> CLLocation {
        switch behaviour {
        case .succeeds: return .helsinki
        case .fails: throw PreviewFailure()
        case .neverFinishes:
            try await Task.sleep(for: .seconds(3_600))
            return .helsinki
        }
    }
}

struct PreviewSearch: PharmacySearching {
    enum Behaviour {
        case finds([Pharmacy]), fails, neverFinishes
    }

    var behaviour: Behaviour = .finds(Pharmacy.samples)

    func pharmacies(near location: CLLocation, radius: CLLocationDistance) async throws -> [Pharmacy] {
        switch behaviour {
        case .finds(let pharmacies): return pharmacies
        case .fails: throw PreviewFailure()
        case .neverFinishes:
            try await Task.sleep(for: .seconds(3_600))
            return []
        }
    }
}

struct PreviewRoutes: RouteProviding {
    func route(from origin: CLLocation, to destination: Pharmacy) async throws -> Route {
        let distance = destination.location.distance(from: origin)
        // Streets are longer than the straight line; walking pace is about 80 m per minute.
        let length = distance * 1.3
        return Route(
            mode: Route.mode(forStraightLineDistance: distance),
            distance: length,
            travelTime: length / 80 * 60,
            path: [
                Route.Coordinate(latitude: origin.coordinate.latitude, longitude: origin.coordinate.longitude),
                Route.Coordinate(latitude: origin.coordinate.latitude, longitude: destination.longitude),
                Route.Coordinate(latitude: destination.latitude, longitude: destination.longitude),
            ],
            steps: [
                Route.Step(id: 1, instruction: "Head east on Kaivokatu", distance: length * 0.6),
                Route.Step(id: 2, instruction: "Turn left onto Mannerheimintie", distance: length * 0.4),
                Route.Step(id: 3, instruction: "The destination is on your right", distance: 0),
            ]
        )
    }
}

/// Opening hours for the sample pharmacies; the last one has none, like some real ones.
struct PreviewHours: OpeningHoursProviding {
    /// Every pharmacy closed all week, to show what the filter does when nothing is open.
    var allClosed = false

    func savedOpeningHours(near location: CLLocation) -> OpeningHoursLookup? {
        nil
    }

    func openingHours(near location: CLLocation, radius: CLLocationDistance) async throws -> OpeningHoursLookup {
        let hours = allClosed ? ["Mo-Su off", "Mo-Su off", "Mo-Su off"] : ["24/7", "Mo-Fr 09:00-12:00", "Mo-Su 07:00-23:00"]
        let records = zip(Pharmacy.samples, hours).map { pharmacy, hours in
            OpeningHoursRecord(name: pharmacy.name, latitude: pharmacy.latitude, longitude: pharmacy.longitude, hours: hours)
        }
        return OpeningHoursLookup(records: records, source: .live)
    }
}

struct PreviewFailure: Error {}

extension PharmacyFinderViewModel {
    static func preview(
        location: PreviewLocation = PreviewLocation(),
        search: PreviewSearch = PreviewSearch(),
        hours: PreviewHours = PreviewHours(),
        showsOpenOnly: Bool = false
    ) -> PharmacyFinderViewModel {
        let viewModel = PharmacyFinderViewModel(location: location, search: search, routes: PreviewRoutes(), hours: hours)
        viewModel.showsOpenOnly = showsOpenOnly
        return viewModel
    }

    /// The view model for `-demoState <name>`, which puts the app in one state with sample data.
    /// Useful for looking at the states that are awkward to reproduce, such as a failed search.
    static func demo(named name: String) -> PharmacyFinderViewModel? {
        switch name {
        case "results": .preview()
        case "empty": .preview(search: PreviewSearch(behaviour: .finds([])))
        case "noneOpen": .preview(hours: PreviewHours(allClosed: true), showsOpenOnly: true)
        case "searchFailed": .preview(search: PreviewSearch(behaviour: .fails))
        case "locationFailed": .preview(location: PreviewLocation(behaviour: .fails))
        case "locating": .preview(location: PreviewLocation(behaviour: .neverFinishes))
        case "searching": .preview(search: PreviewSearch(behaviour: .neverFinishes))
        case "needsPermission": .preview(location: PreviewLocation(authorization: .notDetermined))
        case "denied": .preview(location: PreviewLocation(authorization: .denied))
        case "restricted": .preview(location: PreviewLocation(authorization: .restricted))
        default: nil
        }
    }
}

extension CLLocation {
    /// Helsinki Central Station.
    static var helsinki: CLLocation {
        CLLocation(latitude: 60.1699, longitude: 24.9384)
    }
}

extension Pharmacy {
    /// Illustrative data; the positions and phone numbers are made up.
    static let samples: [Pharmacy] = [
        Pharmacy(
            id: "sample-1", name: "Asema-aukion Apteekki", latitude: 60.1690, longitude: 24.9415,
            address: "Mannerheimintie 5, Helsinki", phoneNumber: "+358 9 000 0001",
            website: URL(string: "https://example.com")
        ),
        Pharmacy(
            id: "sample-2", name: "Kampin Esimerkkiapteekki", latitude: 60.1687, longitude: 24.9322,
            address: "Urho Kekkosen katu 1, Helsinki", phoneNumber: "+358 9 000 0002"
        ),
        Pharmacy(
            id: "sample-3", name: "Kaisaniemen Esimerkkiapteekki", latitude: 60.1718, longitude: 24.9468,
            address: "Kaisaniemenkatu 6, Helsinki", phoneNumber: "+358 9 000 0003",
            website: URL(string: "https://example.org")
        ),
        Pharmacy(
            id: "sample-4", name: "Töölön Esimerkkiapteekki", latitude: 60.1795, longitude: 24.9253,
            address: "Runeberginkatu 44, Helsinki"
        ),
    ]
}
#endif
