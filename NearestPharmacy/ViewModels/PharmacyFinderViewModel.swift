import CoreLocation
import Observation

/// Drives the whole app: permission, locating, searching and ranking.
///
/// Every screen is a rendering of `phase`, so a state cannot be forgotten in the UI.
@MainActor
@Observable
final class PharmacyFinderViewModel {
    enum Phase: Equatable {
        /// The user has not been asked for their location yet.
        case needsPermission
        case permissionDenied
        case permissionRestricted
        case locating
        case searching
        /// At least one pharmacy, nearest first.
        case loaded([RankedPharmacy])
        /// The widest search found nothing.
        case empty
        case failed(Failure)
    }

    enum Failure: Equatable {
        /// Permission is granted but no position fix arrived.
        case locationUnavailable
        /// The pharmacy search failed, usually because the device is offline.
        case searchFailed
    }

    /// The route to the pharmacy the user has opened.
    enum RoutePhase: Equatable {
        /// No pharmacy is open.
        case idle
        case loading
        case ready(Route)
        /// No route could be planned, or the request failed.
        case unavailable
    }

    /// Search radii in metres, tried in order until there are `enoughResults`.
    /// A city centre is answered by the first small search; a rural area still finds something.
    static let searchRadii: [CLLocationDistance] = [1_500, 5_000, 15_000, 50_000]
    static let enoughResults = 5

    private(set) var phase: Phase
    /// The position the current results are ranked from.
    private(set) var userLocation: CLLocation?
    private(set) var routePhase: RoutePhase = .idle

    private let location: any LocationProviding
    private let search: any PharmacySearching
    private let routes: any RouteProviding
    /// The pharmacy the newest route request is for, so a slower, older one is ignored.
    private var routeDestination: Pharmacy.ID?
    /// Identifies the newest refresh, so a slower, older one cannot overwrite its result.
    private var refreshID = 0

    init(location: any LocationProviding, search: any PharmacySearching, routes: any RouteProviding) {
        self.location = location
        self.search = search
        self.routes = routes
        self.phase = Self.blockedPhase(for: location.authorization) ?? .locating
    }

    /// The ranked pharmacies, or an empty array in every phase but `loaded`.
    var pharmacies: [RankedPharmacy] {
        if case .loaded(let pharmacies) = phase { pharmacies } else { [] }
    }

    var isWorking: Bool {
        phase == .locating || phase == .searching
    }

    /// Call once when the UI appears. Searches straight away if permission was granted earlier.
    func start() async {
        await refresh()
    }

    /// Shows the system permission prompt, then searches if the user allowed access.
    func requestPermission() async {
        _ = await location.requestAuthorization()
        await authorizationMayHaveChanged()
    }

    /// Call when the app becomes active again: the user may have changed the permission in Settings.
    func authorizationMayHaveChanged() async {
        if let blocked = Self.blockedPhase(for: location.authorization) {
            phase = blocked
        } else if isBlockedOnPermission {
            // Only start a search when permission is what we were waiting for;
            // otherwise a search is already running or its results are on screen.
            await refresh()
        }
    }

    /// Locates the user and searches again. Also the retry action for the failure states.
    func refresh() async {
        if let blocked = Self.blockedPhase(for: location.authorization) {
            phase = blocked
            return
        }

        refreshID += 1
        let id = refreshID
        phase = .locating
        // A route belongs to the results it was planned from.
        clearRoute()

        let origin: CLLocation
        do {
            origin = try await location.currentLocation()
        } catch {
            guard id == refreshID else { return }
            // Core Location also fails when access is revoked mid-request.
            phase = Self.blockedPhase(for: location.authorization) ?? .failed(.locationUnavailable)
            return
        }
        guard id == refreshID else { return }

        userLocation = origin
        phase = .searching

        do {
            let ranked = try await pharmaciesWidening(around: origin).ranked(from: origin)
            guard id == refreshID else { return }
            phase = ranked.isEmpty ? .empty : .loaded(ranked)
        } catch {
            guard id == refreshID else { return }
            phase = .failed(.searchFailed)
        }
    }

    /// Plans a route from the user's position to `item`, for the map and the detail screen.
    func loadRoute(to item: RankedPharmacy) async {
        guard let origin = userLocation else { return }

        routeDestination = item.id
        routePhase = .loading
        do {
            let route = try await routes.route(from: origin, to: item.pharmacy)
            guard routeDestination == item.id else { return }
            routePhase = .ready(route)
        } catch {
            guard routeDestination == item.id else { return }
            routePhase = .unavailable
        }
    }

    /// Call when the user leaves a pharmacy's detail screen.
    func clearRoute() {
        routeDestination = nil
        routePhase = .idle
    }

    /// Searches in growing circles and stops at the first one with enough pharmacies.
    private func pharmaciesWidening(around origin: CLLocation) async throws -> [Pharmacy] {
        var found: [Pharmacy] = []
        for radius in Self.searchRadii {
            do {
                found = try await search.pharmacies(near: origin, radius: radius)
            } catch where !found.isEmpty {
                // A wider search failed, but a smaller one already found some: show those.
                break
            }
            if found.count >= Self.enoughResults { break }
        }
        return found
    }

    private var isBlockedOnPermission: Bool {
        switch phase {
        case .needsPermission, .permissionDenied, .permissionRestricted: true
        default: false
        }
    }

    /// The phase that explains why location cannot be used, or `nil` when it can.
    private static func blockedPhase(for authorization: LocationAuthorization) -> Phase? {
        switch authorization {
        case .notDetermined: .needsPermission
        case .denied: .permissionDenied
        case .restricted: .permissionRestricted
        case .authorized: nil
        }
    }
}
