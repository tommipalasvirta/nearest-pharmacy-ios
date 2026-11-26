import CoreLocation
import Observation

/// Drives the whole app: permission, locating, searching, ranking and the "open now" filter.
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
        /// No pharmacy's detail screen is showing.
        case idle
        case loading
        case ready(Route)
        /// No route could be planned, or the request failed.
        case unavailable
    }

    /// Opening hours for the current results. They arrive after the list is on screen.
    enum HoursPhase: Equatable {
        case idle
        case loading
        case loaded(OpeningHoursLookup.Source)
        /// The lookup failed, or no result could be matched to opening hours.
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
    private(set) var hoursPhase: HoursPhase = .idle
    /// The user's choice to see only pharmacies that are open. It takes effect once opening
    /// hours are known, and is kept across searches.
    var showsOpenOnly = false
    /// The moment opening hours are evaluated at. Stored, so the list and the map agree.
    private(set) var now: Date

    private let location: any LocationProviding
    private let search: any PharmacySearching
    private let routes: any RouteProviding
    private let hours: any OpeningHoursProviding
    private let clock: @Sendable () -> Date
    /// Parsed opening hours of the pharmacies that could be matched to a record.
    private var schedules: [Pharmacy.ID: OpeningHours] = [:]
    /// The pharmacy the newest route request is for, so a slower, older one is ignored.
    private var routeDestination: Pharmacy.ID?
    /// Identifies the newest refresh, so a slower, older one cannot overwrite its result.
    private var refreshID = 0

    init(
        location: any LocationProviding,
        search: any PharmacySearching,
        routes: any RouteProviding,
        hours: any OpeningHoursProviding,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.location = location
        self.search = search
        self.routes = routes
        self.hours = hours
        self.clock = clock
        self.now = clock()
        self.phase = Self.blockedPhase(for: location.authorization) ?? .locating
        followAuthorization()
    }

    /// The ranked pharmacies, or an empty array in every phase but `loaded`.
    var pharmacies: [RankedPharmacy] {
        if case .loaded(let pharmacies) = phase { pharmacies } else { [] }
    }

    /// What the list and the map show: every pharmacy, or with the filter on only those
    /// open now, numbered again from 1 so the nearest open pharmacy comes first.
    var visiblePharmacies: [RankedPharmacy] {
        guard isFilteringByOpenNow else { return pharmacies }
        return pharmacies
            .filter { openStatus(for: $0.pharmacy)?.isOpen == true }
            .enumerated()
            .map { RankedPharmacy(rank: $0.offset + 1, pharmacy: $0.element.pharmacy, distance: $0.element.distance) }
    }

    /// The filter needs opening hours, so it is offered only once they have loaded.
    var canFilterByOpenNow: Bool {
        if case .loaded = hoursPhase { true } else { false }
    }

    var isFilteringByOpenNow: Bool {
        showsOpenOnly && canFilterByOpenNow
    }

    /// How many results have no known opening hours. The filter hides these.
    var unknownHoursCount: Int {
        pharmacies.filter { schedules[$0.id] == nil }.count
    }

    /// Whether `pharmacy` is open at `now`, or `nil` when its hours are not known.
    func openStatus(for pharmacy: Pharmacy) -> OpenStatus? {
        schedules[pharmacy.id]?.status(at: now, in: timeZone(for: pharmacy))
    }

    /// Opening hours are local times, so they are read in the pharmacy's time zone.
    func timeZone(for pharmacy: Pharmacy) -> TimeZone {
        pharmacy.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
    }

    /// Call regularly while results are on screen, so "open now" follows the time.
    func updateClock() {
        now = clock()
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
        await location.requestAuthorization()
        await authorizationMayHaveChanged()
    }

    /// Call when the app becomes active again: the user may have changed the permission in Settings.
    func authorizationMayHaveChanged() async {
        updateClock()
        if let blocked = Self.blockedPhase(for: location.authorization) {
            block(with: blocked)
        } else if isBlockedOnPermission {
            // Only start a search when permission is what we were waiting for;
            // otherwise a search is already running or its results are on screen.
            await refresh()
        }
    }

    /// Locates the user and searches again. Also the retry action for the failure states.
    func refresh() async {
        if let blocked = Self.blockedPhase(for: location.authorization) {
            block(with: blocked)
            return
        }

        refreshID += 1
        let id = refreshID
        phase = .locating
        // A route and opening hours belong to the results they were loaded for.
        clearRoute()
        schedules = [:]
        hoursPhase = .idle
        updateClock()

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
            // The list is on screen now; its opening hours follow when they arrive.
            await loadOpeningHours(for: ranked, around: origin, refresh: id)
        } catch {
            guard id == refreshID else { return }
            phase = .failed(.searchFailed)
        }
    }

    /// Gives the results their opening hours: saved ones at once where the app has them,
    /// then current ones from the network. A failed lookup leaves the saved hours in place;
    /// without those the filter is not offered. The list is unaffected either way.
    private func loadOpeningHours(for pharmacies: [RankedPharmacy], around origin: CLLocation, refresh id: Int) async {
        guard let furthest = pharmacies.last else { return }

        if let saved = hours.savedOpeningHours(near: origin) {
            apply(saved, to: pharmacies)
        }
        if !canFilterByOpenNow {
            hoursPhase = .loading
        }

        do {
            let lookup = try await hours.openingHours(near: origin, radius: furthest.distance)
            guard id == refreshID else { return }
            apply(lookup, to: pharmacies)
        } catch {
            guard id == refreshID, !canFilterByOpenNow else { return }
            hoursPhase = .unavailable
        }
    }

    /// Matches the looked-up records to the results and keeps the hours that can be read.
    private func apply(_ lookup: OpeningHoursLookup, to pharmacies: [RankedPharmacy]) {
        schedules = lookup.records
            .matched(to: pharmacies.map(\.pharmacy))
            .compactMapValues { OpeningHours(osm: $0.hours) }
        hoursPhase = schedules.isEmpty ? .unavailable : .loaded(lookup.source)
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

    /// Shows why location cannot be used. A search still in flight must not replace that
    /// screen with its results, so it is made stale.
    private func block(with blocked: Phase) {
        refreshID += 1
        phase = blocked
    }

    /// Reacts to permission changes as the location service reports them: the answer to the
    /// system prompt, or a switch flipped in Settings while the app is in the background.
    private func followAuthorization() {
        withObservationTracking {
            _ = location.authorization
        } onChange: { [weak self] in
            // Runs just before the value changes, so the new one is read on the next turn.
            Task { @MainActor in
                guard let self else { return }
                // Registered again first: the search below takes a while, and a change
                // during it must not be missed.
                self.followAuthorization()
                await self.authorizationMayHaveChanged()
            }
        }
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
