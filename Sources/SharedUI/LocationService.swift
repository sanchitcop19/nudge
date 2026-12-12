import Foundation

/// Shared result type (the editor references it on both platforms; only
/// iOS fills it from MapKit).
public struct PlaceResult: Identifiable, Equatable {
    public var id: UUID = UUID()
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public init(name: String, latitude: Double, longitude: Double) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }
}

#if os(iOS)
import CoreLocation
import MapKit

/// iOS-only place search (MapKit local search) and When-In-Use permission,
/// used by the reminder editor's location field. macOS never compiles this;
/// its editor shows the field disabled with the reason.
@MainActor
public final class LocationService: ObservableObject {
    @Published public private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published public private(set) var isSearching = false

    private let manager = CLLocationManager()

    public init() {
        authorizationStatus = manager.authorizationStatus
    }

    public func refreshAuthorization() {
        authorizationStatus = manager.authorizationStatus
    }

    /// Called only in-context (user taps the location field's Allow button).
    public func requestWhenInUse() {
        manager.requestWhenInUseAuthorization()
    }

    public func search(_ query: String) async -> [PlaceResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        isSearching = true
        defer { isSearching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = q
        request.resultTypes = [.address, .pointOfInterest]
        do {
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems.map { item in
                let coord = item.placemark.coordinate
                return PlaceResult(name: item.name ?? q, latitude: coord.latitude, longitude: coord.longitude)
            }
        } catch {
            return []
        }
    }
}
#endif
