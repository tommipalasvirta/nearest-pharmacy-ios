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

/// Stands in for OpenStreetMap. Records each radius asked for and answers from `result`.
@MainActor
final class MockOpeningHours: OpeningHoursProviding {
    var result: Result<OpeningHoursLookup, any Error> = .success(OpeningHoursLookup(records: [], source: .live))
    /// What the app has saved for the area; `nil` for an area it has nothing for.
    var saved: OpeningHoursLookup?
    /// Runs when a lookup starts, so a test can look at the state while it is in flight.
    var whenRequested: () -> Void = {}
    private(set) var requestedRadii: [CLLocationDistance] = []

    func savedOpeningHours(near location: CLLocation) -> OpeningHoursLookup? {
        saved
    }

    func openingHours(near location: CLLocation, radius: CLLocationDistance) async throws -> OpeningHoursLookup {
        requestedRadii.append(radius)
        whenRequested()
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

    /// The time zone of `origin`, and of the fixture pharmacies unless a test says otherwise.
    static let timeZone = "Europe/Helsinki"

    /// A pharmacy `metres` due north of `origin`. The name doubles as its id.
    static func pharmacy(_ name: String, metresNorth metres: CLLocationDistance, timeZone: String = timeZone) -> Pharmacy {
        // One degree of latitude is about 111.4 km at Helsinki's latitude.
        let latitude = origin.coordinate.latitude + metres / 111_412
        return Pharmacy(
            id: name,
            name: name,
            latitude: latitude,
            longitude: origin.coordinate.longitude,
            timeZoneIdentifier: timeZone
        )
    }

    /// What OpenStreetMap would hold for `pharmacy`: its name and position, with `hours`
    /// in the `opening_hours` syntax.
    static func record(for pharmacy: Pharmacy, hours: String) -> OpeningHoursRecord {
        OpeningHoursRecord(name: pharmacy.name, latitude: pharmacy.latitude, longitude: pharmacy.longitude, hours: hours)
    }

    /// Wednesday 25 November 2026 at `hour` o'clock in Helsinki.
    static func wednesday(at hour: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone)!
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: hour))!
    }

    /// `count` pharmacies, 100 m apart, starting 100 m north of `origin`.
    static func pharmacies(count: Int) -> [Pharmacy] {
        (1...count).map { pharmacy("Pharmacy \($0)", metresNorth: CLLocationDistance($0) * 100) }
    }
}
