//
//  LocationPanelViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 22/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Lets the user choose where a photo was taken: the map moves under a pin fixed at its centre,
//  the user types an address or pastes GPS coordinates (DD, DDM or DMS) in the search field.
//

import UIKit
import MapKit
import CoreLocation
import Contacts
import PwgKit
import PwgAPIKit
import PwgUIKit
import PwgMetadataKit

@MainActor
protocol LocationPanelDelegate: AnyObject {
    /// The panel is dismissed: the delegate updates the location of the photo
    func locationPanel(_ panel: LocationPanelViewController, didChoose coordinate: CLLocationCoordinate2D)
    /// The panel is dismissed without any change
    func locationPanelDidCancel(_ panel: LocationPanelViewController)
}

/// Modes of the map, named and ordered as in the Maps app
enum LocationMapMode: Int, CaseIterable {
    case explore, driving, transit, satellite

    var title: String {
        switch self {
        case .explore:   return String(localized: "locationMapMode_explore", comment: "Explore")
        case .driving:   return String(localized: "locationMapMode_driving", comment: "Driving")
        case .transit:   return String(localized: "locationMapMode_transit", comment: "Transit")
        case .satellite: return String(localized: "locationMapMode_satellite", comment: "Satellite")
        }
    }

    /// Icon of the mode. The one of the satellite mode is the globe showing the area of the coordinate, if it is known.
    func symbolName(near coordinate: CLLocationCoordinate2D? = nil) -> String {
        switch self {
        case .explore:   return "map.fill"
        case .driving:   return "car.fill"
        case .transit:   return "tram.fill"
        case .satellite: return Self.globeSymbolName(near: coordinate)
        }
    }

    /// The globes of SF Symbols, from the west to the east: the Americas, Europe and Africa,
    /// central and south Asia, east Asia and Australia
    static func globeSymbolName(near coordinate: CLLocationCoordinate2D?) -> String {
        guard let coordinate, CLLocationCoordinate2DIsValid(coordinate),
              abs(coordinate.latitude) > 1e-6 || abs(coordinate.longitude) > 1e-6
        else { return "globe.fill" }
        let name: String
        switch coordinate.longitude {
        case ..<(-30):     name = "globe.americas.fill"
        case ..<60:        name = "globe.europe.africa.fill"
        case ..<110:       name = "globe.central.south.asia.fill"
        default:           name = "globe.asia.australia.fill"
        }
        /// The globe of central and south Asia is more recent than the other ones
        return UIImage(systemName: name) != nil ? name : "globe.fill"
    }

    /// Applies the mode to the map
    @MainActor
    func apply(to mapView: MKMapView) {
        switch self {
        case .explore:
            mapView.mapType = .standard
            mapView.showsTraffic = false
            mapView.pointOfInterestFilter = .includingAll
        case .driving:
            mapView.mapType = .mutedStandard
            mapView.showsTraffic = true
            mapView.pointOfInterestFilter = MKPointOfInterestFilter(including: [.gasStation, .evCharger, .parking])
        case .transit:
            mapView.mapType = .mutedStandard
            mapView.showsTraffic = false
            mapView.pointOfInterestFilter = MKPointOfInterestFilter(including: [.publicTransport])
        case .satellite:
            mapView.mapType = .hybrid
            mapView.showsTraffic = false
            mapView.pointOfInterestFilter = .includingAll
        }
    }
}

final class LocationPanelViewController: UIViewController
{
    weak var delegate: (any LocationPanelDelegate)?

    /// Location known for the photo, or shared by the photos of a selection having one,
    /// nil if there is none: the map then starts showing the photos, or else at the last location chosen
    var originalCoordinate: CLLocationCoordinate2D?
    /// Photos of a selection having a location: they are shown on the map, which starts showing all of them
    var photos = [LocationPanelPhoto]()
    /// Photos whose location is chosen, for a delegate handling several photos
    var imageIDs = Set<Int64>()
    /// Number of photos of a selection which have no location, shown below the title "Add Location"
    var unknownLocationCount = 0
    /// True when the location is one of the properties which the user saves afterwards: the button is then named Done
    var isSavedWithProperties = false

    @IBOutlet weak var searchBar: UISearchBar!
    @IBOutlet weak var mapView: MKMapView!
    @IBOutlet weak var pinImageView: UIImageView!
    @IBOutlet weak var coordinatesLabel: UILabel!

    private var saveButton: UIBarButtonItem!
    private var needsFramingPhotos = false
    /// Centre of the area of the time zone, where the map starts when no location is known
    private var timeZoneCentre: CLLocationCoordinate2D?
    /// Centres of the groups of photos shown in turn when they cannot be seen together, and the last of them
    private var tourStops = [CLLocationCoordinate2D]()
    private var tourDestination: CLLocationCoordinate2D?
    private var isMovingToTourStop = false
    private var tourTask: Task<Void, Never>?
    private var framedMapSize: CGSize?
    private var mapModeButton: UIButton!
    /// The photos are shown in groups; their thumbnails are loaded when a group needs one
    private lazy var grouper = LocationPhotoGrouper(mapView: mapView)
    private var requestedThumbnailIDs = Set<Int64>()
    /// Centre of the map once it is laid out, which the choice must differ from when the photo has a location
    private var startCoordinate: CLLocationCoordinate2D?
    /// Coordinate on which the map was centred, e.g. the one typed by the user, nil once the user moved the map.
    /// The centre of the map may differ from it in the last decimals.
    private var exactCoordinate: CLLocationCoordinate2D?
    private lazy var locationManager = CLLocationManager()
    private var searchTask: Task<Void, Never>?
    private let geocoder = CLGeocoder()
    private var addressTask: Task<Void, Never>?


    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()

        // Title is the command which opened the panel
        /// "Add Location" also when some photos of a selection have no location
        title = unknownLocationCount > 0 || (originalCoordinate == nil && photos.isEmpty)
            ? String(localized: "imageOptions_addLocation", comment: "Add Location")
            : String(localized: "imageOptions_adjustLocation", comment: "Adjust Location")
        setSubtitle()
        isModalInPresentation = true

