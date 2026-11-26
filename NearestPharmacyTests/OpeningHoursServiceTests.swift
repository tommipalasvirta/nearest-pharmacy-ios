import CoreLocation
import Testing
@testable import NearestPharmacy

private let tampere = CLLocation(latitude: 61.4978, longitude: 23.7610)

struct OpenStreetMapOpeningHoursTests {
    private let liveRecord = OpeningHoursRecord(name: "Live", latitude: 60.17, longitude: 24.94, hours: "24/7")

    private let savedRecord = OpeningHoursRecord(name: "Saved", latitude: 60.18, longitude: 24.95, hours: "Mo-Fr 08:00-20:00")

    /// One saved pharmacy, in an area reaching 15 km from Helsinki Central Station.
    private var snapshot: OpeningHoursSnapshot {
        OpeningHoursSnapshot(fetched: "2026-11-26", center: Fixture.origin.coordinate, radius: 15_000, places: [savedRecord])
    }

    @Test func looksUpCurrentHoursFromTheNetwork() async throws {
        let service = OpenStreetMapOpeningHours(live: { [liveRecord] _, _ in [liveRecord] }, snapshot: snapshot)

        let lookup = try await service.openingHours(near: Fixture.origin, radius: 1_000)

        #expect(lookup == OpeningHoursLookup(records: [liveRecord], source: .live))
    }

    @Test func aFailedLookupIsAnErrorEvenWhereThereAreSavedHours() async {
        let service = OpenStreetMapOpeningHours(live: { _, _ in throw TestError() }, snapshot: snapshot)

        await #expect(throws: TestError.self) {
            try await service.openingHours(near: Fixture.origin, radius: 1_000)
        }
    }

    @Test @MainActor func hasSavedHoursInsideTheAreaTheSnapshotCovers() {
        let service = OpenStreetMapOpeningHours(live: { _, _ in [] }, snapshot: snapshot)

        let saved = service.savedOpeningHours(near: Fixture.origin)

        #expect(saved == OpeningHoursLookup(records: [savedRecord], source: .snapshot(fetched: "2026-11-26")))
    }

    @Test @MainActor func hasNoSavedHoursOutsideThatArea() {
        let service = OpenStreetMapOpeningHours(live: { _, _ in [] }, snapshot: snapshot)

        #expect(service.savedOpeningHours(near: tampere) == nil)
    }

    @Test @MainActor func hasNoSavedHoursWithoutASnapshot() {
        let service = OpenStreetMapOpeningHours(live: { _, _ in [] }, snapshot: nil)

        #expect(service.savedOpeningHours(near: Fixture.origin) == nil)
    }
}

struct OpeningHoursSnapshotTests {
    @Test func theBundledSnapshotCoversHelsinkiOnly() throws {
        let snapshot = try #require(OpeningHoursSnapshot.helsinki)

        #expect(snapshot.covers(Fixture.origin))
        #expect(!snapshot.covers(tampere))
    }

    /// The bundled file is replaced when the data is refreshed, so this checks what must
    /// hold for any copy of it rather than the numbers of the current one.
    @Test func theBundledSnapshotHasPharmaciesAndTheDayItWasSaved() throws {
        let snapshot = try #require(OpeningHoursSnapshot.helsinki)

        #expect(!snapshot.places.isEmpty)
        #expect(snapshot.fetched.wholeMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil)
    }

    /// A saved Overpass answer lists every pharmacy; those without hours are left out.
    @Test func readsASnapshotFromARawOverpassAnswer() throws {
        let json = """
        {
          "osm3s": { "timestamp_osm_base": "2026-11-26T18:11:07Z" },
          "elements": [
            { "type": "node", "id": 1, "lat": 60.25, "lon": 24.75,
              "tags": { "amenity": "pharmacy", "name": "With hours", "opening_hours": "24/7" } },
            { "type": "node", "id": 2, "lat": 60.5, "lon": 24.5,
              "tags": { "amenity": "pharmacy", "name": "Without hours" } }
          ]
        }
        """

        let snapshot = try OpeningHoursSnapshot(overpassAnswer: Data(json.utf8), center: Fixture.origin.coordinate, radius: 1_000)

        #expect(snapshot.fetched == "2026-11-26")
        #expect(snapshot.places == [OpeningHoursRecord(name: "With hours", latitude: 60.25, longitude: 24.75, hours: "24/7")])
    }

