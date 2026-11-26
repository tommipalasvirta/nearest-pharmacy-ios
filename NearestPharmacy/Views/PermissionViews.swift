import SwiftUI
import UIKit

/// Shown before the system prompt, so the user knows why location is needed when iOS asks.
struct PermissionPrimerView: View {
    let onContinue: () -> Void

    var body: some View {
        // Centred when it fits; scrolls at the largest text sizes.
        GeometryReader { proxy in
            ScrollView {
                explanation
                    .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                Button(action: onContinue) {
                    Text("Use my location")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color(.onAccent))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Text("iOS will ask you to confirm.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            // Opaque, so text scrolling underneath at large sizes does not show through.
            .background(.background)
        }
    }

    private var explanation: some View {
        VStack(spacing: 20) {
            PharmacyMark()

            Text("Find the nearest pharmacy")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text("Share your location to see the pharmacies around you, closest first. It is used to search Apple Maps, and an approximate position to look up opening hours from OpenStreetMap. It is never stored.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

/// Location is off for this app. The app cannot ask again, so it points to Settings.
struct LocationBlockedView: View {
    enum Reason {
        /// The user declined, or location services are switched off.
        case denied
        /// Blocked by Screen Time or a management profile; the user may be unable to change it.
        case restricted
    }

    let reason: Reason

    @Environment(\.openURL) private var openURL

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "location.slash")
        } description: {
            Text(message)
        } actions: {
            Button {
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    openURL(settings)
                }
            } label: {
                Text("Open Settings")
                    .foregroundStyle(Color(.onAccent))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var title: LocalizedStringKey {
        switch reason {
        case .denied: "Location access is off"
        case .restricted: "Location access is restricted"
        }
    }

    private var message: LocalizedStringKey {
        switch reason {
        case .denied:
            "Nearest pharmacy needs your location to find pharmacies around you. Allow it in Settings, under Location."
        case .restricted:
            "Location is restricted on this device, for example by Screen Time or a management profile. If you can, allow it in Settings."
        }
    }
}

/// The app's mark: a green pharmacy cross, as on the app icon and the web app.
struct PharmacyMark: View {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 88

    var body: some View {
        Image(systemName: "cross.fill")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(Color.accentColor)
            .frame(width: size, height: size)
            .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: size * 0.26))
            .accessibilityHidden(true)
    }
}

#Preview("Primer") {
    PermissionPrimerView {}
}

#Preview("Denied") {
    LocationBlockedView(reason: .denied)
}

#Preview("Restricted") {
    LocationBlockedView(reason: .restricted)
}
