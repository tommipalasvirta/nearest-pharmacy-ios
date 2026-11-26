import CoreLocation

/// A route from the user to a pharmacy, reduced to the values the app shows.
///
/// Plain values rather than `MKRoute`, so it is `Sendable`, comparable and easy to build in tests.
struct Route: Equatable, Sendable {
    enum Mode: Sendable {
        case walking
        case driving
    }

    struct Step: Equatable, Identifiable, Sendable {
        let id: Int
        let instruction: String
        /// Length of this step in metres.
        let distance: CLLocationDistance
    }

    struct Coordinate: Equatable, Sendable {
        let latitude: CLLocationDegrees
        let longitude: CLLocationDegrees
    }

    let mode: Mode
    /// Length of the route in metres.
    let distance: CLLocationDistance
    /// Expected travel time in seconds.
    let travelTime: TimeInterval
    /// The line to draw on the map.
    let path: [Coordinate]
    let steps: [Step]

    /// Up to this straight-line distance a route is planned on foot; beyond it, by car.
    static let walkableDistance: CLLocationDistance = 3_000

    static func mode(forStraightLineDistance distance: CLLocationDistance) -> Mode {
        distance <= walkableDistance ? .walking : .driving
    }
}

extension Route.Coordinate {
    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