        // Buttons: Cancel on the left, Save or Done on the right once the choice differs from the current location
        let cancel = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelChoice))
        cancel.accessibilityIdentifier = "cancelLocation"
        saveButton = UIBarButtonItem(barButtonSystemItem: isSavedWithProperties ? .done : .save, target: self, action: #selector(saveChoice))
        saveButton.accessibilityIdentifier = "saveLocation"
        navigationItem.leftBarButtonItem = cancel
        navigationItem.rightBarButtonItem = saveButton

        // Search field
        searchBar.placeholder = String(localized: "locationPanel_search", comment: "Address or GPS coordinates")
        searchBar.returnKeyType = .search
        searchBar.autocapitalizationType = .none
        searchBar.accessibilityIdentifier = "searchLocation"

        // Map under a pin fixed at its centre: the tip of the pin marks the location
        mapView.delegate = self
        mapView.isPitchEnabled = false
        mapView.showsCompass = false
        configureMapModeButton()
        pinImageView.image = UIImage(systemName: "mappin", withConfiguration: UIImage.SymbolConfiguration(pointSize: 44, weight: .semibold))
        pinImageView.tintColor = .systemRed
        pinImageView.isUserInteractionEnabled = false
        pinImageView.isAccessibilityElement = false

        // Coordinates below the map
        coordinatesLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        coordinatesLabel.accessibilityIdentifier = "locationCoordinates"

        applyColorPalette()
        locationManager.delegate = self
        showPhotos()
        centreMapAtStart()
        updateCoordinates()
        // Photos taken at different places are grouped once framed, the others around the start location
        if needsFramingPhotos == false {
            grouper.isEnabled = true
            grouper.update()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The photos at different locations are framed again whenever the size of the map changes before it appears
        if needsFramingPhotos, mapView.bounds.isEmpty == false, mapView.bounds.size != framedMapSize {
            framePhotos()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The layout of the map is final: its centre is the one to compare with
        if needsFramingPhotos {
            needsFramingPhotos = false
            if mapView.bounds.size != framedMapSize { framePhotos() }
        }
        grouper.isEnabled = true
        grouper.update()
        // Groups of photos too far apart to be seen together are shown in turn: Save waits for the end of the tour
        if tourDestination != nil {
            tourTask?.cancel()
            tourTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard Task.isCancelled == false else { return }
                self?.showNextTourStop()
            }
            return
        }
        if startCoordinate == nil {
            // The map does not have to stay exactly at its centre: only a move of the user is a choice
            let coordinate = chosenCoordinate
            exactCoordinate = coordinate
            startCoordinate = coordinate
            updateCoordinates()
            scheduleAddressUpdate(after: 0)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        NotificationCenter.default.removeObserver(self, name: Notification.Name.pwgPaletteChanged, object: nil)
        searchTask?.cancel()
        addressTask?.cancel()
        tourTask?.cancel()
        geocoder.cancelGeocode()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        // The album views under this one are not in the window and miss the change of appearance
        UITools.shared.applyColorPalette(for: traitCollection.userInterfaceStyle)
    }

    @MainActor
    @objc func applyColorPalette() {
        view.backgroundColor = PwgColor.background
        navigationController?.navigationBar.configAppearance(withLargeTitles: false)
        searchBar.tintColor = PwgColor.tintColor
        coordinatesLabel.textColor = PwgColor.leftLabel
        mapView.tintColor = PwgColor.tintColor
        for annotation in mapView.annotations {
            (mapView.view(for: annotation) as? LocationPhotoAnnotationView)?.applyColorPalette()
        }
    }


    // MARK: - Subtitle
    /// Several photos, some without a location: e.g. "3 of 10 locations unknown"
    private func setSubtitle() {
        let count = imageIDs.count
        guard unknownLocationCount > 0, count > 1 else { return }
        let subtitle = String.localizedStringWithFormat(
            String(localized: "locationPanel_unknownCount", comment: "%1$lld of %2$lld locations unknown"),
            unknownLocationCount, count)
        if #available(iOS 26.0, *) {
            navigationItem.subtitle = subtitle
        } else {
            navigationItem.titleView = titleView(withTitle: title ?? "", subtitle: subtitle)
        }
    }

    /// The title and the subtitle on two lines, as in the album view before iOS 26
    private func titleView(withTitle title: String, subtitle: String) -> UIView {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.textColor = PwgColor.whiteCream
        let subtitleLabel = UILabel()
        subtitleLabel.text = subtitle
        subtitleLabel.font = .preferredFont(forTextStyle: .footnote)
        subtitleLabel.textColor = PwgColor.rightLabel
        for label in [titleLabel, subtitleLabel] {
            label.textAlignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.adjustsFontForContentSizeCategory = true
            // Narrow bars (long button titles, small screens) truncate the labels rather than overflow
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = title + ", " + subtitle
        stack.accessibilityTraits = .header
        return stack
    }


    // MARK: - Photos
    /// Thumbnails of the photos, in groups of photos close to each other at the current scale
    private func showPhotos() {
        guard photos.isEmpty == false else { return }
        mapView.register(LocationPhotoAnnotationView.self,
                         forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
        grouper.setPhotos(photos.map(LocationPhotoAnnotation.init))
    }

    /// Thumbnail of the photo shown by a group, from the cache or downloaded as in the album
    private func loadThumbnail(ofImageWithID imageID: Int64) {
        guard requestedThumbnailIDs.contains(imageID) == false,
              let photo = photos.first(where: { $0.imageID == imageID })
        else { return }
        requestedThumbnailIDs.insert(imageID)
        let scale = max(traitCollection.displayScale, 1)
        let pixelSize = CGSize(width: LocationPhotoAnnotationView.side * scale, height: LocationPhotoAnnotationView.side * scale)
        Task { [weak self] in
            await ImageDownloader.shared.getImage(withID: imageID, ofSize: photo.thumbnailSize, type: .image,
                                                  atURL: photo.thumbnailURL, fromServer: photo.serverID,
                                                  fileSize: photo.fileSize) { fileURL in
                let thumbnail = ImageUtilities.downsample(imageAt: fileURL, to: pixelSize, for: .image)
                Task { @MainActor in self?.setThumbnail(thumbnail, ofImageWithID: imageID) }
            } failure: { @Sendable [weak self] _ in
                // A later appearance of its group tries again
                Task { @MainActor in self?.requestedThumbnailIDs.remove(imageID) }
            }
        }
    }

    private func setThumbnail(_ thumbnail: UIImage, ofImageWithID imageID: Int64) {
        grouper.photos.first(where: { $0.imageID == imageID })?.thumbnail = thumbnail
        // View of the group which contains the photo
        for annotation in mapView.annotations {
            (mapView.view(for: annotation) as? LocationPhotoAnnotationView)?.updateThumbnail()
        }
    }

    /// The scale shows where all photos were taken, the thumbnails staying inside the map
    private func framePhotos() {
        tourStops.removeAll()
        tourDestination = nil
        var rect = MKMapRect.null
        for photo in photos {
            let point = MKMapPoint(photo.coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
        }
        guard rect.isNull == false else { return }
        framedMapSize = mapView.bounds.size
        // The groups are computed for the area finally shown, not for the default one of MapKit
        defer {
            grouper.isEnabled = true
            grouper.update()
        }
        // Photos taken a few metres apart: a scale where streets can be seen
        let minSide = 500 * MKMapPointsPerMeterAtLatitude(rect.origin.coordinate.latitude)
        rect = rect.insetBy(dx: -max(0, minSide - rect.size.width) / 2, dy: -max(0, minSide - rect.size.height) / 2)
        let insets = LocationPhotoAnnotationView.framingInsets
        mapView.setVisibleMapRect(rect, edgePadding: insets, animated: false)

        // MapKit adopts the nearest scale it supports, which may hide the photos at the edges: zoom out until all are seen
        let photosRect = rect
        for _ in 0..<4 where mapView.visibleMapRect.contains(photosRect) == false {
            rect = rect.insetBy(dx: -rect.size.width * 0.25, dy: -rect.size.height * 0.25)
            // A rect larger than the world leaves MapKit beyond its widest scale: no tiles are drawn, no zoom possible
            rect = rect.intersection(MKMapRect.world)
            mapView.setVisibleMapRect(rect, edgePadding: insets, animated: false)
        }
        guard mapView.visibleMapRect.contains(photosRect) == false else { return }

        // The photos are too far apart for the widest scale MapKit supports (e.g. Europe and Australia):
        // the map stays at that scale, starts at the smallest group of photos it can contain,
        // then moves to the other groups once presented, and ends at the largest one
        let visible = mapView.visibleMapRect, bounds = mapView.bounds.size
        let innerWidth = bounds.width - insets.left - insets.right, innerHeight = bounds.height - insets.top - insets.bottom
        guard innerWidth > 0, innerHeight > 0 else { return }
        let window = MKMapSize(width: visible.size.width * innerWidth / bounds.width,
                               height: visible.size.height * innerHeight / bounds.height)
        let groups = Self.groups(of: photos.map { MKMapPoint($0.coordinate) }, fittingIn: window)
        // A long tour would be tedious: the largest groups only
        let stops = groups.prefix(Self.maxTourStops).reversed().map(\.centre)
        guard let firstStop = stops.first else { return }
        exactCoordinate = firstStop
        mapView.setCenter(firstStop, animated: false)
        tourStops = Array(stops.dropFirst())
        tourDestination = stops.last
    }

    private static let maxTourStops = 6

    /// Groups of photos which can be seen together at the current scale, from the largest to the smallest:
    /// the largest group that a screen can contain, then the largest among the remaining photos, and so on
    static func groups(of points: [MKMapPoint], fittingIn window: MKMapSize)
        -> [(count: Int, centre: CLLocationCoordinate2D)] {
        var remaining = points
        var groups = [(count: Int, centre: CLLocationCoordinate2D)]()
        while remaining.isEmpty == false {
            var best = [Int]()
            for point in remaining {
                let area = MKMapRect(x: point.x - window.width / 2, y: point.y - window.height / 2,
                                     width: window.width, height: window.height)
                let members = remaining.indices.filter { area.contains(remaining[$0]) }
                if members.count > best.count { best = members }
            }
            let rect = best.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: remaining[$1], size: MKMapSize())) }
            groups.append((best.count, MKMapPoint(x: rect.midX, y: rect.midY).coordinate))
            let taken = Set(best)
            remaining = remaining.indices.filter { taken.contains($0) == false }.map { remaining[$0] }
        }
        return groups
    }


    // MARK: - Tour of the Groups
    /// Moves to the next group, or ends the tour at the largest group, where the choice of a new location begins
    private func showNextTourStop() {
        guard tourStops.isEmpty == false else {
            endTour()
            return
        }
        let stop = tourStops.removeFirst()
        let current = MKMapPoint(mapView.centerCoordinate), next = MKMapPoint(stop)
        guard current.distance(to: next) > 1 else {
            showNextTourStop()
            return
        }
        // The animation of MapKit is too fast to follow: the move takes a second
        isMovingToTourStop = true
        exactCoordinate = stop
        UIView.animate(withDuration: 1.0, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            self.mapView.setCenter(stop, animated: false)
        } completion: { [weak self] _ in
            guard let self, isMovingToTourStop else { return }
            didReachTourStop()
        }
    }

    /// The map paused at a group: the next one after a moment
    private func didReachTourStop() {
        isMovingToTourStop = false
        tourTask?.cancel()
        tourTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard Task.isCancelled == false else { return }
            self?.showNextTourStop()
        }
    }

    /// The map stays where it is (the user moved it) or at the largest group, which a choice must differ from
    private func endTour() {
        tourTask?.cancel()
        tourTask = nil
        tourStops.removeAll()
        isMovingToTourStop = false
        guard let destination = tourDestination else { return }
        tourDestination = nil
        startCoordinate = destination
        updateCoordinates()
        scheduleAddressUpdate(after: 0)
    }

    /// A pan, pinch or rotation of the user, or a tap on a thumbnail, stops the tour
    private var isUserMovingMap: Bool {
        let recognizers = mapView.subviews.first?.gestureRecognizers ?? []
        return recognizers.contains { $0.state == .began || $0.state == .changed }
    }


    // MARK: - Mode of the Map
    private var mapMode: LocationMapMode {
        return LocationMapMode(rawValue: ImageVars.shared.locationMapMode) ?? .explore
    }

    /// A button over the map, as in the Maps app, with the compass below it
    private func configureMapModeButton() {
        let button = UIButton(type: .system)
        if #available(iOS 26.0, *) {
            button.configuration = .glass()
        } else {
            var configuration = UIButton.Configuration.plain()
            configuration.background.backgroundColor = .secondarySystemBackground
            configuration.background.cornerRadius = 10
            button.configuration = configuration
        }
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = String(localized: "locationMapMode_title", comment: "Map Mode")
        button.accessibilityIdentifier = "mapModeButton"
        button.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(button)
        mapModeButton = button

        let compass = MKCompassButton(mapView: mapView)
        compass.compassVisibility = .adaptive
        compass.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(compass)

        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: mapView.topAnchor, constant: 12),
            button.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            compass.topAnchor.constraint(equalTo: button.bottomAnchor, constant: 12),
            compass.centerXAnchor.constraint(equalTo: button.centerXAnchor)
        ])
        mapMode.apply(to: mapView)
        updateMapModeMenu()
    }

    /// The satellite icon follows the area under the pin
    private func refreshMapModeIcon() {
        guard let mapModeButton else { return }
        mapModeButton.configuration?.image = UIImage(systemName: mapMode.symbolName(near: mapView.centerCoordinate))
    }

    /// The button shows the icon of the current mode, the menu lists the modes with a check mark on the current one
    private func updateMapModeMenu() {
        refreshMapModeIcon()
        let actions = LocationMapMode.allCases.map { mode in
            UIAction(title: mode.title, image: UIImage(systemName: mode.symbolName(near: mapView.centerCoordinate)),
                     state: mode == mapMode ? .on : .off) { [weak self] _ in
                guard let self else { return }
                ImageVars.shared.locationMapMode = mode.rawValue
                mode.apply(to: mapView)
                updateMapModeMenu()
            }
        }
        mapModeButton.menu = UIMenu(title: String(localized: "locationMapMode_title", comment: "Map Mode"),
                                    options: .singleSelection, children: actions)
    }


    // MARK: - Position of the Map
    /// The map starts
    /// - showing the photos of a selection taken at different locations,
    /// - at the location of the photo, or the one shared by the photos of a selection, if there is one,
    /// - otherwise at the last location chosen,
    /// - otherwise at the current location of the device: the user is asked for the authorisation only once,
    ///   the map starts at (0, 0) when it is refused.
    private func centreMapAtStart() {
        if originalCoordinate == nil, photos.isEmpty == false {
            needsFramingPhotos = true
            return
        }
        if let coordinate = originalCoordinate {
            centre(on: coordinate, meters: 1000)
            return
        }
        let last = CLLocationCoordinate2D(latitude: ImageVars.shared.lastLocationLatitude,
                                          longitude: ImageVars.shared.lastLocationLongitude)
        if CLLocationCoordinate2DIsValid(last), isZero(last) == false {
            centre(on: last, meters: 2000)
            return
        }
        centreOnWholeWorld()
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            locationManager.requestLocation()
        default:
            break
        }
    }

    private func centre(on coordinate: CLLocationCoordinate2D, meters: CLLocationDistance, animated: Bool = false) {
        exactCoordinate = coordinate
        mapView.setRegion(MKCoordinateRegion(center: coordinate, latitudinalMeters: meters, longitudinalMeters: meters),
                          animated: animated)
    }

    /// The location marked by the pin, with the 6 decimals which are shown and saved
    private var chosenCoordinate: CLLocationCoordinate2D {
        var coordinate = mapView.centerCoordinate
        if let exactCoordinate {
            // Less than a point from the centre of the map, unless the map is still moving
            let centre = mapView.convert(coordinate, toPointTo: mapView)
            let point = mapView.convert(exactCoordinate, toPointTo: mapView)
            if hypot(point.x - centre.x, point.y - centre.y) < 1 { coordinate = exactCoordinate }
        }
        return CLLocationCoordinate2D(latitude: GeographicCoordinates.rounded(coordinate.latitude),
                                      longitude: GeographicCoordinates.rounded(coordinate.longitude))
    }

    /// A wide view over the area of the time zone (15° of longitude per hour of offset) rather than over (0, 0)
    private func centreOnWholeWorld() {
        let centre = CLLocationCoordinate2D(latitude: 0, longitude: Double(TimeZone.current.secondsFromGMT()) / 240)
        timeZoneCentre = centre
        mapView.setRegion(MKCoordinateRegion(center: centre,
                                             span: MKCoordinateSpan(latitudeDelta: 120, longitudeDelta: 120)),
                          animated: false)
    }

    private func isZero(_ coordinate: CLLocationCoordinate2D) -> Bool {
        return abs(coordinate.latitude) < 1e-6 && abs(coordinate.longitude) < 1e-6
    }

    /// (0, 0), or the centre of the area of the time zone where the map starts when no location is known: no choice yet
    private func isNoChoice(_ coordinate: CLLocationCoordinate2D) -> Bool {
        if isZero(coordinate) { return true }
        guard let centre = timeZoneCentre else { return false }
        return abs(coordinate.latitude - centre.latitude) < 1e-5 && abs(coordinate.longitude - centre.longitude) < 1e-5
    }

    /// Coordinates shown below the map, Save available once the choice differs from the location of the photo
    private func updateCoordinates() {
        let coordinate = chosenCoordinate
        coordinatesLabel.text = GeographicCoordinates.string(latitude: coordinate.latitude, longitude: coordinate.longitude)
        saveButton?.isEnabled = isValidChoice(coordinate)
        if mapMode == .satellite { refreshMapModeIcon() }
        updatePinTransparency()
    }

    /// The pin stands above the location like the thumbnails: it lets the thumbnail it covers show through
    private func updatePinTransparency() {
        guard photos.isEmpty == false, let pinImageView else { return }
        let pinFrame = pinImageView.frame
        let coversThumbnail = mapView.annotations(in: mapView.visibleMapRect).contains { item in
            guard let annotation = item as? any MKAnnotation,
                  let annotationView = mapView.view(for: annotation) as? LocationPhotoAnnotationView
            else { return false }
            return annotationView.convert(annotationView.bounds, to: view).intersects(pinFrame)
        }
        let alpha: CGFloat = coversThumbnail ? 0.35 : 1
        guard pinImageView.alpha != alpha else { return }
        UIView.animate(withDuration: 0.2) { pinImageView.alpha = alpha }
    }

    /// The map must move before saving when its centre is a location all photos already have, or only the middle
    /// of photos taken at different places. It need not when it is the location which some photos lack.
    private var requiresMove: Bool {
        if originalCoordinate != nil { return unknownLocationCount == 0 }
        return photos.isEmpty == false
    }

    /// (0, 0) means "no location" for the server. A location already known must change, if only by its last decimal.
    private func isValidChoice(_ coordinate: CLLocationCoordinate2D) -> Bool {
        guard CLLocationCoordinate2DIsValid(coordinate), isNoChoice(coordinate) == false else { return false }
        if requiresMove {
            guard let start = startCoordinate else { return false }
            return abs(coordinate.latitude - start.latitude) > ImageLocation.tolerance
                || abs(coordinate.longitude - start.longitude) > ImageLocation.tolerance
        }
        return true
    }


    // MARK: - Buttons
    @objc private func cancelChoice() {
        dismiss(animated: true) { [self] in
            delegate?.locationPanelDidCancel(self)
        }
    }

    @objc private func saveChoice() {
        let coordinate = chosenCoordinate
        guard isValidChoice(coordinate) else { return }
        ImageVars.shared.lastLocationLatitude = coordinate.latitude
        ImageVars.shared.lastLocationLongitude = coordinate.longitude
        dismiss(animated: true) { [self] in
            delegate?.locationPanel(self, didChoose: coordinate)
        }
    }


    // MARK: - Address
    /// The search field shows the address under the pin: the one of the location of the photo when the panel opens,
    /// then the one of the place where the user moves the map. It does not change while the user types in it.
    private func scheduleAddressUpdate(after delay: TimeInterval) {
        addressTask?.cancel()
        addressTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard Task.isCancelled == false, let self else { return }
            await updateAddress()
        }
    }

    private func updateAddress() async {
        let coordinate = mapView.centerCoordinate
        guard isNoChoice(coordinate) == false, searchBar.isFirstResponder == false else { return }
        geocoder.cancelGeocode()
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let placemark = try? await geocoder.reverseGeocodeLocation(location).first
        // A newer move or the user typing made this address obsolete
        guard Task.isCancelled == false, searchBar.isFirstResponder == false else { return }
        searchBar.text = placemark.flatMap(addressText(of:)) ?? ""
    }

    private func addressText(of placemark: CLPlacemark) -> String? {
        let address: String
        if let postalAddress = placemark.postalAddress {
            address = CNPostalAddressFormatter.string(from: postalAddress, style: .mailingAddress)
                .replacingOccurrences(of: "\n", with: ", ")
        } else {
            address = [placemark.name, placemark.locality, placemark.country].compactMap { $0 }.joined(separator: ", ")
        }
        return address.isEmpty ? nil : address
    }


    // MARK: - Search
    /// GPS coordinates are taken as they are, anything else is an address
    private func search(_ text: String) {
        if let position = GeographicCoordinates.parse(text) {
            let coordinate = CLLocationCoordinate2D(latitude: position.latitude, longitude: position.longitude)
            centre(on: coordinate, meters: 500, animated: true)
            return
        }
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            guard let self else { return }
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = text
            request.region = mapView.region
            do {
                let response = try await MKLocalSearch(request: request).start()
                guard Task.isCancelled == false else { return }
                if let item = response.mapItems.first {
                    centre(on: item.placemark.coordinate, meters: 1000, animated: true)
                } else {
                    showNoPlace()
                }
            } catch {
                guard Task.isCancelled == false else { return }
                showNoPlace()
            }
        }
    }

    private func showNoPlace() {
        let alert = UIAlertController(title: String(localized: "locationPanel_noPlaceTitle", comment: "No Place Found"),
                                      message: String(localized: "locationPanel_noPlaceMessage",
                                                      comment: "Check the address or enter GPS coordinates."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: Localized.ok, style: .cancel))
        alert.view.tintColor = PwgColor.tintColor
        present(alert, animated: true) {
            alert.view.tintColor = PwgColor.tintColor
        }
    }
}


