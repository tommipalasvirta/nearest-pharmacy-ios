import MapKit
import SwiftUI

/// One pharmacy: where it is, how far, and the ways to act on it.
struct PharmacyDetailView: View {
    let item: RankedPharmacy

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
                    Label("\(item.distanceText) away · \(item.walkingTimeText)", systemImage: "figure.walk")
                        .font(.subheadline)
                        .padding(.top, 6)
                        .accessibilityLabel("\(item.spokenDistanceText) away, \(item.walkingTimeText)")
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }

            Section {
                Button {
                    item.openDirections()
                } label: {
                    Label("Directions in Apple Maps", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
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
            } footer: {
                if pharmacy.phoneNumber == nil, pharmacy.website == nil {
                    Text("Apple Maps has no phone number or website for this pharmacy.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var rankText: LocalizedStringKey {
        item.rank == 1 ? "Closest to you" : "Number \(item.rank) by distance"
    }
}

extension RankedPharmacy {
    /// Opens Apple Maps with directions: on foot when it is walkable, otherwise Maps' default mode.
    @MainActor
    func openDirections() {
        let destination = MKMapItem(placemark: MKPlacemark(coordinate: pharmacy.coordinate))
        destination.name = pharmacy.name

        let mode = distance <= 3_000 ? MKLaunchOptionsDirectionsModeWalking : MKLaunchOptionsDirectionsModeDefault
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
    NavigationStack {
        PharmacyDetailView(item: Pharmacy.samples.ranked(from: .helsinki)[0])
    }
}
#endif
