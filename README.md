# Nearest pharmacy (iOS)

A SwiftUI app that finds the pharmacy closest to you. It asks for your location, searches
Apple Maps, and shows the pharmacies around you ranked by distance: numbered markers on a
map, and a list in a sheet with the nearest one on top. Open a pharmacy to see the walking
route to it on the map, with step-by-step directions.

The web version is in [nearest-pharmacy-web](https://github.com/tommipalasvirta/nearest-pharmacy-web).

| Ranked results | Details | Dark mode |
| --- | --- | --- |
| ![Map of central Helsinki with numbered pharmacy markers above a list that starts with the nearest pharmacy](docs/screenshot-light.png) | ![A walking route drawn on the map to a selected pharmacy, with its travel time and distance](docs/screenshot-detail.png) | ![The results screen in dark mode](docs/screenshot-dark.png) |

## Run it

The app targets iOS 17 and has no packages, accounts or API keys. It was built with Xcode
26.3 and tested on the iOS 26.3 and iOS 18.6 simulators. The project format and Swift 6
language mode need Xcode 16 at minimum; Xcode versions older than 26.3 are untested.

```sh
git clone https://github.com/tommipalasvirta/nearest-pharmacy-ios.git
cd nearest-pharmacy-ios
open NearestPharmacy.xcodeproj
```

1. Choose the **NearestPharmacy** scheme and any iPhone simulator.
2. Press **Run** (⌘R).
3. Give the simulator a location (see below).
4. In the app, tap **Use my location**, then **Allow While Using App**.

### Set a simulated location

A simulator has no position of its own. Pick one of:

- In the Simulator menu: **Features > Location > Custom Location…**, then enter latitude
  `60.1699` and longitude `24.9384` (Helsinki Central Station).
- From a terminal: `xcrun simctl location booted set 60.1699,24.9384`

The shared scheme also names `Helsinki.gpx` as its default location (Edit Scheme > Run >
Options), so a run started from Xcode should already be in Helsinki.

If the app says "Couldn't find your location", no location is set. Set one and tap
**Try again**.

To run on a device, select your team under Signing & Capabilities first.

### Run the tests

Press ⌘U in Xcode, or:

```sh
xcodebuild test -project NearestPharmacy.xcodeproj -scheme NearestPharmacy \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Use the name of a simulator you have installed (`xcrun simctl list devices available`).

## How it works

1. **Where you are.** `CLLocationManager` with when-in-use permission, wrapped in
   `LocationService`. The app asks for a single position fix each time it searches.
2. **What is nearby.** Apple Maps, through MapKit (details under [Data source](#data-source)).
   The search radius starts at 1.5 km and widens to 5, 15 and 50 km until there are at
   least five results, the same steps the web app uses.
3. **Ranking.** `CLLocation.distance(from:)` from your position, nearest first. The rank is
   the number on the map marker and in the list.

4. **Directions.** Selecting a marker or a row opens that pharmacy and plans a route with
   `MKDirections`: on foot up to 3 km, by car beyond that. The route is drawn on the map,
   and the detail shows its real travel time, its length and the steps.

The nearest pharmacy is shown first with its distance and a rough walking time. A pharmacy's
detail also has **Open in Apple Maps**, **Open in Google Maps**, a call link and its website.

**Opening hours and more** (iOS 18 and later) presents Apple's own place card for the
pharmacy, the panel the Maps app shows, with today's hours and whether it is open now.
**Open in Google Maps** opens the Google Maps app through its `comgooglemaps://` scheme when
the app is installed. When it is not, as in the Simulator, the same directions open on the
Google Maps website, starting from the phone's position.

### States

Every state has its own screen, all driven by one enum in `PharmacyFinderViewModel`.

| State | What you see | How to get there |
| --- | --- | --- |
| Permission not asked | An explanation and a **Use my location** button | First launch |
| Permission denied | "Location access is off" with a link to Settings | Tap **Don't Allow** |
| Permission restricted | The same, worded for a managed device | Screen Time or a management profile |
| Locating, searching | A spinner in the sheet | Briefly on every search |
| Results | The ranked list and markers | A location with pharmacies in range |
| No results | "No pharmacies nearby" with **Search again** | A location more than 50 km from any pharmacy |
| Location or search failed | What went wrong with **Try again** | No simulated location, or no network |

Some of these are awkward to reproduce, so debug builds accept a launch argument that
shows a state with sample data. In Xcode: Edit Scheme > Run > Arguments, then add for
example `-demoState searchFailed`. The names are `needsPermission`, `denied`, `restricted`,
`locating`, `searching`, `results`, `empty`, `locationFailed` and `searchFailed`.

## Data source

Pharmacies come from **Apple Maps through MapKit**. It needs no key or account, adds no
dependency, returns a phone number and website for most places, and hands off to Apple
Maps for directions.

One MapKit request was not enough, so the app runs two and merges them:

- `MKLocalPointsOfInterestRequest` filtered to the pharmacy category returns the places
  closest to you, but only reaches 2 km.
- `MKLocalSearch` with a text query reaches much further, but returned no more than 25
  places, in relevance order. Around Times Square it left out a pharmacy 72 m away that the
  category request found.

Apple Maps also lets any business list itself as a pharmacy. In central Helsinki, London
and New York the category included listings that plainly were not pharmacies. Almost none
of those had a phone number, while nearly every real pharmacy did, so the app drops results
without one. It is a heuristic, and its limits are listed below.

The search and the directions each sit behind a protocol (`PharmacySearching`,
`RouteProviding`), so another source could replace MapKit without changes to the view model
or the UI. The web app uses OpenStreetMap, which
is stricter about what counts as a pharmacy and has opening hours.

## Tradeoffs

- **System components over custom ones.** The map uses MapKit markers with the rank as
  their monogram, the list is a standard sheet with detents, and empty states use
  `ContentUnavailableView`. This gives Dynamic Type, VoiceOver, dark mode and the iOS 26
  look for free, at the cost of less control over the marker design.
- **One position fix per search, not live tracking.** It is simpler and uses less battery.
  The refresh button searches again from where you are now.
- **Ranked by straight-line distance.** Ranking by walking route would need a directions
  request per pharmacy. The list's walking time is an estimate at 4.8 km/h and reads as
  "about"; the real route is planned only for the pharmacy you open.
- **A route preview, not navigation.** The app shows the route and its steps but does not
  follow you along it. Apple Maps and Google Maps are one tap away for that.
- **Swift 6 language mode.** Strict concurrency checking is on; the services and the view
  model are main-actor types and the model values are `Sendable`.
- **A minimal Info.plist.** The location usage description is the build setting
  `INFOPLIST_KEY_NSLocationWhenInUseUsageDescription`, and Xcode generates the plist. The
  `Info.plist` file only adds `LSApplicationQueriesSchemes`, which lets the app ask whether
  Google Maps is installed and has no build-setting equivalent.

## Known limitations

- A few businesses that are not dispensing pharmacies but have a phone number still appear,
  such as a pharmaceutical company's office. A real pharmacy listed without a phone number
  is left out.
- No opening hours. MapKit does not provide them.
- Results stop at 50 km and at what the two searches return.
- **No "open now" filter.** MapKit gives apps a place's name, address, phone number and
  website, but not its opening hours; Apple only shows them inside its place card. Filtering
  by them would need a second data source such as OpenStreetMap. On iOS 17 the place card
  is not available, so the hours button is hidden there.
- The call link does nothing in the Simulator, which has no Phone app.
- Google Maps cannot be installed in the Simulator, so there **Open in Google Maps** opens
  the website. Google's page then offers to open or install its app, which fails in the
  Simulator ("Safari cannot open the page"); choose **Stay on web** to see the route. The
  app path was tested with a stand-in app that registers the same URL scheme, not with
  Google Maps itself.
- If a route cannot be planned, for example offline, the detail says so and the map shows
  no line.
- iPhone only, portrait only, English only.
- The MapKit calls themselves are not unit tested, since they need the network. The
  filtering of their results is.

## Project layout

```
NearestPharmacy/
  NearestPharmacyApp.swift        App entry point
  Models/Pharmacy.swift           Pharmacy, RankedPharmacy and the ranking
  Models/Route.swift              A planned route: path, steps, time and length
  Services/LocationService.swift  CLLocationManager as an observable async service
  Services/PharmacySearch.swift   The search protocol and the MapKit implementation
  Services/RouteProvider.swift    The route protocol and the MKDirections implementation
  ViewModels/                     PharmacyFinderViewModel: the state machine
  Views/                          Map, sheet, list, detail and permission screens
NearestPharmacyTests/             Swift Testing tests with mock services
Helsinki.gpx                      Simulated location for the scheme
Info.plist                        The one key that build settings cannot express
```

## License

[MIT](LICENSE)
