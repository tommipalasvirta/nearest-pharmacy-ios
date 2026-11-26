import CoreLocation
import os
import Testing
@testable import NearestPharmacy

@MainActor
struct PharmacyFinderViewModelTests {
    private let location = MockLocationProvider()
    private let search = MockPharmacySearch()
    private let routes = MockRouteProvider()
    private let openingHours = MockOpeningHours()
    /// Noon on a Wednesday, until a test moves it.
    private let clock = OSAllocatedUnfairLock(initialState: Fixture.wednesday(at: 12))
    private let radii = PharmacyFinderViewModel.searchRadii

    /// The view model reads the permission when it is created, so set up `location` first.
    private func makeViewModel() -> PharmacyFinderViewModel {
        PharmacyFinderViewModel(
            location: location,
            search: search,
            routes: routes,
            hours: openingHours,
            clock: { [clock] in clock.withLock { $0 } }
        )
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

    @Test func removesTheRouteWhenLeavingThePharmacy() async throws {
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

    // MARK: - Overlapping requests

    // A slow answer must not replace what a later action has put on screen. These hold one
    // request at a gate, act, and only then let the held request answer.

    @Test func showsTheNewestSearchWhenAnOlderOneAnswersLater() async {
        let viewModel = makeViewModel()
        let gate = Gate()
        search.gate = gate
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let older = Task { await viewModel.refresh() }
        await waitUntil { gate.isWaiting }

        search.gate = nil
        search.handler = { _ in Fixture.pharmacies(count: 6) }
        await viewModel.refresh()
        gate.open()
        await older.value

        #expect(viewModel.pharmacies.count == 6)
        // The older search stops there; it does not go on to look up opening hours.
        #expect(openingHours.requestedRadii.count == 1)
    }

    @Test func keepsThePermissionScreenWhenASearchAnswersAfterAccessIsRevoked() async {
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let gate = Gate()
        search.gate = gate
        let viewModel = makeViewModel()
        let inFlight = Task { await viewModel.start() }
        await waitUntil { gate.isWaiting }

        location.authorization = .denied
        await viewModel.authorizationMayHaveChanged()
        gate.open()
        await inFlight.value

        #expect(viewModel.phase == .permissionDenied)
        #expect(openingHours.requestedRadii.isEmpty)
    }

    @Test func showsTheRouteToThePharmacyOpenedLast() async throws {
        let viewModel = await makeLoadedViewModel()
        let first = try #require(viewModel.pharmacies.first)
        let second = try #require(viewModel.pharmacies.dropFirst().first)
        let gate = Gate()
        routes.gate = gate
        let older = Task { await viewModel.loadRoute(to: first) }
        await waitUntil { gate.isWaiting }

        let routeToSecond = Route(mode: .walking, distance: 640, travelTime: 480, path: [], steps: [])
        routes.gate = nil
        routes.result = .success(routeToSecond)
        await viewModel.loadRoute(to: second)
        gate.open()
        await older.value

        #expect(viewModel.routePhase == .ready(routeToSecond))
        #expect(routes.requestedDestinations == [first.id, second.id])
    }

    @Test func ignoresARouteThatArrivesAfterLeavingThePharmacy() async throws {
        let viewModel = await makeLoadedViewModel()
        let first = try #require(viewModel.pharmacies.first)
        let gate = Gate()
        routes.gate = gate
        let inFlight = Task { await viewModel.loadRoute(to: first) }
        await waitUntil { gate.isWaiting }
        #expect(viewModel.routePhase == .loading)

        viewModel.clearRoute()
        gate.open()
        await inFlight.value

        #expect(viewModel.routePhase == .idle)
    }

    @Test func followsAPermissionChangeMadeWhileItsSearchIsRunning() async {
        location.authorization = .denied
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let gate = Gate()
        search.gate = gate
        let viewModel = makeViewModel()
        location.authorization = .authorized
        await waitUntil { gate.isWaiting }

        location.authorization = .denied
        gate.open()
        await waitUntil { viewModel.phase == .permissionDenied }

        #expect(viewModel.phase == .permissionDenied)
    }

    // MARK: - Opening hours

    // Four pharmacies, nearest first, named after their state at noon on a Wednesday.
    private static let closed = Fixture.pharmacy("Closed", metresNorth: 100)
    private static let open = Fixture.pharmacy("Open", metresNorth: 200)
    private static let alwaysOpen = Fixture.pharmacy("Round the clock", metresNorth: 300)
    /// OpenStreetMap has no opening hours for this one.
    private static let unlisted = Fixture.pharmacy("Unlisted", metresNorth: 400)

    private static let mixedHours = OpeningHoursLookup(
        records: [
            Fixture.record(for: closed, hours: "Mo-Fr 14:00-20:00"),
            Fixture.record(for: open, hours: "Mo-Fr 08:00-20:00"),
            Fixture.record(for: alwaysOpen, hours: "24/7"),
        ],
        source: .live
    )

    /// Makes the search find the four pharmacies, and the opening-hours lookup answer with `result`.
    private func findFourPharmacies(openingHours result: Result<OpeningHoursLookup, any Error>) {
        search.handler = { _ in [Self.closed, Self.open, Self.alwaysOpen, Self.unlisted] }
        openingHours.result = result
    }

    /// A view model that has found the four pharmacies and their opening hours.
    private func makeViewModelWithMixedHours() async -> PharmacyFinderViewModel {
        findFourPharmacies(openingHours: .success(Self.mixedHours))
        let viewModel = makeViewModel()
        await viewModel.start()
        return viewModel
    }

    @Test func loadsOpeningHoursOnceTheResultsAreIn() async {
        let viewModel = await makeViewModelWithMixedHours()

        #expect(viewModel.hoursPhase == .loaded(.live))
        #expect(viewModel.openStatus(for: Self.open) == .open(until: Fixture.wednesday(at: 20)))
        #expect(viewModel.openStatus(for: Self.closed) == .closed(opens: Fixture.wednesday(at: 14)))
        #expect(viewModel.openStatus(for: Self.alwaysOpen) == .open(until: nil))
    }

    @Test func knowsNothingAboutAPharmacyWithoutARecord() async {
        let viewModel = await makeViewModelWithMixedHours()

        #expect(viewModel.openStatus(for: Self.unlisted) == nil)
        #expect(viewModel.unknownHoursCount == 1)
    }

    @Test func treatsHoursItCannotReadAsUnknown() async {
        findFourPharmacies(openingHours: .success(OpeningHoursLookup(
            records: [
                Fixture.record(for: Self.open, hours: "Mo-Fr 08:00-20:00"),
                Fixture.record(for: Self.closed, hours: "sunrise-sunset"),
            ],
            source: .live
        )))
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.hoursPhase == .loaded(.live))
        #expect(viewModel.openStatus(for: Self.closed) == nil)
        #expect(viewModel.unknownHoursCount == 3)
    }

    @Test func looksUpOpeningHoursAsFarAsTheFurthestResult() async throws {
        let viewModel = await makeViewModelWithMixedHours()

        let furthest = try #require(viewModel.pharmacies.last)
        #expect(furthest.pharmacy == Self.unlisted)
        #expect(openingHours.requestedRadii == [furthest.distance])
    }

    @Test func readsOpeningHoursInThePharmacysOwnTimeZone() async {
        // Noon in Helsinki is five in the morning in New York.
        let abroad = Fixture.pharmacy("Abroad", metresNorth: 100, timeZone: "America/New_York")
        search.handler = { _ in [abroad] }
        openingHours.result = .success(OpeningHoursLookup(
            records: [Fixture.record(for: abroad, hours: "Mo-Fr 08:00-20:00")],
            source: .live
        ))
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.openStatus(for: abroad)?.isOpen == false)
    }