// MARK: - UISearchBarDelegate
extension LocationPanelViewController: UISearchBarDelegate
{
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        let text = (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.isEmpty == false else { return }
        search(text)
    }
}


// MARK: - MKMapViewDelegate
extension LocationPanelViewController: MKMapViewDelegate
{
    /// The coordinates follow the map while it moves
    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        updateCoordinates()
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        guard annotation is LocationPhotoGroup else { return nil }
        let annotationView = mapView.dequeueReusableAnnotationView(
            withIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier, for: annotation)
        if let photoView = annotationView as? LocationPhotoAnnotationView {
            photoView.onNeedsThumbnail = { [weak self] photo in
                self?.loadThumbnail(ofImageWithID: photo.imageID)
            }
            photoView.updateThumbnail()
        }
        return annotationView
    }

    /// Thumbnails appear, and groups form or split, once the map stops
    func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
        LocationPhotoGrouper.fadeIn(views)
        updatePinTransparency()
    }

    /// A thumbnail moves the pin to the location of its photo, a group shows its photos
    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        defer { mapView.deselectAnnotation(view.annotation, animated: false) }
        if tourDestination != nil { endTour() }
        guard let group = view.annotation as? LocationPhotoGroup else { return }
        if group.photos.count > 1 {
            let rect = group.photos.reduce(MKMapRect.null) {
                $0.union(MKMapRect(origin: $1.mapPoint, size: MKMapSize()))
            }
            exactCoordinate = nil
            mapView.setVisibleMapRect(rect, edgePadding: LocationPhotoAnnotationView.framingInsets,
                                      animated: true)
        } else if let photo = group.photos.first {
            exactCoordinate = photo.coordinate
            mapView.setCenter(photo.coordinate, animated: true)
        }
    }

    func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
        guard isUserMovingMap else { return }
        exactCoordinate = nil
        if tourDestination != nil { endTour() }
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        // Groups for the new scale and area
        grouper.update()
        updateCoordinates()
        // Once the map stops, after the first layout, the address of the new place
        if startCoordinate != nil {
            scheduleAddressUpdate(after: 0.6)
        }
    }
}


