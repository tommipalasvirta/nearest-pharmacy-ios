import CoreLocation
import Foundation

// The links a pharmacy's detail screen opens: Google Maps directions and a phone call.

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
