import CoreLocation
import MapKit

/// Plans a route to a pharmacy. Behind a protocol for the same reason as the search:
/// the view model can be tested without MapKit.
protocol RouteProviding: Sendable {
    func route(from origin: CLLocation, to destination: Pharmacy) async throws -> Route
}

/// Apple Maps directions through `MKDirections`.
struct MapKitRouteProvider: RouteProviding {
    enum Failure: Error {
        case noRoute
    }

    func route(from origin: CLLocation, to destination: Pharmacy) async throws -> Route {
        let mode = Route.mode(forStraightLineDistance: destination.location.distance(from: origin))

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination.coordinate))
        request.transportType = mode == .walking ? .walking : .automobile

        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else { throw Failure.noRoute }
        return Route(route, mode: mode)
    }
}

private extension Route {
    init(_ route: MKRoute, mode: Mode) {
        let polyline = route.polyline
        var coordinates = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: polyline.pointCount)
        polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: polyline.pointCount))

        self.init(
            mode: mode,
            distance: route.distance,
            travelTime: route.expectedTravelTime,
            path: coordinates.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) },
            steps: route.steps.enumerated().compactMap { index, step in
                // MapKit starts a route with a step that has no instruction.
                step.instructions.isEmpty ? nil : Step(id: index, instruction: step.instructions, distance: step.distance)
            }
        )
    }
}
