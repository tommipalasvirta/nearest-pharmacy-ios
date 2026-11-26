import CoreLocation
import Testing
@testable import NearestPharmacy

@MainActor
struct PharmacyFinderViewModelTests {
    private let location = MockLocationProvider()
    private let search = MockPharmacySearch()
    private let routes = MockRouteProvider()
    private let radii = PharmacyFinderViewModel.searchRadii

    /// The view model reads the permission when it is created, so set up `location` first.
    private func makeViewModel() -> PharmacyFinderViewModel {
        PharmacyFinderViewModel(location: location, search: search, routes: routes)
    }

    // MARK: - Ranking

    @Test func ranksPharmaciesNearestFirst() async {
        search.handler = { _ in
            [
                Fixture.pharmacy("Far", metresNorth: 900),
                Fixture.pharmacy("Near", metresNorth: 100),
                Fixture.pharmacy("Middle", metresNorth: 400),
            ]
        }
        let viewModel = makeViewModel()

        await viewModel.start()

        let ranked = viewModel.pharmacies
        #expect(ranked.map(\.pharmacy.name) == ["Near", "Middle", "Far"])
        #expect(ranked.map(\.rank) == [1, 2, 3])
        #expect(ranked.map(\.distance) == ranked.map(\.distance).sorted())
    }

    @Test func measuresDistanceFromTheUsersLocation() async throws {
        search.handler = { _ in [Fixture.pharmacy("Near", metresNorth: 250)] }
        let viewModel = makeViewModel()

        await viewModel.start()

        let nearest = try #require(viewModel.pharmacies.first)
        #expect(abs(nearest.distance - 250) < 1)
    }

    @Test func listsAPharmacyReturnedTwiceOnlyOnce() async {
        search.handler = { _ in
            [
                Fixture.pharmacy("A", metresNorth: 100),
                Fixture.pharmacy("A", metresNorth: 100),
                Fixture.pharmacy("B", metresNorth: 200),
            ]
        }
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.pharmacies.map(\.pharmacy.name) == ["A", "B"])
    }

    @Test func remembersTheLocationResultsAreRankedFrom() async {
        let here = Fixture.origin
        location.locationResult = .success(here)
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.userLocation === here)
    }

    // MARK: - Widening the search radius

    @Test func searchesOnlyTheSmallestRadiusWhenItHasEnoughResults() async {
        search.handler = { _ in Fixture.pharmacies(count: PharmacyFinderViewModel.enoughResults) }
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(search.requestedRadii == [radii[0]])
    }

    @Test func stopsWideningAtTheFirstRadiusWithEnoughResults() async {
        let second = radii[1]
        search.handler = { radius in
            Fixture.pharmacies(count: radius >= second ? PharmacyFinderViewModel.enoughResults : 1)
        }
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(search.requestedRadii == [radii[0], radii[1]])
        #expect(viewModel.pharmacies.count == PharmacyFinderViewModel.enoughResults)
    }

    @Test func triesEveryRadiusInOrderWhenResultsStaySparse() async {
        search.handler = { _ in Fixture.pharmacies(count: 2) }
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(search.requestedRadii == radii)
    }

    @Test func showsSparseResultsRatherThanNothing() async {
        search.handler = { _ in Fixture.pharmacies(count: 2) }
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.pharmacies.count == 2)
    }

    @Test func keepsResultsFromASmallerSearchWhenAWiderOneFails() async {
        let smallest = radii[0]
        search.handler = { radius in
            guard radius == smallest else { throw TestError() }
            return Fixture.pharmacies(count: 2)
        }
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.pharmacies.count == 2)
        #expect(search.requestedRadii == [radii[0], radii[1]])
    }

    // MARK: - Empty and failure states

    @Test func reportsEmptyWhenNoRadiusFindsAPharmacy() async {
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.phase == .empty)
        #expect(search.requestedRadii == radii)
    }

    @Test func reportsSearchFailureWhenTheSearchThrows() async {
        search.handler = { _ in throw TestError() }
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.phase == .failed(.searchFailed))
    }

    @Test func reportsLocationFailureWithoutSearching() async {
        location.locationResult = .failure(TestError())
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.phase == .failed(.locationUnavailable))
        #expect(search.requestedRadii.isEmpty)
    }

    @Test func refreshRecoversAfterAFailure() async {
        search.handler = { _ in throw TestError() }
        let viewModel = makeViewModel()
        await viewModel.start()

        search.handler = { _ in Fixture.pharmacies(count: 5) }
        await viewModel.refresh()

        #expect(viewModel.pharmacies.count == 5)
    }

    // MARK: - Route to a pharmacy

    /// A view model that has finished a search with five results.
    private func makeLoadedViewModel() async -> PharmacyFinderViewModel {
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let viewModel = makeViewModel()
        await viewModel.start()
        return viewModel
    }

    @Test func plansARouteToTheOpenedPharmacy() async throws {
        let viewModel = await makeLoadedViewModel()
        let second = try #require(viewModel.pharmacies.dropFirst().first)

        await viewModel.loadRoute(to: second)

        #expect(viewModel.routePhase == .ready(Fixture.route))
        #expect(routes.requestedDestinations == [second.id])
    }

    @Test func reportsWhenNoRouteCanBePlanned() async throws {
        let viewModel = await makeLoadedViewModel()
        routes.result = .failure(TestError())

        await viewModel.loadRoute(to: try #require(viewModel.pharmacies.first))

        #expect(viewModel.routePhase == .unavailable)
    }

    @Test func removesTheRouteWhenThePharmacyIsClosed() async throws {
        let viewModel = await makeLoadedViewModel()
        await viewModel.loadRoute(to: try #require(viewModel.pharmacies.first))

        viewModel.clearRoute()

        #expect(viewModel.routePhase == .idle)
    }

    @Test func removesTheRouteWhenSearchingAgain() async throws {
        let viewModel = await makeLoadedViewModel()
        await viewModel.loadRoute(to: try #require(viewModel.pharmacies.first))

        await viewModel.refresh()

        #expect(viewModel.routePhase == .idle)
    }

    @Test func doesNotPlanARouteBeforeTheUserIsLocated() async {
        location.authorization = .notDetermined
        let viewModel = makeViewModel()
        let pharmacy = RankedPharmacy(rank: 1, pharmacy: Fixture.pharmacy("Any", metresNorth: 100), distance: 100)

        await viewModel.loadRoute(to: pharmacy)

        #expect(viewModel.routePhase == .idle)
        #expect(routes.requestedDestinations.isEmpty)
    }

    // MARK: - Permission

    @Test func waitsForTheUserBeforeAskingForPermission() async {
        location.authorization = .notDetermined
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.phase == .needsPermission)
        #expect(location.promptCount == 0)
        #expect(location.locationRequestCount == 0)
    }

    @Test func searchesOnceTheUserGrantsPermission() async {
        location.authorization = .notDetermined
        location.authorizationAfterPrompt = .authorized
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let viewModel = makeViewModel()

        await viewModel.requestPermission()

        #expect(location.promptCount == 1)
        #expect(viewModel.pharmacies.count == 5)
    }

    @Test func showsDeniedWhenTheUserDeclinesThePrompt() async {
        location.authorization = .notDetermined
        location.authorizationAfterPrompt = .denied
        let viewModel = makeViewModel()

        await viewModel.requestPermission()

        #expect(viewModel.phase == .permissionDenied)
        #expect(location.locationRequestCount == 0)
    }

    @Test func startsInDeniedWhenPermissionWasDeniedEarlier() {
        location.authorization = .denied

        #expect(makeViewModel().phase == .permissionDenied)
    }

    @Test func startsInRestrictedWhenLocationIsRestricted() {
        location.authorization = .restricted

        #expect(makeViewModel().phase == .permissionRestricted)
    }

    @Test func searchesWhenPermissionIsGrantedInSettings() async {
        location.authorization = .denied
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let viewModel = makeViewModel()

        location.authorization = .authorized
        await viewModel.authorizationMayHaveChanged()

        #expect(viewModel.pharmacies.count == 5)
    }

    @Test func showsDeniedWhenPermissionIsRevokedInSettings() async {
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let viewModel = makeViewModel()
        await viewModel.start()

        location.authorization = .denied
        await viewModel.authorizationMayHaveChanged()

        #expect(viewModel.phase == .permissionDenied)
    }

    @Test func doesNotSearchAgainWhenPermissionIsUnchanged() async {
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let viewModel = makeViewModel()
        await viewModel.start()

        await viewModel.authorizationMayHaveChanged()

        #expect(location.locationRequestCount == 1)
        #expect(search.requestedRadii.count == 1)
    }

    @Test func showsDeniedWhenPermissionIsRevokedDuringALocationRequest() async {
        location.locationResult = .failure(TestError())
        location.authorizationAfterLocationRequest = .denied
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.phase == .permissionDenied)
    }
}

