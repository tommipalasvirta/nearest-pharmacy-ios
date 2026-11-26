import SwiftUI

/// The sheet over the map. It shows progress, the ranked list, or what went wrong.
struct PharmacySheet: View {
    let viewModel: PharmacyFinderViewModel
    @Binding var path: [RankedPharmacy]

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Nearest pharmacy")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Refresh", systemImage: "arrow.clockwise") {
                            Task { await viewModel.refresh() }
                        }
                        .disabled(viewModel.isWorking)
                    }
                }
                .navigationDestination(for: RankedPharmacy.self) { item in
                    PharmacyDetailView(item: item, viewModel: viewModel)
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .locating:
            ProgressStatus(text: "Finding your location…")
        case .searching:
            ProgressStatus(text: "Looking for pharmacies nearby…")
        case .loaded(let pharmacies):
            PharmacyList(pharmacies: pharmacies)
        case .empty:
            Problem(
                title: "No pharmacies nearby",
                symbol: "cross.case",
                message: "Apple Maps has no pharmacies within 50 km of your location.",
                actionTitle: "Search again",
                action: retry
            )
        case .failed(.locationUnavailable):
            Problem(
                title: "Couldn't find your location",
                symbol: "location.slash",
                message: "Check that Location Services are on, then try again. In the Simulator, choose a location under Features > Location.",
                actionTitle: "Try again",
                action: retry
            )
        case .failed(.searchFailed):
            Problem(
                title: "Couldn't load pharmacies",
                symbol: "wifi.exclamationmark",
                message: "The search didn't go through. Check your internet connection and try again.",
                actionTitle: "Try again",
                action: retry
            )
        case .needsPermission, .permissionDenied, .permissionRestricted:
            // RootView replaces the map, and this sheet with it, in these phases.
            EmptyView()
        }
    }

    private func retry() {
        Task { await viewModel.refresh() }
    }
}

private struct ProgressStatus: View {
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text(text)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Read as one element, so VoiceOver announces what the app is waiting for.
        .accessibilityElement(children: .combine)
    }
}

/// An empty or failed state: what happened, and the one thing to do about it.
private struct Problem: View {
    let title: LocalizedStringKey
    let symbol: String
    let message: LocalizedStringKey
    let actionTitle: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        ScrollView {
            ContentUnavailableView {
                Label(title, systemImage: symbol)
            } description: {
                Text(message)
            } actions: {
                Button(action: action) {
                    Text(actionTitle)
                        .foregroundStyle(Color(.onAccent))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
