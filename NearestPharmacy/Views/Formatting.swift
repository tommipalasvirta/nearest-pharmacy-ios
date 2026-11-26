import CoreLocation
import Foundation

extension RankedPharmacy {
    /// "350 m" or "1.2 km", in the units of the user's region.
    var distanceText: String {
        measuredDistance.formatted(.measurement(width: .abbreviated, usage: .road))
    }

    /// The distance with the unit spelled out, for VoiceOver.
    var spokenDistanceText: String {
        measuredDistance.formatted(.measurement(width: .wide, usage: .road))
    }

    /// "About 4 min walk", estimated from the straight-line distance. `nil` beyond walking
    /// distance, where the route is planned by car and a walking time would mislead.
    var walkingTimeText: String? {
        guard isWithinWalkingDistance else { return nil }
        return "About \(walkingDuration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))) walk"
    }

    /// One sentence that stands in for a whole row, so VoiceOver reads rank, name and distance together.
    var accessibilityDescription: String {
        var parts = ["Number \(rank)", pharmacy.name, "\(spokenDistanceText) away"]
        if isWithinWalkingDistance {
            parts.append("about \(walkingDuration.formatted(.units(allowed: [.hours, .minutes], width: .wide))) on foot")
        }
        return parts.joined(separator: ", ")
    }

    private var isWithinWalkingDistance: Bool {
        Route.mode(forStraightLineDistance: distance) == .walking
    }

    /// The row's description with the open state added when it is known.
    func accessibilityDescription(hours: HoursSummary?) -> String {
        [accessibilityDescription, hours?.text].compactMap { $0 }.joined(separator: ", ")
    }

    private var measuredDistance: Measurement<UnitLength> {
        Measurement(value: distance, unit: .meters)
    }

    private var walkingDuration: Duration {
        .seconds(walkingMinutes * 60)
    }
}

/// A pharmacy's open state as one line of text.
struct HoursSummary: Equatable {
    let isOpen: Bool
    /// "Open until 21:00", "Closed, opens tomorrow 08:00", "Open 24 hours".
    let text: String
}

extension OpenStatus {
    /// The wording matches the web app, so both read the same.
    func summary(at now: Date, in timeZone: TimeZone) -> HoursSummary {
        switch self {
        case .open(until: nil):
            HoursSummary(isOpen: true, text: "Open 24 hours")
        case .open(until: let closes?):
            HoursSummary(isOpen: true, text: "Open until \(Self.dayAndTime(closes, from: now, in: timeZone, midnight: "midnight"))")
        case .closed(opens: nil):
            HoursSummary(isOpen: false, text: "Closed")
        case .closed(opens: let opens?):
            HoursSummary(isOpen: false, text: "Closed, opens \(Self.dayAndTime(opens, from: now, in: timeZone, midnight: "at midnight"))")
        }
    }

    /// "21:00" today, "tomorrow 08:00", "Mon 08:00" further ahead; in the pharmacy's time zone.
    private static func dayAndTime(_ date: Date, from now: Date, in timeZone: TimeZone, midnight: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.startOfDay(for: date)
        let daysAhead = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day ?? 0
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))

        switch daysAhead {
        case ...0: return time
        case 1 where date == day: return midnight
        case 1: return "tomorrow \(time)"
        default: return "\(date.formatted(Date.FormatStyle(timeZone: timeZone).weekday(.abbreviated))) \(time)"
        }
    }
}

extension PharmacyFinderViewModel {
    /// The open state of `pharmacy` as text, or `nil` when its hours are not known.
    func hoursSummary(for pharmacy: Pharmacy) -> HoursSummary? {
        openStatus(for: pharmacy)?.summary(at: now, in: timeZone(for: pharmacy))
    }
}

extension Route {
    /// "6 min walk · 450 m", from the planned route rather than an estimate.
    var summaryText: String {
        "\(travelTimeText(width: .abbreviated)) \(modeText) · \(Self.distanceText(distance))"
    }

    var spokenSummaryText: String {
        "\(travelTimeText(width: .wide)) \(modeText), \(Self.distanceText(distance, width: .wide))"
    }

    var symbolName: String {
        mode == .walking ? "figure.walk" : "car.fill"
    }

    static func distanceText(_ distance: CLLocationDistance, width: Measurement<UnitLength>.FormatStyle.UnitWidth = .abbreviated) -> String {
        Measurement(value: distance, unit: UnitLength.meters).formatted(.measurement(width: width, usage: .road))
    }

    private var modeText: String {
        mode == .walking ? "walk" : "drive"
    }

    private func travelTimeText(width: Duration.UnitsFormatStyle.UnitWidth) -> String {
        // Rounded up, so a short route is "1 min" rather than "0 min".
        let minutes = max(1, Int((travelTime / 60).rounded(.up)))
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: width))
    }
}
