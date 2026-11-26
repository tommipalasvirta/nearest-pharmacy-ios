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