// MARK: - CLLocationManagerDelegate
extension LocationPanelViewController: @MainActor CLLocationManagerDelegate
{
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // The user may have started to move the map: do not take it away
        guard let location = locations.last, isNoChoice(mapView.centerCoordinate) else { return }
        centre(on: location.coordinate, meters: 2000, animated: true)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // The map stays where it is
    }
}


// MARK: - Photos on the Map
/// A photo of a selection which has a location, prepared from its managed object
struct LocationPanelPhoto {
    let imageID: Int64
    let coordinate: CLLocationCoordinate2D
    /// Nil on the map of the cache, which only builds the URL when the thumbnail is loaded
    let thumbnailURL: URL?
    let thumbnailSize: pwgImageSize
    let serverID: String?
    let fileSize: Int64
}

/// A photo placed on the map, and its thumbnail once loaded. The map shows groups of photos, see LocationPhotoGroup.
final class LocationPhotoAnnotation: NSObject {
    let imageID: Int64
    let coordinate: CLLocationCoordinate2D
    let mapPoint: MKMapPoint
    var thumbnail: UIImage?

    init(_ photo: LocationPanelPhoto) {
        imageID = photo.imageID
        coordinate = photo.coordinate
        mapPoint = MKMapPoint(photo.coordinate)
    }
}

