//
//  LocationDetails.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 30/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  The location presented by the tables of the metadata and of the properties: a map, then the address
//  retrieved from the coordinates, and the alert proposing to copy the coordinates or to open Maps.
//

import CoreLocation
import MapKit
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgMetadataKit
import PwgUIKit

@MainActor
final class LocationDetails: NSObject
{
    /// Called when the address row must be reloaded
    var onAddressChange: (() -> Void)?

    private(set) var coordinate: CLLocationCoordinate2D?
    private var placeName = ""
    private var streetName = ""
    private var isRequestPending = false
    private var isMapPending = false                    // Tiles of the map not yet rendered
    private var mapGeneration = 0
    private var mapKey: String?
    private static var renderedMaps = Set<String>()     // Maps rendered once, whose tiles MapKit keeps
    private var locationHash: Int?
    private let locationProvider = LocationProvider.shared

    override init() {
        super.init()
        // Register the availability of place names
        NotificationCenter.default.addObserver(self, selector: #selector(didReceivePlaceNames(_:)),
                                               name: Notification.Name.pwgPlaceNamesAvailable, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }


    // MARK: - Location
    /// Changes the location. The caller then updates its cells before requesting the address.
    /// - Returns: false if the location is the same
    func setCoordinate(_ newCoordinate: CLLocationCoordinate2D?) -> Bool {
        if coordinate?.latitude == newCoordinate?.latitude, coordinate?.longitude == newCoordinate?.longitude {
            return false
        }
        coordinate = newCoordinate
        placeName = ""
        streetName = ""
        isRequestPending = false
        locationHash = nil
        waitForMap()
        return true
    }

    /// Checks whether the address is in cache. If not, the location provider retrieves it
    /// and stores it in cache before posting a notification.
    func requestAddress() {
        guard let coordinate else { return }
        // The location provider decides whether a known place covers this location.
        /// Places are matched within a few meters before being compared to their own radius.
        let location = CLLocation(coordinate: coordinate, altitude: 0,
                                  horizontalAccuracy: kCLLocationAccuracyNearestTenMeters,
                                  verticalAccuracy: kCLLocationAccuracyReduced, timestamp: Date())
        isRequestPending = true
        /// An address received after the location has changed again is ignored
        let generation = mapGeneration
        locationProvider.getPlaceName(for: location) { [weak self] placeName, streetName in
            guard let self, self.mapGeneration == generation else { return }
            self.setAddress(placeName: placeName, streetName: streetName)
        } pending: { [weak self] hash in
            guard let self, self.mapGeneration == generation else { return }
            self.locationHash = hash
        } failure: { [weak self] in
            guard let self, self.mapGeneration == generation else { return }
            self.setAddress(placeName: "", streetName: "")
        }

        // The address cell shows the spinner while the address is retrieved
        /// A cached address is delivered at once, which leaves nothing pending.
        if isRequestPending { onAddressChange?() }
    }

    @objc private func didReceivePlaceNames(_ notification: Notification) {
        guard let info = notification.userInfo,
              let hash = info["hash"] as? Int, hash == locationHash,
              let placeName = info["placeName"] as? String,
              let streetName = info["streetName"] as? String
        else { return }
        setAddress(placeName: placeName, streetName: streetName)
    }

    private func setAddress(placeName: String, streetName: String) {
        self.placeName = placeName
        self.streetName = streetName
        isRequestPending = false
        locationHash = nil
        onAddressChange?()
    }

    /// The spinner of the address cell also covers the rendering of the map.
    /// A timeout releases it if the map never reports its end (e.g. no network).
    private func waitForMap() {
        // A map already rendered may not report anything again
        mapGeneration += 1
        mapKey = coordinate.map { unsafe String(format: "%.6f,%.6f", $0.latitude, $0.longitude) }
        isMapPending = mapKey != nil && Self.renderedMaps.contains(mapKey!) == false
        guard isMapPending else { return }
        let generation = mapGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self = self, self.mapGeneration == generation else { return }
            self.mapDidRender(isRendered: false)
        }
    }

    private func mapDidRender(isRendered: Bool = true) {
        if isRendered, let key = mapKey {
            Self.renderedMaps.insert(key)
        }
        guard isMapPending else { return }
        isMapPending = false
        onAddressChange?()
    }


    // MARK: - Cells
    func configure(_ cell: MapTableViewCell) {
        cell.onRendered = { [weak self] in self?.mapDidRender() }
        if let coordinate { cell.configure(with: coordinate) }
    }

    func configure(_ cell: AddressTableViewCell) {
        if placeName.isEmpty {
            cell.configure(title: readableCoordinates, subtitle: "", isLoading: isRequestPending || isMapPending)
        } else {
            cell.configure(title: placeName, subtitle: streetName, isLoading: isMapPending)
        }
    }


    // MARK: - Texts
    /// Coordinates written with a decimal point whatever the language of the user
    var coordinates: String {
        guard let coordinate = coordinate else { return "" }
        return unsafe String(format: "%.6f, %.6f", coordinate.latitude, coordinate.longitude)
    }

    /// Coordinates written for the user, with the number of digits of the GPS precision
    private var readableCoordinates: String {
        guard let coordinate = coordinate else { return "" }
        return GeographicCoordinates.string(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// The name of the place and its street on two lines, empty if the address is not known
    var address: String {
        guard placeName.isEmpty == false else { return "" }
        return [placeName, streetName].filter { $0.isEmpty == false }.joined(separator: "\n")
    }


    // MARK: - Actions
    /// Proposes to copy the GPS coordinates or to open Apple Maps at the location, then the actions given
    func actionSheet(adding actions: [UIAlertAction]) -> UIAlertController? {
        guard let coordinate = coordinate else { return nil }
        let alert = UIAlertController(title: readableCoordinates, message: address.isEmpty ? nil : address,
                                      preferredStyle: .alert)

        // Copy the GPS coordinates
        alert.addAction(UIAlertAction(title: Localized.copyGPScoordinates,
                                      style: .default) { [coordinates] _ in
            UIPasteboard.general.string = coordinates
        })

        // Open Apple Maps at the location
        alert.addAction(UIAlertAction(title: Localized.openInMaps,
                                      style: .default) { [placeName] _ in
            let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
            mapItem.name = placeName.isEmpty ? nil : placeName
            mapItem.openInMaps(launchOptions: nil)
        })

        actions.forEach { alert.addAction($0) }
        alert.addAction(UIAlertAction(title: Localized.cancel, style: .cancel, handler: nil))
        alert.view.tintColor = PwgColor.tintColor
        return alert
    }
}


// MARK: - Location of an Image
extension ImageLocation
{
    init?(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Whether two locations are the same, or both unknown
    static func areSame(_ first: ImageLocation?, _ second: ImageLocation?) -> Bool {
        guard let first, let second else { return first == nil && second == nil }
        return first.isSame(as: second)
    }
}

extension Image
{
    /// The location stored in the database of the server, nil if it does not know where the image was taken
    var storedLocation: ImageLocation? {
        return ImageLocation(latitude: latitude, longitude: longitude)
    }
}

extension ImageGetInfo
{
    /// The location stored in the database of the server, nil if it does not know where the image was taken
    var storedLocation: ImageLocation? {
        return ImageLocation(latitude: latitude?.doubleValue, longitude: longitude?.doubleValue)
    }
}
