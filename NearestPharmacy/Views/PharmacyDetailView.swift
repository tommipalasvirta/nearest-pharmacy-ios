import MapKit
import SwiftUI
import UIKit

/// One pharmacy: where it is, the route to it, and the ways to act on it.
/// The route itself is drawn on the map behind the sheet.
struct PharmacyDetailView: View {
    let item: RankedPharmacy
    let viewModel: PharmacyFinderViewModel

    @Environment(\.openURL) private var openURL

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
                    if let hours = viewModel.hoursSummary(for: pharmacy) {
                        Label(hours.text, systemImage: "clock")
                            .font(.subheadline)
                            .foregroundStyle(hours.isOpen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }

            Section {
                if #available(iOS 18.0, *), let placeID = pharmacy.placeID {
                    PlaceCardButton(placeID: placeID)
                }

                Button {
                    item.openInMaps()
                } label: {
                    Label("Open in Apple Maps", systemImage: "map.fill")
                }

                Button {
                    openInGoogleMaps()
                } label: {
                    Label("Open in Google Maps", systemImage: "arrow.up.right.square.fill")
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

    /// Opens the Google Maps app when it is installed, and otherwise the same directions
    /// on the Google Maps website.
    private func openInGoogleMaps() {
        if let appURL = item.googleMapsAppURL, UIApplication.shared.canOpenURL(appURL) {
            openURL(appURL)
        } else if let webURL = item.googleMapsWebURL(from: viewModel.userLocation?.coordinate) {
            openURL(webURL)
        }
    }

    /// With the filter on, the rank counts open pharmacies only, and the text says so.
    private var rankText: LocalizedStringKey {
        switch (item.rank, viewModel.isFilteringByOpenNow) {
        case (1, false): "Closest to you"
        case (1, true): "Closest open pharmacy"
        case (_, false): "Number \(item.rank) by distance"
        case (_, true): "Number \(item.rank) by distance of those open"
        }
    }
}

/// Presents Apple's place card for the pharmacy: the same panel the Maps app shows, with
/// opening hours, photos and ratings where Apple has them.
///
/// MapKit does not give apps the opening hours as data, so this is the way to show them.
@available(iOS 18.0, *)
private struct PlaceCardButton: View {
    let placeID: String

    @State private var mapItem: MKMapItem?
    @State private var isLoading = false
    @State private var didFail = false

    var body: some View {
        Button {
            Task { await showPlaceCard() }
        } label: {
            Label("Opening hours and more", systemImage: "clock.fill")
        }
        .disabled(isLoading)
        .mapItemDetailSheet(item: $mapItem)
        .alert("Couldn't load the details", isPresented: $didFail) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check your internet connection and try again.")
        }
    }

    private func showPlaceCard() async {
        isLoading = true
        defer { isLoading = false }
        do {
            mapItem = try await Self.mapItem(for: placeID)
        } catch {
            didFail = true
        }
    }

    /// Asks Apple Maps for the full place. Runs off the main actor and hands the result
    /// over, because MapKit's request and map item types are not `Sendable`.
    private nonisolated static func mapItem(for placeID: String) async throws -> sending MKMapItem {
        guard let identifier = MKMapItem.Identifier(rawValue: placeID) else { throw MKError(.placemarkNotFound) }
        return try await MKMapItemRequest(mapItemIdentifier: identifier).mapItem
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

extension RankedPharmacy {
    /// Directions in the Google Maps app, through its own URL scheme. An empty `saddr`
    /// starts from the user's current location. The scheme is declared in Info.plist so
    /// that the app can ask whether Google Maps is installed.
    var googleMapsAppURL: URL? {
        URL(string: "comgooglemaps://?saddr=&daddr=\(pharmacy.latitude),\(pharmacy.longitude)&directionsmode=\(googleMapsTravelMode)")
    }

    /// The same directions on the Google Maps website, in Google's cross-platform Maps URLs
    /// format (commas encoded, as its documentation asks).
    ///
    /// The origin is passed explicitly: without it the website guesses the start from the
    /// network address, which can be far from where the phone actually is.
    func googleMapsWebURL(from origin: CLLocationCoordinate2D?) -> URL? {
        let start = origin.map { "&origin=\($0.latitude)%2C\($0.longitude)" } ?? ""
        return URL(string: "https://www.google.com/maps/dir/?api=1\(start)&destination=\(pharmacy.latitude)%2C\(pharmacy.longitude)&travelmode=\(googleMapsTravelMode)")
    }

    /// The same mode as the in-app route.
    private var googleMapsTravelMode: String {
        Route.mode(forStraightLineDistance: distance) == .walking ? "walking" : "driving"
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