/// How a group stands out when the map highlights some photos, e.g. those of an album
enum LocationPhotoEmphasis {
    case normal         // No photo is highlighted
    case highlighted    // All photos of the group are highlighted
    case dimmed         // No photo of the group is highlighted
}

/// The photos whose thumbnails would overlap at the current scale, shown as one thumbnail with a badge.
/// A group of one photo shows that photo at its location.
final class LocationPhotoGroup: NSObject, MKAnnotation {
    private(set) var photos = [LocationPhotoAnnotation]()
    /// Set by the grouper, which never mixes highlighted photos with others in a group
    var emphasis = LocationPhotoEmphasis.normal
    /// Set by the grouper: the highlighted photo whose thumbnail represents the group, e.g. the photo shown on the map
    var coverImageID: Int64?
    /// Photo whose thumbnail represents the group, if it is not the first one with a thumbnail
    var cover: LocationPhotoAnnotation? {
        guard let coverImageID else { return nil }
        return photos.first(where: { $0.imageID == coverImageID })
    }
    /// Observed by MapKit, which moves the view when the group gains or loses photos
    @objc dynamic private(set) var coordinate = CLLocationCoordinate2D()
    /// Identifiers of the photos: a group made of the same photos after a move of the map keeps its view
    private(set) var key = [Int64]()

