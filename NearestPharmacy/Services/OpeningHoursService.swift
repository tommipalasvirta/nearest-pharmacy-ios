import CoreLocation
import Foundation

/// A pharmacy's opening hours as OpenStreetMap records them.
struct OpeningHoursRecord: Equatable, Sendable {
    let name: String
    let latitude: CLLocationDegrees
    let longitude: CLLocationDegrees
    /// The raw `opening_hours` value, for example "Mo-Fr 08:00-20:00; Sa 10:00-16:00".
    let hours: String

    var location: CLLocation {
        CLLocation(latitude: latitude, longitude: longitude)
    }
}

struct OpeningHoursLookup: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case live
        /// The copy bundled with the app, with the day it was saved, for example "2026-11-26".
        case snapshot(fetched: String)
    }

    let records: [OpeningHoursRecord]
    let source: Source
}

/// Opening hours around a point. Apple Maps does not give them to apps, so they come from
/// a second source and are matched to the search results afterwards.
protocol OpeningHoursProviding: Sendable {
    /// Hours the app already has for the area around `location`, available at once.
    @MainActor func savedOpeningHours(near location: CLLocation) -> OpeningHoursLookup?
    /// Current hours from the network.
    func openingHours(near location: CLLocation, radius: CLLocationDistance) async throws -> OpeningHoursLookup
}

/// Opening hours from OpenStreetMap. Around Helsinki the app carries a saved copy, so hours
/// are there at once and do not depend on the network; the live Overpass API then brings
/// them up to date when it answers. The public Overpass servers are a shared, rate-limited
/// resource and are at times unreachable.
struct OpenStreetMapOpeningHours: OpeningHoursProviding {
    var live: @Sendable (CLLocation, CLLocationDistance) async throws -> [OpeningHoursRecord] = Overpass.openingHours
    var snapshot: OpeningHoursSnapshot? = .helsinki

    func savedOpeningHours(near location: CLLocation) -> OpeningHoursLookup? {
        guard let snapshot, snapshot.covers(location) else { return nil }
        return OpeningHoursLookup(records: snapshot.places, source: .snapshot(fetched: snapshot.fetched))
    }

    func openingHours(near location: CLLocation, radius: CLLocationDistance) async throws -> OpeningHoursLookup {
        OpeningHoursLookup(records: try await live(location, radius), source: .live)
    }
}

/// The public Overpass API, which answers queries over OpenStreetMap data.
enum Overpass {
    /// Public instances, tried in order.
    static let endpoints = [
        URL(string: "https://overpass-api.de/api/interpreter")!,
        URL(string: "https://overpass.private.coffee/api/interpreter")!,
    ]
    /// Short, because opening hours are an extra: the list is already on screen without them.
    static let timeout: TimeInterval = 6

