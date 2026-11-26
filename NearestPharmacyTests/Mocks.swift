import CoreLocation
@testable import NearestPharmacy

/// Stands in for Core Location. Tests set the permission and the fix it should report.
@MainActor
final class MockLocationProvider: LocationProviding {
    var authorization: LocationAuthorization = .authorized
    /// What the user "answers" when the permission prompt is shown.
    var authorizationAfterPrompt: LocationAuthorization = .authorized
    /// If set, permission changes to this while a location request is in flight.
    var authorizationAfterLocationRequest: LocationAuthorization?
    var locationResult: Result<CLLocation, any Error> = .success(Fixture.origin)

    private(set) var promptCount = 0
    private(set) var locationRequestCount = 0

    func requestAuthorization() async -> LocationAuthorization {
        guard authorization == .notDetermined else { return authorization }
        promptCount += 1
        authorization = authorizationAfterPrompt
        return authorization
    }

    func currentLocation() async throws -> CLLocation {
        locationRequestCount += 1
        if let authorizationAfterLocationRequest {
            authorization = authorizationAfterLocationRequest
        }
        return try locationResult.get()
    }
}

/// Stands in for the MapKit search. Records each radius asked for and answers from `handler`.
@MainActor
final class MockPharmacySearch: PharmacySearching {
    var handler: (CLLocationDistance) throws -> [Pharmacy] = { _ in [] }
    private(set) var requestedRadii: [CLLocationDistance] = []

    func pharmacies(near location: CLLocation, radius: CLLocationDistance) async throws -> [Pharmacy] {
        requestedRadii.append(radius)
        return try handler(radius)
    }
}

/// Stands in for MapKit directions. Records each destination and answers from `result`.
@MainActor
final class MockRouteProvider: RouteProviding {
    var result: Result<Route, any Error> = .success(Fixture.route)
    private(set) var requestedDestinations: [Pharmacy.ID] = []

    func route(from origin: CLLocation, to destination: Pharmacy) async throws -> Route {
        requestedDestinations.append(destination.id)
        return try result.get()
    }
}

struct TestError: Error {}

enum Fixture {
    /// Helsinki Central Station.
    static var origin: CLLocation {
        CLLocation(latitude: 60.1699, longitude: 24.9384)
    }

    static let route = Route(
        mode: .walking,
        distance: 320,
        travelTime: 240,
        path: [
            Route.Coordinate(latitude: 60.1699, longitude: 24.9384),
            Route.Coordinate(latitude: 60.1708, longitude: 24.9384),
        ],
        steps: [Route.Step(id: 1, instruction: "Head north", distance: 320)]
    )

    /// A pharmacy `metres` due north of `origin`. The name doubles as its id.
    static func pharmacy(_ name: String, metresNorth metres: CLLocationDistance) -> Pharmacy {
        // One degree of latitude is about 111.4 km at Helsinki's latitude.
        let latitude = origin.coordinate.latitude + metres / 111_412
        return Pharmacy(id: name, name: name, latitude: latitude, longitude: origin.coordinate.longitude)
    }

    /// `count` pharmacies, 100 m apart, starting 100 m north of `origin`.
    static func pharmacies(count: Int) -> [Pharmacy] {
        (1...count).map { pharmacy("Pharmacy \($0)", metresNorth: CLLocationDistance($0) * 100) }
    }
}