    init(photos: [LocationPhotoAnnotation]) {
        super.init()
        setPhotos(photos)
    }

    /// Replaces the photos of a group whose view is kept, e.g. when photos are located while the map is shown
    func setPhotos(_ photos: [LocationPhotoAnnotation]) {
        let sorted = photos.sorted { $0.imageID < $1.imageID }
        self.photos = sorted
        key = sorted.map(\.imageID)
        let newCoordinate: CLLocationCoordinate2D
        if sorted.count == 1, let photo = sorted.first {
            newCoordinate = photo.coordinate
        } else {
            let count = Double(sorted.count)
            let x = sorted.reduce(0) { $0 + $1.mapPoint.x } / count
            let y = sorted.reduce(0) { $0 + $1.mapPoint.y } / count
            newCoordinate = MKMapPoint(x: x, y: y).coordinate
        }
        if coordinate.latitude != newCoordinate.latitude || coordinate.longitude != newCoordinate.longitude {
            coordinate = newCoordinate
        }
    }
}

/// Groups the photos itself rather than letting MapKit do it: MapKit groups the views which collide on the screen,
/// so it first creates and shows a view for every photo, each loading its thumbnail, before merging them.
/// Here, only the groups are added to the map, computed for the scale and the area it shows.
@MainActor
final class LocationPhotoGrouper {
    private weak var mapView: MKMapView?
    private(set) var photos = [LocationPhotoAnnotation]()
    private var groupsByKey = [[Int64]: LocationPhotoGroup]()
    /// Scale of the last grouping: groups are only updated in place when the scale did not change
    private var lastMapPointsPerPoint = Double.zero
    /// The groups are computed once the map shows its first area, not the default one of MapKit
    var isEnabled = false
    /// Photos to highlight, e.g. those of an album or the photo being viewed: the groups containing them are
    /// highlighted, the others are dimmed
    var highlightedImageIDs: Set<Int64>?
    /// Highlighted photos are grouped apart from the others, so that no group mixes photos of an album with others.
    /// A single photo is not: its group, the one it belongs to among its neighbours, is highlighted.
    var groupsHighlightedPhotosApart = true

    /// Distance under which two thumbnails standing above their locations would overlap, in points
    private static let separation = CGSize(width: LocationPhotoAnnotationView.side + 8,
                                           height: LocationPhotoAnnotationView.side + 12)

    init(mapView: MKMapView) {
        self.mapView = mapView
    }

    func setPhotos(_ photos: [LocationPhotoAnnotation]) {
        self.photos = photos
        update()
    }

