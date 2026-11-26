import CoreLocation
import Observation
import Testing
@testable import NearestPharmacy

/// Stands in for Core Location. Tests set the permission and the fix it should report.
/// Observable like the real service, so the view model notices when a test changes the permission.
@MainActor
@Observable
final class MockLocationProvider: LocationProviding {
    var authorization: LocationAuthorization = .authorized
    /// What the user "answers" when the permission prompt is shown.
    var authorizationAfterPrompt: LocationAuthorization = .authorized
    /// If set, permission changes to this while a location request is in flight.
    var authorizationAfterLocationRequest: LocationAuthorization?
    var locationResult: Result<CLLocation, any Error> = .success(Fixture.origin)

    private(set) var promptCount = 0
    private(set) var locationRequestCount = 0

    func requestAuthorization() async {
        guard authorization == .notDetermined else { return }
        promptCount += 1
        authorization = authorizationAfterPrompt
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
    /// If set, a search that starts now is held at the gate before it answers.
    var gate: Gate?
    private(set) var requestedRadii: [CLLocationDistance] = []

    func pharmacies(near location: CLLocation, radius: CLLocationDistance) async throws -> [Pharmacy] {
        requestedRadii.append(radius)
        // Decided when the search starts, so a held search still gives its own answer.
        let answer = Result { try handler(radius) }
        await gate?.wait()
        return try answer.get()
    }
}

/// Stands in for MapKit directions. Records each destination and answers from `result`.
@MainActor
final class MockRouteProvider: RouteProviding {
    var result: Result<Route, any Error> = .success(Fixture.route)
    /// If set, a request that starts now is held at the gate before it answers.
    var gate: Gate?
    private(set) var requestedDestinations: [Pharmacy.ID] = []

    func route(from origin: CLLocation, to destination: Pharmacy) async throws -> Route {
        requestedDestinations.append(destination.id)
        // Decided when the request starts, so a held request still gives its own answer.
        let answer = result
        await gate?.wait()
        return try answer.get()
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

/// Holds a mock's answer back until the test opens it, so a test can act while a request
/// is in flight. Once open it stays open.
@MainActor
final class Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    /// Whether a request has arrived and is being held.
    var isWaiting: Bool { !waiters.isEmpty }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let held = waiters
        waiters = []
        held.forEach { $0.resume() }
    }
}

/// Gives other work its turn on the main actor until `condition` holds. Bounded, so a test
/// waiting for something that never happens fails here instead of hanging.
@MainActor
func waitUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<100_000 {
        if condition() { return }
        await Task.yield()
    }
    Issue.record("Waited for something that did not happen", sourceLocation: sourceLocation)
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
        november(25, at: hour)
    }

    /// A time in November 2026, in Helsinki unless a test says otherwise. The 23rd is a
    /// Monday and the 29th a Sunday.
    static func november(_ day: Int, at hour: Int, minute: Int = 0, in timeZone: String = timeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone)!
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    /// `count` pharmacies, 100 m apart, starting 100 m north of `origin`.
    static func pharmacies(count: Int) -> [Pharmacy] {
        (1...count).map { pharmacy("Pharmacy \($0)", metresNorth: CLLocationDistance($0) * 100) }
    }
}