    @Test func putsTheOpenStateIntoWords() async {
        let viewModel = await makeViewModelWithMixedHours()

        #expect(viewModel.hoursSummary(for: Self.alwaysOpen) == HoursSummary(isOpen: true, text: "Open 24 hours"))
        #expect(viewModel.hoursSummary(for: Self.closed)?.isOpen == false)
        #expect(viewModel.hoursSummary(for: Self.unlisted) == nil)
    }

    @Test func writesAnOpeningTimeInThePharmacysOwnTimeZone() async throws {
        // Noon in Helsinki is five in the morning in New York, three hours before it opens.
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let abroad = Fixture.pharmacy("Abroad", metresNorth: 100, timeZone: newYork.identifier)
        search.handler = { _ in [abroad] }
        openingHours.result = .success(OpeningHoursLookup(
            records: [Fixture.record(for: abroad, hours: "Mo-Fr 08:00-20:00")],
            source: .live
        ))
        let viewModel = makeViewModel()

        await viewModel.start()

        let opens = Fixture.november(25, at: 8, in: newYork.identifier)
        let eightInNewYork = opens.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: newYork))
        #expect(viewModel.hoursSummary(for: abroad)?.text == "Closed, opens \(eightInNewYork)")
    }

    @Test func showsEveryPharmacyWhileTheFilterIsOff() async {
        let viewModel = await makeViewModelWithMixedHours()

        #expect(viewModel.canFilterByOpenNow)
        #expect(!viewModel.isFilteringByOpenNow)
        #expect(viewModel.visiblePharmacies == viewModel.pharmacies)
    }

    @Test func showsOnlyOpenPharmaciesWhenFiltering() async {
        let viewModel = await makeViewModelWithMixedHours()

        viewModel.showsOpenOnly = true

        #expect(viewModel.isFilteringByOpenNow)
        #expect(viewModel.visiblePharmacies.map(\.pharmacy) == [Self.open, Self.alwaysOpen])
    }

    @Test func numbersTheOpenPharmaciesFromOneNearestFirst() async {
        let viewModel = await makeViewModelWithMixedHours()
        let unfiltered = viewModel.pharmacies

        viewModel.showsOpenOnly = true

        let visible = viewModel.visiblePharmacies
        #expect(visible.map(\.rank) == [1, 2])
        #expect(visible.map(\.distance) == [unfiltered[1].distance, unfiltered[2].distance])
        // The full list keeps its own numbering.
        #expect(viewModel.pharmacies == unfiltered)
    }

    @Test func showsTheWholeListWhileOpeningHoursAreLoading() async {
        findFourPharmacies(openingHours: .success(Self.mixedHours))
        let viewModel = makeViewModel()
        viewModel.showsOpenOnly = true
        var hoursPhaseDuringLookup: PharmacyFinderViewModel.HoursPhase?
        var visibleDuringLookup: [Pharmacy] = []
        openingHours.whenRequested = {
            hoursPhaseDuringLookup = viewModel.hoursPhase
            visibleDuringLookup = viewModel.visiblePharmacies.map(\.pharmacy)
        }

        await viewModel.start()

        #expect(hoursPhaseDuringLookup == .loading)
        #expect(visibleDuringLookup == [Self.closed, Self.open, Self.alwaysOpen, Self.unlisted])
        // Once the hours are in, the choice made earlier takes effect.
        #expect(viewModel.visiblePharmacies.map(\.pharmacy) == [Self.open, Self.alwaysOpen])
    }

    @Test func doesNotOfferTheFilterBeforeASearch() {
        let viewModel = makeViewModel()

        viewModel.showsOpenOnly = true

        #expect(viewModel.hoursPhase == .idle)
        #expect(!viewModel.canFilterByOpenNow)
        #expect(!viewModel.isFilteringByOpenNow)
    }

    @Test func keepsTheListWhenOpeningHoursCannotBeLoaded() async {
        findFourPharmacies(openingHours: .failure(TestError()))
        let viewModel = makeViewModel()
        viewModel.showsOpenOnly = true

        await viewModel.start()

        #expect(viewModel.hoursPhase == .unavailable)
        #expect(!viewModel.canFilterByOpenNow)
        #expect(!viewModel.isFilteringByOpenNow)
        #expect(viewModel.pharmacies.count == 4)
        #expect(viewModel.visiblePharmacies == viewModel.pharmacies)
    }

    @Test func reportsOpeningHoursUnavailableWhenNoRecordIsNearAResult() async {
        let elsewhere = Fixture.pharmacy("Elsewhere", metresNorth: 5_000)
        findFourPharmacies(openingHours: .success(OpeningHoursLookup(
            records: [Fixture.record(for: elsewhere, hours: "24/7")],
            source: .live
        )))
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.hoursPhase == .unavailable)
        #expect(viewModel.unknownHoursCount == 4)
    }

    @Test func reportsOpeningHoursUnavailableWhenNoneCanBeRead() async {
        findFourPharmacies(openingHours: .success(OpeningHoursLookup(
            records: [Fixture.record(for: Self.open, hours: "sunrise-sunset")],
            source: .live
        )))
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.hoursPhase == .unavailable)
    }

    // The app carries saved opening hours for some areas. They are there before the network answers.

    private static let savedSource = OpeningHoursLookup.Source.snapshot(fetched: "2026-11-26")
    /// Saved hours that disagree with `mixedHours`, so a test can tell which ones are in use.
    private static let savedHours = OpeningHoursLookup(
        records: [Fixture.record(for: closed, hours: "24/7")],
        source: savedSource
    )

    @Test func showsSavedOpeningHoursWhileTheLookupIsRunning() async {
        findFourPharmacies(openingHours: .success(Self.mixedHours))
        openingHours.saved = Self.savedHours
        let viewModel = makeViewModel()
        var phaseDuringLookup: PharmacyFinderViewModel.HoursPhase?
        openingHours.whenRequested = { phaseDuringLookup = viewModel.hoursPhase }

        await viewModel.start()

        #expect(phaseDuringLookup == .loaded(Self.savedSource))
    }

    @Test func replacesSavedOpeningHoursWithCurrentOnes() async {
        findFourPharmacies(openingHours: .success(Self.mixedHours))
        openingHours.saved = Self.savedHours
        let viewModel = makeViewModel()

        await viewModel.start()

        #expect(viewModel.hoursPhase == .loaded(.live))
        #expect(viewModel.openStatus(for: Self.closed) == .closed(opens: Fixture.wednesday(at: 14)))
    }

    @Test func keepsSavedOpeningHoursWhenTheLookupFails() async {
        findFourPharmacies(openingHours: .failure(TestError()))
        openingHours.saved = Self.savedHours
        let viewModel = makeViewModel()
        viewModel.showsOpenOnly = true

        await viewModel.start()

        #expect(viewModel.hoursPhase == .loaded(Self.savedSource))
        #expect(viewModel.visiblePharmacies.map(\.pharmacy) == [Self.closed])
    }

    @Test func keepsTheFilterAndLoadsHoursAgainWhenSearchingAgain() async {
        let viewModel = await makeViewModelWithMixedHours()
        viewModel.showsOpenOnly = true

        await viewModel.refresh()

        #expect(viewModel.showsOpenOnly)
        #expect(openingHours.requestedRadii.count == 2)
        #expect(viewModel.hoursPhase == .loaded(.live))
        #expect(viewModel.visiblePharmacies.map(\.pharmacy) == [Self.open, Self.alwaysOpen])
    }

    @Test func dropsOpeningHoursWhenTheNextSearchFails() async {
        let viewModel = await makeViewModelWithMixedHours()

        search.handler = { _ in throw TestError() }
        await viewModel.refresh()

        #expect(viewModel.hoursPhase == .idle)
        #expect(viewModel.openStatus(for: Self.open) == nil)
    }

    @Test func followsTheClockOnceItIsUpdated() async {
        let viewModel = await makeViewModelWithMixedHours()
        viewModel.showsOpenOnly = true

        // The pharmacy that is open until 20:00 has closed; the one that opened at 14:00 has too.
        clock.withLock { $0 = Fixture.wednesday(at: 21) }
        #expect(viewModel.openStatus(for: Self.open)?.isOpen == true, "The time only moves when the clock is updated")

        viewModel.updateClock()

        #expect(viewModel.now == Fixture.wednesday(at: 21))
        #expect(viewModel.openStatus(for: Self.open)?.isOpen == false)
        #expect(viewModel.visiblePharmacies.map(\.pharmacy) == [Self.alwaysOpen])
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

    // The location service also reports a change of permission itself, so the view model
    // follows it without being told.

    @Test func searchesWhenTheLocationServiceReportsThatAccessWasGranted() async {
        location.authorization = .denied
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let viewModel = makeViewModel()

        location.authorization = .authorized
        await waitUntil { !viewModel.pharmacies.isEmpty }

        #expect(viewModel.pharmacies.count == 5)
    }

    @Test func showsDeniedWhenTheLocationServiceReportsThatAccessWasRevoked() async {
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let viewModel = makeViewModel()
        await viewModel.start()

        location.authorization = .denied
        await waitUntil { viewModel.pharmacies.isEmpty }

        #expect(viewModel.phase == .permissionDenied)
    }

    @Test func keepsFollowingThePermissionAfterItsFirstChange() async {
        location.authorization = .denied
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let viewModel = makeViewModel()
        location.authorization = .authorized
        // The search that follows the grant ends with its opening-hours lookup.
        await waitUntil { viewModel.hoursPhase == .unavailable }

        location.authorization = .denied
        await waitUntil { viewModel.pharmacies.isEmpty }

        #expect(viewModel.phase == .permissionDenied)
    }

    /// Coming back from Settings, the app and the location service both report the change.
    @Test func searchesOnceWhenAGrantIsReportedTwice() async {
        location.authorization = .denied
        search.handler = { _ in Fixture.pharmacies(count: 5) }
        let viewModel = makeViewModel()

        location.authorization = .authorized
        await viewModel.authorizationMayHaveChanged()
        // Give the location service's own report its turn.
        for _ in 0..<10 { await Task.yield() }

        #expect(viewModel.pharmacies.count == 5)
        #expect(location.locationRequestCount == 1)
        #expect(search.requestedRadii.count == 1)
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