    /// Groups of the photos in and around the area shown. The grid of the first grouping is fixed to the world,
    /// not to the screen: scrolling the map keeps the groups, only a change of scale changes them.
    func update() {
        guard isEnabled, let mapView, mapView.bounds.width > 0, mapView.bounds.height > 0 else { return }
        let visible = mapView.visibleMapRect
        guard visible.size.width > 0, visible.size.height > 0 else { return }
        let mapPointsPerPoint = visible.size.width / Double(mapView.bounds.width)
        let width = Double(Self.separation.width) * mapPointsPerPoint
        let height = Double(Self.separation.height) * mapPointsPerPoint

        // Photos of the area shown and of half a screen around it, ready to appear when the map is scrolled
        let area = visible.insetBy(dx: -visible.size.width / 2, dy: -visible.size.height / 2)
        let showsWorld = area.size.width >= MKMapRect.world.size.width
        let shown = showsWorld ? photos : photos.filter { area.contains($0.mapPoint) }

        // First grouping: the photos of each cell of a grid whose cells have the size of a thumbnail.
        // Highlighted photos may be grouped apart from the others, so that each group is either highlighted or dimmed.
        let groupsApart = groupsHighlightedPhotosApart && highlightedImageIDs != nil
        struct Cell: Hashable { let column: Int, row: Int, isHighlighted: Bool }
        var cells = [Cell: [LocationPhotoAnnotation]]()
        for photo in shown {
            let cell = Cell(column: Int((photo.mapPoint.x / width).rounded(.down)),
                            row: Int((photo.mapPoint.y / height).rounded(.down)),
                            isHighlighted: groupsApart && highlightedImageIDs?.contains(photo.imageID) == true)
            cells[cell, default: []].append(photo)
        }

        // Groups of neighbouring cells whose thumbnails would still overlap are merged, the largest absorbing
        // the smaller ones, until no thumbnails overlap. There are at most a few hundred groups on a screen.
        struct Cluster { var photos: [LocationPhotoAnnotation]; var x: Double; var y: Double; let isHighlighted: Bool }
        var clusters = cells.map { cell, members -> Cluster in
            let count = Double(members.count)
            return Cluster(photos: members, x: members.reduce(0) { $0 + $1.mapPoint.x } / count,
                           y: members.reduce(0) { $0 + $1.mapPoint.y } / count, isHighlighted: cell.isHighlighted)
        }
        clusters.sort { $0.photos.count != $1.photos.count ? $0.photos.count > $1.photos.count
                                                           : ($0.photos.first?.imageID ?? 0) < ($1.photos.first?.imageID ?? 0) }
        var merged = true
        while merged {
            merged = false
            var index = 0
            while index < clusters.count {
                var other = index + 1
                while other < clusters.count {
                    if clusters[index].isHighlighted == clusters[other].isHighlighted,
                       abs(clusters[index].x - clusters[other].x) < width, abs(clusters[index].y - clusters[other].y) < height {
                        let absorbed = clusters.remove(at: other)
                        let total = Double(clusters[index].photos.count + absorbed.photos.count)
                        clusters[index].x = (clusters[index].x * Double(clusters[index].photos.count)
                                             + absorbed.x * Double(absorbed.photos.count)) / total
                        clusters[index].y = (clusters[index].y * Double(clusters[index].photos.count)
                                             + absorbed.y * Double(absorbed.photos.count)) / total
                        clusters[index].photos += absorbed.photos
                        merged = true
                    } else {
                        other += 1
                    }
                }
                index += 1
            }
        }

        // Only the groups which changed are removed and added: the others keep their views and thumbnails
        var newGroups = [[Int64]: LocationPhotoGroup]()
        var changedClusters = [Cluster]()
        for cluster in clusters {
            let key = cluster.photos.map(\.imageID).sorted()
            if let group = groupsByKey[key] {
                newGroups[key] = group
            } else {
                changedClusters.append(cluster)
            }
        }
        var removedGroups = groupsByKey.filter { newGroups[$0.key] == nil }.map(\.value)

        // At the same scale, a group which gained or lost photos (e.g. photos located while the map is shown)
        // keeps its view: only its badge and position change, instead of a new view fading in
        var updated = [LocationPhotoGroup]()
        if mapPointsPerPoint == lastMapPointsPerPoint {
            var groupOfPhoto = [Int64: Int]()
            for (index, group) in removedGroups.enumerated() {
                for photo in group.photos { groupOfPhoto[photo.imageID] = index }
            }
            var reusedIndexes = Set<Int>()
            changedClusters = changedClusters.filter { cluster in
                // The removed group sharing the most photos with the cluster
                var shared = [Int: Int]()
                for photo in cluster.photos {
                    if let index = groupOfPhoto[photo.imageID], reusedIndexes.contains(index) == false {
                        shared[index, default: 0] += 1
                    }
                }
                guard let index = shared.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key })?.key
                else { return true }
                reusedIndexes.insert(index)
                let group = removedGroups[index]
                UIView.animate(withDuration: 0.25) { group.setPhotos(cluster.photos) }
                newGroups[group.key] = group
                updated.append(group)
                return false
            }
            removedGroups = removedGroups.enumerated().filter({ reusedIndexes.contains($0.offset) == false }).map(\.element)
        }
        lastMapPointsPerPoint = mapPointsPerPoint

        let added = changedClusters.map { LocationPhotoGroup(photos: $0.photos) }
        for group in added {
            group.emphasis = emphasis(of: group)
            group.coverImageID = coverImageID(of: group)
            newGroups[group.key] = group
        }
        groupsByKey = newGroups
        mapView.removeAnnotations(removedGroups)
        mapView.addAnnotations(added)
        for group in updated {
            (mapView.view(for: group) as? LocationPhotoAnnotationView)?.updateThumbnail()
        }

        // Groups kept when the highlighted photos change, e.g. when all photos are shown again
        for group in newGroups.values {
            let view = mapView.view(for: group) as? LocationPhotoAnnotationView
            let coverImageID = coverImageID(of: group)
            if group.coverImageID != coverImageID {
                group.coverImageID = coverImageID
                view?.updateThumbnail()
            }
            let emphasis = emphasis(of: group)
            guard group.emphasis != emphasis else { continue }
            group.emphasis = emphasis
            if let view {
                UIView.animate(withDuration: 0.25) { view.applyEmphasis() }
            }
        }
    }

    /// A group containing the photo shown on the map shows its thumbnail, whichever its neighbours are
    private func coverImageID(of group: LocationPhotoGroup) -> Int64? {
        guard groupsHighlightedPhotosApart == false, let highlightedImageIDs else { return nil }
        return group.photos.first(where: { highlightedImageIDs.contains($0.imageID) })?.imageID
    }

    private func emphasis(of group: LocationPhotoGroup) -> LocationPhotoEmphasis {
        guard let highlightedImageIDs else { return .normal }
        return group.photos.contains(where: { highlightedImageIDs.contains($0.imageID) }) ? .highlighted : .dimmed
    }

    /// Views of new groups fade in rather than pop up
    static func fadeIn(_ views: [MKAnnotationView]) {
        for view in views {
            guard let photoView = view as? LocationPhotoAnnotationView else { continue }
            photoView.alpha = 0
            UIView.animate(withDuration: 0.25) { photoView.alpha = photoView.emphasisAlpha }
        }
    }
}

