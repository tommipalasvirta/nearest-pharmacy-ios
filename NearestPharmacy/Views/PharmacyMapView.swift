import MapKit
import SwiftUI

/// The map with a numbered marker per pharmacy, and the results sheet over its lower part.
struct PharmacyMapView: View {
    let viewModel: PharmacyFinderViewModel

    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    /// Navigation path of the sheet. Its last element is the selected pharmacy, if any.
    @State private var path: [RankedPharmacy] = []
    @State private var detent: PresentationDetent = Self.restingDetent

    /// The sheet rests at this share of the screen and leaves the map usable above it.
    private static let restingFraction = 0.42
    private static let restingDetent = PresentationDetent.fraction(restingFraction)

    var body: some View {
        GeometryReader { proxy in
            Map(position: $camera, selection: selection) {
                UserAnnotation()

                ForEach(viewModel.pharmacies) { item in
                    // The monogram is the rank, so a marker and its list row carry the same number.
                    // MapKit draws it in white, so the tint stays the darker green in dark mode too.
                    Marker(item.pharmacy.name, monogram: Text(item.rank.formatted()), coordinate: item.pharmacy.coordinate)
                        .tint(Color(.markerTint))
                        .tag(item.id)
                }
            }
            .mapControls {
                MapUserLocationButton()
                MapCompass()
            }
            // Keeps markers and the camera's framing clear of the area the sheet covers.
            .safeAreaPadding(.bottom, proxy.size.height * Self.restingFraction)
        }
        .sheet(isPresented: .constant(true)) {
            PharmacySheet(viewModel: viewModel, path: $path)
                .presentationDetents([Self.restingDetent, .large], selection: $detent)
                .presentationBackgroundInteraction(.enabled(upThrough: Self.restingDetent))
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
        }
        .onChange(of: viewModel.phase, initial: true) {
            // New results replace the old ones, so an open detail screen would be stale.
            path = []
            showOverview()
        }
        .onChange(of: path) {
            if let selected = path.last {
                focus(on: selected)
            } else {
                showOverview()
            }
        }
    }

    /// Bridges map selection and sheet navigation: tapping a marker opens that pharmacy's details.
    private var selection: Binding<RankedPharmacy.ID?> {
        Binding(
            get: { path.last?.id },
            set: { id in path = viewModel.pharmacies.filter { $0.id == id } }
        )
    }

    /// Frames the user together with the nearest few pharmacies.
    private func showOverview() {
        guard let user = viewModel.userLocation?.coordinate else { return }
        let nearest = viewModel.pharmacies.prefix(5).map(\.pharmacy.coordinate)

        withAnimation {
            if nearest.isEmpty {
                camera = .region(MKCoordinateRegion(center: user, latitudinalMeters: 2_000, longitudinalMeters: 2_000))
            } else {
                camera = .rect(MKMapRect(enclosing: [user] + nearest))
            }
        }
    }

    private func focus(on item: RankedPharmacy) {
        withAnimation {
            camera = .region(MKCoordinateRegion(center: item.pharmacy.coordinate, latitudinalMeters: 700, longitudinalMeters: 700))
        }
    }
}

private extension MKMapRect {
    /// The smallest rectangle containing all coordinates, with a margin so markers are not on the edge.
    init(enclosing coordinates: [CLLocationCoordinate2D]) {
        let rect = coordinates
            .map { MKMapRect(origin: MKMapPoint($0), size: MKMapSize(width: 0, height: 0)) }
            .reduce(MKMapRect.null) { $0.union($1) }
        self = rect.insetBy(dx: -rect.width * 0.25, dy: -rect.height * 0.25)
    }
}
