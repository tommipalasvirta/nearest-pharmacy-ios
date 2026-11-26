import CoreLocation
import Observation

/// Location permission, reduced to the cases the app treats differently.
enum LocationAuthorization: Sendable {
    case notDetermined
    case restricted
    case denied
    case authorized
}

/// What the view model needs from Core Location. Tests inject a mock.
@MainActor
protocol LocationProviding: AnyObject {
    var authorization: LocationAuthorization { get }

    /// Shows the system prompt if the user has not been asked yet, and returns the outcome.
    func requestAuthorization() async -> LocationAuthorization

    /// A single, fresh position fix.
    func currentLocation() async throws -> CLLocation
}

/// `CLLocationManager` wrapped as an observable, async service.
///
/// The app only needs to know where the user is at the moment they search, so this asks for
/// one fix at a time with `requestLocation()` instead of streaming updates.
@MainActor
@Observable
final class LocationService: NSObject, LocationProviding {
    /// A stored property kept in sync by the delegate, so that Observation can track it.
    private(set) var authorization: LocationAuthorization

    @ObservationIgnored private let manager: CLLocationManager
    @ObservationIgnored private var authorizationWaiters: [CheckedContinuation<LocationAuthorization, Never>] = []
    @ObservationIgnored private var locationWaiters: [CheckedContinuation<CLLocation, any Error>] = []

    init(manager: CLLocationManager = CLLocationManager()) {
        self.manager = manager
        self.authorization = LocationAuthorization(manager.authorizationStatus)
        super.init()
        manager.delegate = self
        // Ranking pharmacies does not need GPS precision, and a coarser fix arrives sooner.
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func requestAuthorization() async -> LocationAuthorization {
        guard authorization == .notDetermined else { return authorization }
        return await withCheckedContinuation { continuation in
            authorizationWaiters.append(continuation)
            manager.requestWhenInUseAuthorization()
        }
    }

    func currentLocation() async throws -> CLLocation {
        try await withCheckedThrowingContinuation { continuation in
            locationWaiters.append(continuation)
            // Callers that arrive while a request is in flight share its result.
            if locationWaiters.count == 1 {
                manager.requestLocation()
            }
        }
    }
}

// Core Location calls its delegate on the thread that created the manager, which is the main
// thread here; `@preconcurrency` lets the main-actor methods satisfy the protocol.
extension LocationService: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = LocationAuthorization(manager.authorizationStatus)
        guard authorization != .notDetermined else { return }

        let waiters = authorizationWaiters
        authorizationWaiters = []
        waiters.forEach { $0.resume(returning: authorization) }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }

        let waiters = locationWaiters
        locationWaiters = []
        waiters.forEach { $0.resume(returning: location) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        let waiters = locationWaiters
        locationWaiters = []
        waiters.forEach { $0.resume(throwing: error) }
    }
}

extension LocationAuthorization {
    init(_ status: CLAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .restricted: self = .restricted
        case .denied: self = .denied
        case .authorizedWhenInUse, .authorizedAlways: self = .authorized
        @unknown default: self = .denied
        }
    }
}