/// The thumbnail of a photo, or of the first photo of a group, with a border in the colour of the background,
/// above an arrow of the same colour pointing to the location. A badge gives the number of photos of a group.
final class LocationPhotoAnnotationView: MKAnnotationView {
    static let side: CGFloat = 48
    private static let arrowSize = CGSize(width: 16, height: 9)
    private static let badgeOverhang: CGFloat = 8
    private let imageView = UIImageView()
    private let arrowLayer = CAShapeLayer()
    private let badgeLabel = UILabel()
    /// Called when no photo of the view has its thumbnail yet, for loading the thumbnails on demand (map of all photos)
    var onNeedsThumbnail: ((LocationPhotoAnnotation) -> Void)?

    /// Margins keeping the thumbnails, which stand above their location, inside the map
    static var framingInsets: UIEdgeInsets {
        let margin: CGFloat = 16
        return UIEdgeInsets(top: side + arrowSize.height + badgeOverhang + margin, left: side / 2 + badgeOverhang + margin,
                            bottom: margin, right: side / 2 + badgeOverhang + margin)
    }

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        let height = Self.side + Self.arrowSize.height
        frame = CGRect(x: 0, y: 0, width: Self.side, height: height)
        // The tip of the arrow is at the location
        centerOffset = CGPoint(x: 0, y: -height / 2)
        // The groups never overlap: MapKit must not hide any of them
        displayPriority = .required
        canShowCallout = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)

        // Arrow below the thumbnail, overlapping its border so that both form one shape
        let arrow = UIBezierPath()
        arrow.move(to: CGPoint(x: (Self.side - Self.arrowSize.width) / 2, y: Self.side - 1))
        arrow.addLine(to: CGPoint(x: (Self.side + Self.arrowSize.width) / 2, y: Self.side - 1))
        arrow.addLine(to: CGPoint(x: Self.side / 2, y: height))
        arrow.close()
        arrowLayer.path = arrow.cgPath
        layer.addSublayer(arrowLayer)

        imageView.frame = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 8
        imageView.layer.borderWidth = 3
        addSubview(imageView)

        // Badge at the top right corner, overhanging the thumbnail
        badgeLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        badgeLabel.textAlignment = .center
        badgeLabel.textColor = .white
        badgeLabel.clipsToBounds = true
        badgeLabel.layer.borderWidth = 2
        badgeLabel.isHidden = true
        addSubview(badgeLabel)
        applyColorPalette()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var annotation: (any MKAnnotation)? {
        didSet {
            updateThumbnail()
        }
    }

    override func prepareForDisplay() {
        super.prepareForDisplay()
        updateThumbnail()
    }

    func updateThumbnail() {
        let group = annotation as? LocationPhotoGroup
        let photos = group?.photos ?? []
        // The cover, e.g. the photo shown on the map, replaces the thumbnail of another photo once loaded
        let cover = group?.cover
        if let cover, cover.thumbnail == nil { onNeedsThumbnail?(cover) }
        if let thumbnail = cover?.thumbnail ?? photos.lazy.compactMap(\.thumbnail).first {
            imageView.image = thumbnail
            imageView.contentMode = .scaleAspectFill
        } else {
            imageView.image = UIImage(systemName: "photo")
            imageView.contentMode = .center
            if cover == nil, let first = photos.first { onNeedsThumbnail?(first) }
        }

        // Number of photos of a group
        badgeLabel.isHidden = photos.count < 2
        if photos.count > 1 {
            badgeLabel.text = photos.count.formatted()
            let height: CGFloat = 22
            let width = max(height, badgeLabel.intrinsicContentSize.width + 12)
            badgeLabel.frame = CGRect(x: Self.side + Self.badgeOverhang - width, y: -Self.badgeOverhang,
                                      width: width, height: height)
            badgeLabel.layer.cornerRadius = height / 2
        }

        applyEmphasis()

        isAccessibilityElement = true
        accessibilityTraits = emphasis == .highlighted ? [.button, .selected] : .button
        let noun = photos.count == 1
            ? String(localized: "singleImage", comment: "Photo")
            : String(localized: "severalImages", comment: "Photos")
        accessibilityLabel = photos.count.formatted() + " " + noun
    }

    /// The border, the arrow and the outline of the badge are drawn by layers: their colour does not follow the palette by itself
    func applyColorPalette() {
        imageView.backgroundColor = PwgColor.background
        imageView.tintColor = PwgColor.rightLabel
        // Not the tint colour, which is the label colour since iOS 26: white on white in dark mode
        badgeLabel.backgroundColor = PwgColor.orange
        badgeLabel.layer.borderColor = PwgColor.background.cgColor
        applyEmphasis()
    }

    // MARK: Emphasis
    private var emphasis: LocationPhotoEmphasis {
        (annotation as? LocationPhotoGroup)?.emphasis ?? .normal
    }

    /// Dimmed groups remain visible, giving the context of the highlighted ones
    var emphasisAlpha: CGFloat {
        emphasis == .dimmed ? 0.6 : 1
    }

    /// Highlighted groups are framed in orange, as the badges, and stand above the others
    func applyEmphasis() {
        let frameColor = emphasis == .highlighted ? PwgColor.orange : PwgColor.background
        imageView.layer.borderColor = frameColor.cgColor
        arrowLayer.fillColor = frameColor.cgColor
        switch emphasis {
        case .normal:       zPriority = .defaultUnselected
        case .highlighted:  zPriority = .max
        case .dimmed:       zPriority = .min
        }
        // Views fading in reach their transparency at the end of the animation
        if alpha > 0 { alpha = emphasisAlpha }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyColorPalette()
    }
}
