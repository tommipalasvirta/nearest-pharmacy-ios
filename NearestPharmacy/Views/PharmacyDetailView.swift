import MapKit
import SwiftUI

/// One pharmacy: where it is, the route to it, and the ways to act on it.
/// The route itself is drawn on the map behind the sheet.
struct PharmacyDetailView: View {
    let item: RankedPharmacy
    let viewModel: PharmacyFinderViewModel

    private var pharmacy: Pharmacy { item.pharmacy }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rankText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(pharmacy.name)
                        .font(.title2.bold())
                    if let address = pharmacy.address {
                        Text(address)
                            .foregroundStyle(.secondary)
                    }
                    // Kept in the header so the actions below stay visible while the sheet is low.
                    travelSummary
                        .font(.subheadline)
                        .padding(.top, 6)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }

            Section {
                Button {
                    item.openInMaps()
                } label: {
                    Label("Open in Apple Maps", systemImage: "map.fill")
                }

                if let phoneNumber = pharmacy.phoneNumber, let phoneURL = pharmacy.phoneURL {
                    Link(destination: phoneURL) {
                        Label("Call \(phoneNumber)", systemImage: "phone.fill")
                    }
                }

                if let website = pharmacy.website {
                    Link(destination: website) {
                        Label(website.host() ?? "Website", systemImage: "safari.fill")
                    }
                    .accessibilityLabel("Website, \(website.host() ?? "")")
                }
            }

            directions
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The planned route's time and length once it is known; until then the straight-line estimate.
    @ViewBuilder
    private var travelSummary: some View {
        if case .ready(let route) = viewModel.routePhase {
            Label(route.summaryText, systemImage: route.symbolName)
                .accessibilityLabel(route.spokenSummaryText)
        } else {
            Label("\(item.distanceText) away · \(item.walkingTimeText)", systemImage: "figure.walk")
                .accessibilityLabel("\(item.spokenDistanceText) away, \(item.walkingTimeText)")
        }
    }

    @ViewBuilder
    private var directions: some View {
        switch viewModel.routePhase {
        case .idle:
            EmptyView()
        case .loading:
            Section("Directions") {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Finding a route…")
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        case .ready(let route):
            Section("Directions") {
                ForEach(route.steps) { step in
                    RouteStepRow(step: step)
                }
            }
        case .unavailable:
            Section("Directions") {
                Label("Couldn't find a route. Check your connection, or open the pharmacy in Apple Maps.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var rankText: LocalizedStringKey {
        item.rank == 1 ? "Closest to you" : "Number \(item.rank) by distance"
    }
}

private struct RouteStepRow: View {
    let step: Route.Step

    var body: some View {
        AdaptiveStack(spacing: 12) {
            Text(step.instruction)
                .frame(maxWidth: .infinity, alignment: .leading)
            // The last step is the arrival and has no length.
            if step.distance > 0 {
                Text(Route.distanceText(step.distance))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            step.distance > 0
                ? "\(step.instruction), \(Route.distanceText(step.distance, width: .wide))"
                : step.instruction
        )
    }
}

extension RankedPharmacy {
    /// Hands the pharmacy to Apple Maps for navigation, in the same mode as the in-app route.
    @MainActor
    func openInMaps() {
        let destination = MKMapItem(placemark: MKPlacemark(coordinate: pharmacy.coordinate))
        destination.name = pharmacy.name

        let mode = Route.mode(forStraightLineDistance: distance) == .walking
            ? MKLaunchOptionsDirectionsModeWalking
            : MKLaunchOptionsDirectionsModeDriving
        destination.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: mode])
    }
}

extension Pharmacy {
    /// A `tel:` link, keeping only the characters a dialler understands.
    var phoneURL: URL? {
        guard let phoneNumber else { return nil }
        let dialable = phoneNumber.filter { $0.isASCII && ($0.isNumber || $0 == "+") }
        return dialable.isEmpty ? nil : URL(string: "tel:\(dialable)")
    }
}

#if DEBUG
#Preview {
    let viewModel = PharmacyFinderViewModel.preview()
    let item = Pharmacy.samples.ranked(from: .helsinki)[0]

    NavigationStack {
        PharmacyDetailView(item: item, viewModel: viewModel)
    }
    .task {
        await viewModel.start()
        await viewModel.loadRoute(to: item)
    }
}
#endif