struct RouteTests {
    @Test func plansOnFootUpToThreeKilometres() {
        #expect(Route.mode(forStraightLineDistance: 3_000) == .walking)
    }

    @Test func plansByCarBeyondThreeKilometres() {
        #expect(Route.mode(forStraightLineDistance: 3_001) == .driving)
    }
}

struct RankedPharmacyTests {
    private func ranked(distance: CLLocationDistance) -> RankedPharmacy {
        let pharmacy = Pharmacy(id: "Any", name: "Any", latitude: 60.1699, longitude: 24.9384)
        return RankedPharmacy(rank: 1, pharmacy: pharmacy, distance: distance)
    }

    @Test func opensWalkingDirectionsInTheGoogleMapsApp() {
        let url = ranked(distance: 500).googleMapsAppURL

        #expect(url?.absoluteString == "comgooglemaps://?saddr=&daddr=60.1699,24.9384&directionsmode=walking")
    }

    @Test func opensDrivingDirectionsInTheGoogleMapsAppWhenFar() {
        let url = ranked(distance: 12_000).googleMapsAppURL

        #expect(url?.absoluteString == "comgooglemaps://?saddr=&daddr=60.1699,24.9384&directionsmode=driving")
    }

    @Test func linksToTheSameDirectionsOnTheGoogleMapsWebsite() {
        let origin = CLLocationCoordinate2D(latitude: 60.17, longitude: 24.94)

        let url = ranked(distance: 500).googleMapsWebURL(from: origin)

        #expect(url?.absoluteString == "https://www.google.com/maps/dir/?api=1&origin=60.17%2C24.94&destination=60.1699%2C24.9384&travelmode=walking")
    }

    /// 80 m per minute, rounded to the nearest minute and never less than one.
    @Test(arguments: [(0, 1), (30, 1), (119, 1), (120, 2), (400, 5), (1_000, 13)])
    func estimatesWalkingTime(metres: Int, minutes: Int) {
        let ranked = RankedPharmacy(
            rank: 1,
            pharmacy: Fixture.pharmacy("Any", metresNorth: 0),
            distance: CLLocationDistance(metres)
        )

        #expect(ranked.walkingMinutes == minutes)
    }
}
