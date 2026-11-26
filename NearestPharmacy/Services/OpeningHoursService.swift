import CoreLocation
import Foundation

/// A pharmacy's opening hours as OpenStreetMap records them.
struct OpeningHoursRecord: Equatable, Sendable, Decodable {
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

/// Looks up opening hours around a point. Apple Maps does not give them to apps, so they
/// come from a second source and are matched to the search results afterwards.
protocol OpeningHoursProviding: Sendable {
    func openingHours(near location: CLLocation, radius: CLLocationDistance) async throws -> OpeningHoursLookup
}

/// Opening hours from OpenStreetMap: the live Overpass API first, and the bundled Helsinki
/// snapshot when that fails. The public Overpass servers are a shared, rate-limited resource
/// and are at times unreachable; the snapshot keeps the feature working around Helsinki.
struct OpenStreetMapOpeningHours: OpeningHoursProviding {
    var live: @Sendable (CLLocation, CLLocationDistance) async throws -> [OpeningHoursRecord] = Overpass.openingHours
    var snapshot: OpeningHoursSnapshot? = .helsinki

    func openingHours(near location: CLLocation, radius: CLLocationDistance) async throws -> OpeningHoursLookup {
        do {
            return OpeningHoursLookup(records: try await live(location, radius), source: .live)
        } catch {
            guard let snapshot, snapshot.covers(location) else { throw error }
            return OpeningHoursLookup(records: snapshot.places, source: .snapshot(fetched: snapshot.fetched))
        }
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
    /// The centre is rounded to three decimals, about 100 m, so the exact position is not sent;
    /// the radius grows by the same margin to still cover the area. `nwr` includes pharmacies
    /// mapped as building outlines, and `out center` gives those a single coordinate.
    static func query(near center: CLLocationCoordinate2D, radius: CLLocationDistance) -> String {
        let around = String(format: "around:%.0f,%.3f,%.3f", radius + 150, center.latitude, center.longitude)
        return "[out:json][timeout:20];nwr[\"amenity\"=\"pharmacy\"][\"opening_hours\"](\(around));out center tags;"
    }

    static func records(from data: Data) throws -> [OpeningHoursRecord] {
        try JSONDecoder().decode(Response.self, from: data).elements.compactMap(\.record)
    }

    private static func request(to endpoint: URL, query: String) -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("NearestPharmacy-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = Data("data=\(query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")".utf8)
        return request
    }

    private struct Response: Decodable {
        let elements: [Element]
    }

    private struct Element: Decodable {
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
struct OpeningHoursSnapshot: Decodable, Sendable {
    struct Center: Decodable, Sendable {
        let latitude: CLLocationDegrees
        let longitude: CLLocationDegrees
    }

    /// The day the data was saved, "yyyy-MM-dd".
    let fetched: String
    let center: Center
    /// The saved area reaches this many metres from `center`.
    let radius: CLLocationDistance
    let places: [OpeningHoursRecord]

    func covers(_ location: CLLocation) -> Bool {
        location.distance(from: CLLocation(latitude: center.latitude, longitude: center.longitude)) <= radius
    }

    /// Pharmacies within 15 km of central Helsinki.
    static let helsinki: OpeningHoursSnapshot? = {
        guard let url = Bundle.main.url(forResource: "HelsinkiOpeningHours", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(OpeningHoursSnapshot.self, from: data)
    }()
}

extension Collection where Element == OpeningHoursRecord {
    /// Pairs each pharmacy with the record that describes it, where one can be told with
    /// reasonable confidence.
    ///
    /// Apple Maps and OpenStreetMap place the same pharmacy some metres apart and spell its
    /// name differently, and a shopping centre can hold several pharmacies. So a record within
    /// 100 m must share a distinctive word of the name, and one that does not has to be within
    /// 30 m. Name matches are paired first, the closest pairs before the others, and a record
    /// is used for one pharmacy only. A wrong match would show another pharmacy's hours, which
    /// is worse than showing none.
    func matched(to pharmacies: [Pharmacy]) -> [Pharmacy.ID: OpeningHoursRecord] {
        var candidates: [(pharmacy: Pharmacy, record: Int, sharesName: Bool, distance: CLLocationDistance)] = []
        for pharmacy in pharmacies {
            let words = distinctiveWords(in: pharmacy.name)
            for (index, record) in enumerated() {
                let distance = record.location.distance(from: pharmacy.location)
                let sharesName = !words.isDisjoint(with: distinctiveWords(in: record.name))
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

/// The words of a name that tell pharmacies apart, without the word for "pharmacy" itself.
private func distinctiveWords(in name: String) -> Set<String> {
    let generic: Set<String> = ["apteekki", "apteekin", "apotek", "apoteket", "pharmacy", "pharmacie", "apotheke", "farmacia", "the"]
    let words = name.lowercased()
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { $0.count >= 3 && !generic.contains($0) }
    return Set(words)
}