    @Test func everyBundledOpeningHoursValueCanBeRead() throws {
        let snapshot = try #require(OpeningHoursSnapshot.helsinki)

        #expect(snapshot.places.filter { OpeningHours(osm: $0.hours) == nil }.isEmpty)
    }

    @Test func anOverpassAnswerThatRanOutOfTimeIsAFailure() {
        let json = #"{ "elements": [], "remark": "runtime error: Query timed out" }"#

        #expect(throws: URLError.self) {
            try Overpass.records(from: Data(json.utf8))
        }
    }
}

struct OverpassTests {
    private let query = Overpass.query(
        near: CLLocationCoordinate2D(latitude: 60.16991, longitude: 24.93842),
        radius: 1_000
    )

    @Test func asksForPharmaciesThatHaveOpeningHours() {
        #expect(query.contains(#"nwr["amenity"="pharmacy"]["opening_hours"]"#))
        #expect(query.hasPrefix("[out:json]"))
    }

    /// Three decimals is about 100 m. The radius grows by 200 m to still cover the area and
    /// to reach a record that lies just beyond the furthest pharmacy.
    @Test func sendsARoundedPositionWithAWiderRadius() {
        #expect(query.contains("(around:1200,60.170,24.938)"))
        #expect(!query.contains("60.1699"))
    }

    @Test func readsPointsAndOutlinesAndSkipsWhatItCannotUse() throws {
        let json = """
        {
          "elements": [
            { "type": "node", "id": 1, "lat": 60.25, "lon": 24.75,
              "tags": { "amenity": "pharmacy", "name": "Point Apteekki", "opening_hours": "Mo-Fr 08:00-20:00" } },
            { "type": "way", "id": 2, "center": { "lat": 60.5, "lon": 24.5 },
              "tags": { "amenity": "pharmacy", "brand": "Outline Apteekki", "opening_hours": "24/7" } },
            { "type": "node", "id": 3, "lat": 60.75, "lon": 24.25,
              "tags": { "amenity": "pharmacy", "name": "No hours" } },
            { "type": "relation", "id": 4,
              "tags": { "amenity": "pharmacy", "name": "No position", "opening_hours": "24/7" } }
          ]
        }
        """

        let records = try Overpass.records(from: Data(json.utf8))

        #expect(records == [
            OpeningHoursRecord(name: "Point Apteekki", latitude: 60.25, longitude: 24.75, hours: "Mo-Fr 08:00-20:00"),
            // No name, so the brand stands in; the outline's centre is its position.
            OpeningHoursRecord(name: "Outline Apteekki", latitude: 60.5, longitude: 24.5, hours: "24/7"),
        ])
    }

    @Test func readsAnAnswerWithoutPharmaciesAsEmpty() throws {
        #expect(try Overpass.records(from: Data(#"{ "elements": [] }"#.utf8)).isEmpty)
    }

    /// A busy server answers with an HTML error page.
    @Test func rejectsAnAnswerThatIsNotOverpassJSON() {
        #expect(throws: (any Error).self) {
            try Overpass.records(from: Data("<html><body>Too many requests</body></html>".utf8))
        }
    }
}

struct OpeningHoursMatchingTests {
    private let pharmacy = Fixture.pharmacy("Yliopiston Apteekki", metresNorth: 0)

    /// A record called `name`, `metres` north of `pharmacy`.
    private func makeRecord(_ name: String, metresNorth metres: CLLocationDistance) -> OpeningHoursRecord {
        Fixture.record(for: Fixture.pharmacy(name, metresNorth: metres), hours: "24/7")
    }