    @Sendable
    static func openingHours(near location: CLLocation, radius: CLLocationDistance) async throws -> [OpeningHoursRecord] {
        let query = query(near: location.coordinate, radius: radius)
        var lastError: any Error = URLError(.cannotConnectToHost)

        for endpoint in endpoints {
            do {
                let (data, response) = try await URLSession.shared.data(for: request(to: endpoint, query: query))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                return try records(from: data)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Every pharmacy with opening hours around `center`.
    ///
    /// The centre is rounded to three decimals, about 100 m, so the exact position is not sent.
    /// The radius grows by `margin` to make up for that and to reach a record that lies
    /// beyond the furthest pharmacy but still close enough to be matched to it. `nwr` includes
    /// pharmacies mapped as building outlines, and `out center` gives those one coordinate.
    static func query(near center: CLLocationCoordinate2D, radius: CLLocationDistance) -> String {
        let around = String(format: "around:%.0f,%.3f,%.3f", radius + margin, center.latitude, center.longitude)
        return "[out:json][timeout:20];nwr[\"amenity\"=\"pharmacy\"][\"opening_hours\"](\(around));out center tags;"
    }

    /// Up to about 70 m of rounding, plus the 100 m within which a record is matched.
    static let margin: CLLocationDistance = 200

    static func records(from data: Data) throws -> [OpeningHoursRecord] {
        try response(from: data).elements.compactMap(\.record)
    }

    /// Decodes an Overpass answer. A query that ran out of time or memory still comes back
    /// as a success with no elements and a remark, which is a failure, not an empty area.
    static func response(from data: Data) throws -> Response {
        let response = try JSONDecoder().decode(Response.self, from: data)
        if response.elements.isEmpty, response.remark != nil { throw URLError(.badServerResponse) }
        return response
    }

    private static func request(to endpoint: URL, query: String) -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("NearestPharmacy-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = Data("data=\(query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")".utf8)
        return request
    }

    struct Response: Decodable {
        struct Metadata: Decodable {
            /// When the data was current, for example "2026-11-26T18:11:07Z".
            let dataTimestamp: String?

            private enum CodingKeys: String, CodingKey {
                case dataTimestamp = "timestamp_osm_base"
            }
        }

        let osm3s: Metadata?
        let remark: String?
        let elements: [Element]
    }

    struct Element: Decodable {
        struct Position: Decodable {
            let lat: Double
            let lon: Double
        }

        let lat: Double?
        let lon: Double?
        /// Set instead of `lat` and `lon` for pharmacies mapped as an outline.
        let center: Position?
        let tags: [String: String]?

        var record: OpeningHoursRecord? {
            guard let hours = tags?["opening_hours"],
                  let latitude = lat ?? center?.lat,
                  let longitude = lon ?? center?.lon
            else { return nil }
            return OpeningHoursRecord(
                name: tags?["name"] ?? tags?["brand"] ?? tags?["operator"] ?? "",
                latitude: latitude,
                longitude: longitude,
                hours: hours
            )
        }
    }
}

/// Opening hours saved from OpenStreetMap for one area and shipped inside the app.
struct OpeningHoursSnapshot: Sendable {
    /// The day the data was current, "yyyy-MM-dd".
    let fetched: String
    let center: CLLocationCoordinate2D
    /// The saved area reaches this many metres from `center`.
    let radius: CLLocationDistance
    let places: [OpeningHoursRecord]

    func covers(_ location: CLLocation) -> Bool {
        location.distance(from: CLLocation(latitude: center.latitude, longitude: center.longitude)) <= radius
    }

    /// Every pharmacy within 15 km of Helsinki Central Station.
    ///
    /// The file is an Overpass answer exactly as the server sent it, for the query
    /// `nwr["amenity"="pharmacy"](around:15000,60.1699,24.9384);out center tags;`. It goes
    /// through the same decoding as a live answer, and can be replaced by running that query
    /// again and saving the result.
    static let helsinki: OpeningHoursSnapshot? = {
        guard let url = Bundle.main.url(forResource: "HelsinkiPharmacies.overpass", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? OpeningHoursSnapshot(
            overpassAnswer: data,
            center: CLLocationCoordinate2D(latitude: 60.1699, longitude: 24.9384),
            radius: 15_000
        )
    }()
}

extension OpeningHoursSnapshot {
    /// Reads a saved Overpass answer. The day comes from the answer's own timestamp.
    init(overpassAnswer data: Data, center: CLLocationCoordinate2D, radius: CLLocationDistance) throws {
        let response = try Overpass.response(from: data)
        self.init(
            fetched: String(response.osm3s?.dataTimestamp?.prefix(10) ?? ""),
            center: center,
            radius: radius,
            places: response.elements.compactMap(\.record)
        )
    }
}

extension Collection where Element == OpeningHoursRecord {
    /// Pairs each pharmacy with the record that describes it, where one can be told with
    /// reasonable confidence.
    ///
    /// Apple Maps and OpenStreetMap place the same pharmacy some metres apart and spell its
    /// name differently, and a shopping centre can hold several pharmacies. So a record within
    /// 100 m must share a distinctive word of the name (see `shareAWord`), and one that does
    /// not has to be within 30 m. Name matches are paired first, the closest pairs before the others, and a record
    /// is used for one pharmacy only. A wrong match would show another pharmacy's hours, which
    /// is worse than showing none.
    func matched(to pharmacies: [Pharmacy]) -> [Pharmacy.ID: OpeningHoursRecord] {
        var candidates: [(pharmacy: Pharmacy, record: Int, sharesName: Bool, distance: CLLocationDistance)] = []
        for pharmacy in pharmacies {
            let words = distinctiveWords(in: pharmacy.name)
            for (index, record) in enumerated() {
                let distance = record.location.distance(from: pharmacy.location)
                let sharesName = shareAWord(words, distinctiveWords(in: record.name))
                if distance <= (sharesName ? 100 : 30) {
                    candidates.append((pharmacy, index, sharesName, distance))
                }
            }
        }
        candidates.sort { ($0.sharesName ? 0 : 1, $0.distance) < ($1.sharesName ? 0 : 1, $1.distance) }

        let records = Array(self)
        var usedRecords = Set<Int>()
        var matches: [Pharmacy.ID: OpeningHoursRecord] = [:]
        for candidate in candidates where matches[candidate.pharmacy.id] == nil && !usedRecords.contains(candidate.record) {
            matches[candidate.pharmacy.id] = records[candidate.record]
            usedRecords.insert(candidate.record)
        }
        return matches
    }
}

/// Whether two names have a word in common. Words also count as the same when their first
/// five letters agree, because Finnish names change their ending: Apple Maps has
/// "Hietalahti Pharmacy" where OpenStreetMap has "Hietalahden apteekki".
private func shareAWord(_ first: Set<String>, _ second: Set<String>) -> Bool {
    first.contains { word in
        second.contains { other in
            word == other || (word.count >= 5 && other.count >= 5 && word.prefix(5) == other.prefix(5))
        }
    }
}

/// The words of a name that tell pharmacies apart, without the word for "pharmacy" itself.
private func distinctiveWords(in name: String) -> Set<String> {
    let generic: Set<String> = ["apteekki", "apteekin", "apotek", "apoteket", "pharmacy", "pharmacie", "apotheke", "farmacia", "the"]
    let words = name.lowercased()
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { $0.count >= 3 && !generic.contains($0) }
    return Set(words)
}
