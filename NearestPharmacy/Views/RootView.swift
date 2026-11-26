import SwiftUI

/// Chooses the screen for the current phase: the permission screens, or the map with its sheet.
struct RootView: View {
    let viewModel: PharmacyFinderViewModel

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch viewModel.phase {
            case .needsPermission:
                PermissionPrimerView {
                    Task { await viewModel.requestPermission() }
                }
            case .permissionDenied:
                LocationBlockedView(reason: .denied)
            case .permissionRestricted:
                LocationBlockedView(reason: .restricted)
            case .locating, .searching, .loaded, .empty, .failed:
                PharmacyMapView(viewModel: viewModel)
            }
        }
        .task {
            await viewModel.start()
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Coming back from Settings is the moment a changed permission takes effect.
            guard newPhase == .active else { return }
            Task { await viewModel.authorizationMayHaveChanged() }
        }
    }
}

#if DEBUG
#Preview("Results") {
    RootView(viewModel: .preview())
}

#Preview("No results") {
    RootView(viewModel: .preview(search: PreviewSearch(behaviour: .finds([]))))
}

#Preview("Search failed") {
    RootView(viewModel: .preview(search: PreviewSearch(behaviour: .fails)))
}

#Preview("Permission needed") {
    RootView(viewModel: .preview(location: PreviewLocation(authorization: .notDetermined)))
}

#Preview("Permission denied") {
    RootView(viewModel: .preview(location: PreviewLocation(authorization: .denied)))
}
#endif