    @Test func matchesTheSameNameWithinAHundredMetres() {
        let record = makeRecord("Yliopiston Apteekki", metresNorth: 90)

        #expect([record].matched(to: [pharmacy]) == [pharmacy.id: record])
    }

    @Test func doesNotMatchTheSameNameFurtherAway() {
        let record = makeRecord("Yliopiston Apteekki", metresNorth: 110)

        #expect([record].matched(to: [pharmacy]).isEmpty)
    }

    @Test func comparesNamesWithoutCase() {
        let record = makeRecord("YLIOPISTON apteekki, Mannerheimintie", metresNorth: 90)

        #expect([record].matched(to: [pharmacy]) == [pharmacy.id: record])
    }

    /// Finnish names change their ending: "Hietalahti" and "Hietalahden" are the same place.
    @Test func matchesNamesThatDifferOnlyInTheirEnding() {
        let hietalahti = Fixture.pharmacy("Hietalahti Pharmacy", metresNorth: 0)
        let record = makeRecord("Hietalahden apteekki", metresNorth: 60)

        #expect([record].matched(to: [hietalahti]) == [hietalahti.id: record])
    }

    @Test func doesNotMatchShortWordsThatOnlyStartAlike() {
        let record = makeRecord("Ylä-Malmin apteekki", metresNorth: 60)

        #expect([record].matched(to: [pharmacy]).isEmpty)
    }

    /// Both are called "Apteekki", which says nothing about which pharmacy it is.
    @Test func doesNotMatchOnTheWordForPharmacyAlone() {
        let record = makeRecord("Kampin Apteekki", metresNorth: 60)

        #expect([record].matched(to: [pharmacy]).isEmpty)
    }

    @Test(arguments: ["Kampin Apteekki", ""])
    func matchesAnotherOrMissingNameOnlyNextDoor(name: String) {
        let nextDoor = makeRecord(name, metresNorth: 20)
        let downTheStreet = makeRecord(name, metresNorth: 40)

        #expect([nextDoor].matched(to: [pharmacy]) == [pharmacy.id: nextDoor])
        #expect([downTheStreet].matched(to: [pharmacy]).isEmpty)
    }

    @Test func prefersTheRecordWithTheSameNameToANearerOne() {
        let nearer = makeRecord("Kampin Apteekki", metresNorth: 10)
        let sameName = makeRecord("Yliopiston Apteekki", metresNorth: 80)

        #expect([nearer, sameName].matched(to: [pharmacy]) == [pharmacy.id: sameName])
    }

    /// A business next to a pharmacy must not be shown the pharmacy's hours.
    @Test func givesARecordToThePharmacyThatSharesItsName() {
        let neighbour = Fixture.pharmacy("Primex Pharmaceuticals", metresNorth: 50)
        let record = makeRecord("Yliopiston Apteekki", metresNorth: 50)

        #expect([record].matched(to: [neighbour, pharmacy]) == [pharmacy.id: record])
    }

    @Test func givesARecordToTheNearerPharmacyWhenNeitherSharesItsName() {
        let nearer = Fixture.pharmacy("Kampin Apteekki", metresNorth: 10)
        let further = Fixture.pharmacy("Töölön Apteekki", metresNorth: 20)
        let record = makeRecord("", metresNorth: 0)

        #expect([record].matched(to: [further, nearer]) == [nearer.id: record])
    }

    @Test func givesEachPharmacyItsOwnRecord() {
        let first = Fixture.pharmacy("Kampin Apteekki", metresNorth: 0)
        let second = Fixture.pharmacy("Töölön Apteekki", metresNorth: 10)
        // The nearest record to both pharmacies is the same one.
        let shared = makeRecord("", metresNorth: 4)
        let other = makeRecord("", metresNorth: 28)

        let matches = [shared, other].matched(to: [first, second])

        #expect(matches == [first.id: shared, second.id: other])
    }

    @Test func matchesNothingWhenThereAreNoRecords() {
        #expect([OpeningHoursRecord]().matched(to: [pharmacy]).isEmpty)
    }
}
