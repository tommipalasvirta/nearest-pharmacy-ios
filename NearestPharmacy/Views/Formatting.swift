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

    /// "About 4 min walk". The time is an estimate from the straight-line distance.
    var walkingTimeText: String {
        "About \(walkingDuration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))) walk"
    }

    /// One sentence that stands in for a whole row, so VoiceOver reads rank, name and distance together.
    var accessibilityDescription: String {
        let walk = walkingDuration.formatted(.units(allowed: [.hours, .minutes], width: .wide))
        return "Number \(rank), \(pharmacy.name), \(spokenDistanceText) away, about \(walk) on foot"
    }

    private var measuredDistance: Measurement<UnitLength> {
        Measurement(value: distance, unit: .meters)
    }

    private var walkingDuration: Duration {
        .seconds(walkingMinutes * 60)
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
