import SwiftUI

/// The distance-sorted list: the nearest pharmacy as a prominent card, the rest as rows.
/// With the "open now" filter on, it holds only the pharmacies that are open.
struct PharmacyList: View {
    let viewModel: PharmacyFinderViewModel

    var body: some View {
        let pharmacies = viewModel.visiblePharmacies
        let isFiltering = viewModel.isFilteringByOpenNow

        List {
            if let nearest = pharmacies.first {
                Section(isFiltering ? "Closest open pharmacy" : "Closest to you") {
                    NavigationLink(value: nearest) {
                        NearestPharmacyCard(item: nearest, hours: viewModel.hoursSummary(for: nearest.pharmacy))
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
                Section(isFiltering ? "Also open" : "Also nearby") {
                    ForEach(others) { item in
                        NavigationLink(value: item) {
                            PharmacyRow(item: item, hours: viewModel.hoursSummary(for: item.pharmacy))
                        }
                    }
                }
            }

            Section {
            } footer: {
                OpeningHoursFootnote(viewModel: viewModel)
            }
        }
        .listStyle(.insetGrouped)
    }
}

/// Where the opening hours come from, and what the filter leaves out.
private struct OpeningHoursFootnote: View {
    let viewModel: PharmacyFinderViewModel

    var body: some View {
        switch viewModel.hoursPhase {
        case .idle:
            EmptyView()
        case .loading:
            Text("Loading opening hours…")
        case .unavailable:
            Text("Opening hours are not available for these pharmacies right now, so they can't be filtered by them.")
        case .loaded(let source):
            VStack(alignment: .leading, spacing: 6) {
                if viewModel.isFilteringByOpenNow, viewModel.unknownHoursCount > 0 {
                    Text("^[\(viewModel.unknownHoursCount) pharmacy](inflect: true) with unknown opening hours not shown.")
                }
                if case .snapshot(let fetched) = source {
                    Text("These opening hours are from a copy saved with the app on \(Self.displayDate(fetched)).")
                }
                Text("Opening hours © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors. They can be out of date and do not cover public holidays.")
            }
        }
    }

    /// "2026-11-26" as "26 Nov 2026", or unchanged if it is not a date.
    private static func displayDate(_ day: String) -> String {
        guard let date = try? Date(day, strategy: .iso8601.year().month().day()) else { return day }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt))
    }
}

/// The nearest pharmacy, with its distance and walking time given the most weight.
struct NearestPharmacyCard: View {
    let item: RankedPharmacy
    var hours: HoursSummary?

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
                    if let hours {
                        HoursText(hours: hours)
                    }
                }
            }

            AdaptiveStack(spacing: 12) {
                Text(item.distanceText)
                    .font(.title.bold())
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                if let walkingTime = item.walkingTimeText {
                    Label(walkingTime, systemImage: "figure.walk")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityDescription(hours: hours))
    }
}

struct PharmacyRow: View {
    let item: RankedPharmacy
    var hours: HoursSummary?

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
                if let hours {
                    HoursText(hours: hours)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(item.distanceText)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityDescription(hours: hours))
    }
}

/// "Open until 21:00" in the accent colour, "Closed, opens 08:00" in grey. The words carry
/// the meaning; the colour only helps to scan the list.
struct HoursText: View {
    let hours: HoursSummary

    var body: some View {
        Text(hours.text)
            .font(.subheadline)
            .foregroundStyle(hours.isOpen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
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
        PharmacyList(viewModel: .preview())
    }
}
#endif
