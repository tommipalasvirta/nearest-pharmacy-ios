import SwiftUI

@main
struct NearestPharmacyApp: App {
    @State private var viewModel = makeViewModel()

    var body: some Scene {
        WindowGroup {
            RootView(viewModel: viewModel)
        }
    }

    private static func makeViewModel() -> PharmacyFinderViewModel {
        #if DEBUG
        // `-demoState empty` and friends: see PharmacyFinderViewModel.demo(named:).
        if let name = UserDefaults.standard.string(forKey: "demoState"),
           let demo = PharmacyFinderViewModel.demo(named: name) {
            return demo
        }
        #endif
        return PharmacyFinderViewModel(
            location: LocationService(),
            search: MapKitPharmacySearch(),
            routes: MapKitRouteProvider(), hours: OpenStreetMapOpeningHours()
        )
    }
}
