import SwiftUI

/// The distance-sorted list: the nearest pharmacy as a prominent card, the rest as rows.
struct PharmacyList: View {
    let pharmacies: [RankedPharmacy]

    var body: some View {
        List {
            if let nearest = pharmacies.first {
                Section("Closest to you") {
                    NavigationLink(value: nearest) {
                        NearestPharmacyCard(item: nearest)
                    }
                    // Opening a pharmacy plans its route, so this is the same destination as the card.
                    NavigationLink(value: nearest) {
                        Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }

            let others = pharmacies.dropFirst()
            if !others.isEmpty {
                Section("Also nearby") {
                    ForEach(others) { item in
                        NavigationLink(value: item) {
                            PharmacyRow(item: item)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

/// The nearest pharmacy, with its distance and walking time given the most weight.
struct NearestPharmacyCard: View {
    let item: RankedPharmacy

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack(spacing: 12) {
                RankBadge(rank: item.rank)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.pharmacy.name)
                        .font(.title3.weight(.semibold))
                    if let address = item.pharmacy.address {
                        Text(address)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            AdaptiveStack(spacing: 12) {
                Text(item.distanceText)
                    .font(.title.bold())
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                Label(item.walkingTimeText, systemImage: "figure.walk")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityDescription)
    }
}

struct PharmacyRow: View {
    let item: RankedPharmacy

    var body: some View {
        AdaptiveStack(spacing: 12) {
            RankBadge(rank: item.rank)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.pharmacy.name)
                    .font(.body.weight(.medium))
                if let address = item.pharmacy.address {
                    Text(address)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(item.distanceText)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityDescription)
    }
}

/// Side by side at standard text sizes, stacked at accessibility sizes, where columns
/// would become too narrow to read.
struct AdaptiveStack<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing.map { $0 / 2 }))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: spacing))
        layout { content }
    }
}

/// The pharmacy's place in the ranking, matching the number on its map marker.
struct RankBadge: View {
    let rank: Int

    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 26

    var body: some View {
        Text(rank.formatted())
            .font(.footnote.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(Color(.onAccent))
            .frame(minWidth: size, minHeight: size)
            .background(Color.accentColor, in: .circle)
            .accessibilityHidden(true)
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        PharmacyList(pharmacies: Pharmacy.samples.ranked(from: .helsinki))
    }
}
#endif
