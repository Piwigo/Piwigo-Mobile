//
//  AlbumViewController+Map.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 29/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Presents the photos of the cache whose location is known on a map, grouped as in the location panel.
//  The Piwigo API returns the location of a photo only with its details (pwg.images.getInfo):
//  the map shows the photos already loaded, and new ones as they are loaded.
//

import Foundation
import UIKit
import MapKit
import CoreLocation
import CoreData
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit

// MARK: - Map Action
extension AlbumViewController
{
    /// The icon is the globe showing the area where the device is, computed when the menu opens
    func mapAction() -> UIMenuElement {
        return UIDeferredMenuElement.uncached { [weak self] completion in
            let symbolName = LocationMapMode.globeSymbolName(near: AlbumMapViewController.approximateDeviceCoordinate)
            let action = UIAction(title: String(localized: "categoryDiscoverMap_title", comment: "Map"),
                                  image: UIImage(systemName: symbolName),
                                  identifier: UIAction.Identifier("Map")) { [weak self] _ in
                self?.showMap()
            }
            action.accessibilityIdentifier = "Map"
            completion([action])
        }
    }

    /// Also called by the Home Screen quick action, which shows the map without animation
    @MainActor
    func showMap(animated: Bool = true) {
        push(AlbumMapViewController(), animated: animated)
    }

    /// Presents a new map. Preparing it takes a time proportional to the number of photos and to the speed of the device
    /// (4.8 s for 1,156 photos on an iPhone 6s, 0.2 s on an iPhone 16 Pro), during which the main thread is busy:
    /// when the time predicted from the last opening exceeds a threshold, a HUD tells the user that the map is coming.
    @MainActor
    private func push(_ mapVC: AlbumMapViewController, animated: Bool) {
        guard let navController = navigationController else { return }
        let photoCount = AlbumMapViewController.cachedPhotoCount(in: mainContext)
        /// Without a measure, the device is assumed slow: the HUD appears above 300 photos and the first opening calibrates it
        let secondsPerPhoto = AlbumVars.shared.mapSecondsPerPhoto > 0 ? AlbumVars.shared.mapSecondsPerPhoto : 0.001
        let showsHUD = Double(photoCount) * secondsPerPhoto > 0.3
        mapVC.onPrepared = { [weak self] seconds in
            // The cost per photo is measured when it is meaningful, i.e. not dominated by the fixed cost of MapKit
            if photoCount >= 50 {
                AlbumVars.shared.mapSecondsPerPhoto = seconds / Double(photoCount)
            }
            if showsHUD { Task { await self?.hideHUD() } }
        }
        guard showsHUD else {
            mapVC.startPreparation()
            navController.pushViewController(mapVC, animated: animated)
            return
        }
        // The map is pushed once the HUD is shown: the main thread is busy until the map is prepared
        showHUD(withTitle: String(localized: "categoryDiscoverMap_preparing", comment: "Preparing Map…")) {
            mapVC.startPreparation()
            navController.pushViewController(mapVC, animated: animated)
        }
    }

    /// Proposed when photos of this album whose location is known are in cache, which is checked when the menu opens
    func showOnMapMenu() -> UIMenuElement? {
        guard categoryId != pwgSmartAlbum.root.rawValue, categoryId != pwgSmartAlbum.search.rawValue
        else { return nil }
        let deferred = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self, let photos = geotaggedPhotos(), let first = photos.values.first
            else { completion([]); return }
            let action = UIAction(title: String(localized: "imageOptions_showOnMap", comment: "Show on Map"),
                                  image: UIImage(systemName: LocationMapMode.globeSymbolName(near: first))) { [weak self] _ in
                self?.showOnMap(photos)
            }
            action.accessibilityIdentifier = "org.piwigo.album.showOnMap"
            completion([action])
        }
        return UIMenu(title: "", identifier: UIMenu.Identifier("org.piwigo.album.showOnMap"),
                      options: .displayInline, children: [deferred])
    }

    /// Locations of the photos of this album and of its sub-albums in cache by photo ID, or nil if none is known
    private func geotaggedPhotos() -> [Int64: CLLocationCoordinate2D]? {
        let albumIDs = albumProvider.getIDsOfAlbumAndSubAlbums(withID: categoryId, inContext: mainContext)
        let fetchRequest = NSFetchRequest<NSDictionary>(entityName: "Image")
        fetchRequest.resultType = .dictionaryResultType
        // The identifier keeps photos taken at the same place apart: identical rows are merged by the join with the albums
        fetchRequest.propertiesToFetch = [#keyPath(Image.pwgID), #keyPath(Image.latitude), #keyPath(Image.longitude)]
        // The cache keeps a copy of each album per user account: only those of the current user are considered
        fetchRequest.predicate = NSPredicate(format: """
            SUBQUERY(albums, $album, $album.pwgID IN %@ AND $album.user.username == %@ \
            AND $album.user.server.path == %@).@count > 0 AND latitude != 0 AND longitude != 0
            """, albumIDs, ServerVars.shared.username, ServerVars.shared.serverPath)
        var photos = [Int64: CLLocationCoordinate2D]()
        for values in (try? mainContext.fetch(fetchRequest)) ?? [] {
            guard let imageID = values[#keyPath(Image.pwgID)] as? Int64,
                  let latitude = values[#keyPath(Image.latitude)] as? Double,
                  let longitude = values[#keyPath(Image.longitude)] as? Double
            else { continue }
            let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            if CLLocationCoordinate2DIsValid(coordinate) { photos[imageID] = coordinate }
        }
        return photos.isEmpty ? nil : photos
    }

    /// Returns to the map if it is already in the stack, otherwise presents it above this album
    @MainActor
    private func showOnMap(_ photos: [Int64: CLLocationCoordinate2D]) {
        guard let navController = navigationController else { return }
        let coordinates = Array(photos.values), imageIDs = Set(photos.keys)
        if let mapVC = navController.viewControllers.last(where: { $0 is AlbumMapViewController }) as? AlbumMapViewController {
            mapVC.focus(on: coordinates, highlighting: imageIDs)
            navController.popToViewController(mapVC, animated: true)
        } else {
            let mapVC = AlbumMapViewController()
            mapVC.focus(on: coordinates, highlighting: imageIDs)
            push(mapVC, animated: true)
        }
    }
}


// MARK: - Map of the Photos
final class AlbumMapViewController: UIViewController
{
    private let mapView = MKMapView()
    private var mapModeButton: UIButton?
    private var mapModeBarButton: UIBarButtonItem?
    private lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext
    private var images: NSFetchedResultsController<Image>!
    private let thumbnailSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb

    /// Photos on the map, shown in groups, and their data
    private var annotationsByID = [Int64: LocationPhotoAnnotation]()
    private lazy var grouper = LocationPhotoGrouper(mapView: mapView)
    private var photosByID = [Int64: LocationPanelPhoto]()
    /// The URL of a thumbnail is only built when it is loaded: building those of all photos took 0.8 s
    /// for 12,000 photos on an iPhone 16 Pro, delaying the opening of the map
    private var objectIDsByID = [Int64: NSManagedObjectID]()
    /// Thumbnails are loaded when their annotation views appear
    private var requestedThumbnailIDs = Set<Int64>()
    private let annotationViews = NSHashTable<LocationPhotoAnnotationView>.weakObjects()

    /// The photos are framed once the size of the map is known
    private var needsFramingPhotos = true
    private var framedMapSize: CGSize?
    /// Locations of the photos to show instead of all photos, e.g. when the map is opened from an image or an album
    private var focusedPoints: [MKMapPoint]?
    /// Photos of the album or the photo shown with the command Show on Map: their groups are highlighted
    private var highlightedImageIDs: Set<Int64>?
    /// The subtitle counts the photos of the album shown with the command Show on Map instead of those of the cache
    private var showsAlbum = false
    /// A banner tells once that more photos will appear while the background tasks complete the cache
    private var isLocatingPhotos = false
    private var didShowLocatingBanner = false
    private weak var locatingBanner: UIView?
    /// A map already shown below other views zooms to the photos once it appears, instead of jumping to them
    private var animatesFocus = false
    /// Called once, when the photos are framed for the first time, i.e. when the map is prepared,
    /// with the seconds elapsed since startPreparation()
    var onPrepared: ((TimeInterval) -> Void)?
    private var preparationStart = CFAbsoluteTimeGetCurrent()

    func startPreparation() {
        preparationStart = CFAbsoluteTimeGetCurrent()
    }

    /// Number of photos which the map loads, i.e. the photos of the cache whose location is known
    static func cachedPhotoCount(in context: NSManagedObjectContext) -> Int {
        let fetchRequest = Image.fetchRequest()
        fetchRequest.predicate = geotaggedPredicate(in: context)
        return (try? context.count(for: fetchRequest)) ?? 0
    }

    /// Photos of the current account whose location is known. With the account predicate, the count is answered
    /// by the index byServerLocationIndex alone, and the photos are fetched without reading the other images
    /// (1.9 s → a few ms for the count on an iPad Pro 2018 with 40,000 images in cache).
    static func geotaggedPredicate(in context: NSManagedObjectContext) -> NSPredicate {
        return NSCompoundPredicate(andPredicateWithSubpredicates: [
            ImageProvider().accountPredicate(inContext: context),
            NSPredicate(format: "latitude != 0 AND longitude != 0")
        ])
    }

    /// Whether photos of the cache may still appear on the map: albums whose images were never listed,
    /// or images whose details were never fetched (see the background tasks image listing and image details).
    /// Once both are complete, photos missing from the map have no location, e.g. their metadata were stripped.
    nonisolated static func isLocatingPhotos(in context: NSManagedObjectContext) -> Bool {
        return context.performAndWait {
            let serverPath = ServerVars.shared.serverPath, username = ServerVars.shared.username

            // Images whose details were never fetched
            let imageRequest = Image.fetchRequest()
            imageRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "server.path == %@", serverPath),
                NSPredicate(format: "ANY users.username == %@", username),
                NSPredicate(format: "fileSize == 0")
            ])
            imageRequest.fetchLimit = 1
            if ((try? context.count(for: imageRequest)) ?? 0) > 0 { return true }

            // Albums having less than half of their images in cache (criterion of AlbumProvider.getAlbumsMissingImages)
            let albumRequest = Album.fetchRequest()
            albumRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "user.server.path == %@", serverPath),
                NSPredicate(format: "user.username == %@", username),
                NSPredicate(format: "pwgID > 0 AND nbImages > 0"),
                NSPredicate(format: "images.@count == 0 OR images.@count < nbImages / 2")
            ])
            albumRequest.fetchLimit = 1
            return ((try? context.count(for: albumRequest)) ?? 0) > 0
        }
    }

    private func didPrepare() {
        guard let onPrepared else { return }
        self.onPrepared = nil
        onPrepared(CFAbsoluteTimeGetCurrent() - preparationStart)
    }

    /// Location of the device if known, otherwise a longitude deduced from the time zone, for choosing the globe icon
    static var approximateDeviceCoordinate: CLLocationCoordinate2D? {
        let manager = CLLocationManager()
        if [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus),
           let coordinate = manager.location?.coordinate {
            return coordinate
        }
        // 15° of longitude per hour of offset
        let longitude = Double(TimeZone.current.secondsFromGMT()) / 240
        return CLLocationCoordinate2D(latitude: 1, longitude: longitude)
    }


    /// Shows the photo taken at the given location at a scale where streets can be seen, highlighting its group.
    /// Applied when the map appears, also when it already exists below other views.
    func focus(on coordinate: CLLocationCoordinate2D, highlighting imageID: Int64) {
        focus(on: [coordinate], highlighting: [imageID], isAlbum: false)
    }

    /// Shows the photos taken at the given locations, or their largest group if they are too far apart,
    /// highlighting the groups of the photos of the album.
    /// Applied when the map appears, also when it already exists below other views.
    func focus(on coordinates: [CLLocationCoordinate2D], highlighting imageIDs: Set<Int64>, isAlbum: Bool = true) {
        guard coordinates.isEmpty == false else { return }
        focusedPoints = coordinates.map { MKMapPoint($0) }
        highlightedImageIDs = imageIDs
        showsAlbum = isAlbum
        grouper.highlightedImageIDs = imageIDs
        grouper.groupsHighlightedPhotosApart = isAlbum
        if isViewLoaded { updateSubtitle() }
        if isViewLoaded, needsFramingPhotos == false {
            animatesFocus = true
        } else {
            needsFramingPhotos = true
            framedMapSize = nil
        }
    }


    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "categoryDiscoverMap_title", comment: "Map")

        // Map on the whole screen
        // The map starts with the size of the view: created with a zero size, MapKit may not draw its tiles
        mapView.frame = view.bounds
        mapView.translatesAutoresizingMaskIntoConstraints = false
        mapView.delegate = self
        mapView.isPitchEnabled = false
        mapView.showsCompass = false
        mapView.register(LocationPhotoAnnotationView.self,
                         forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
        view.addSubview(mapView)
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: view.topAnchor),
            mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        configureMapModeButton()

        // Photos of the cache whose location is known
        let fetchRequest = Image.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Image.pwgID), ascending: true)]
        fetchRequest.predicate = Self.geotaggedPredicate(in: mainContext)
        /// The identifiers of the photos are then fetched from the index byServerLocationIndex,
        /// and the photos are read in batches, i.e. only the rows of the photos which are located
        fetchRequest.fetchBatchSize = 200
        images = NSFetchedResultsController(fetchRequest: fetchRequest, managedObjectContext: mainContext,
                                            sectionNameKeyPath: nil, cacheName: nil)
        unsafe images.delegate = self
        try? images.performFetch()
        updateAnnotations()

        applyColorPalette()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The map stays below the albums opened from it: restore its navigation bar when returning to it
        applyColorPalette()
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        // The background tasks run while the app is inactive: the cache can only be completed between two appearances
        checkLocatingPhotos()
    }

    /// Checks in the background whether photos of the cache may still appear on the map
    private func checkLocatingPhotos() {
        Task.detached(priority: .userInitiated) { [weak self] in
            let isLocating = AlbumMapViewController.isLocatingPhotos(in: DataController.shared.newTaskContext())
            await self?.didCheckLocatingPhotos(isLocating)
        }
    }

    private func didCheckLocatingPhotos(_ isLocating: Bool) {
        isLocatingPhotos = isLocating
        showLocatingBannerIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        locatingBanner?.removeFromSuperview()
        NotificationCenter.default.removeObserver(self, name: Notification.Name.pwgPaletteChanged, object: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The photos are framed again whenever the size of the map changes before it appears
        if needsFramingPhotos, mapView.bounds.isEmpty == false, mapView.bounds.size != framedMapSize {
            framePhotos()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if needsFramingPhotos, mapView.bounds.size != framedMapSize {
            framePhotos()
        }
        needsFramingPhotos = photosByID.isEmpty
        didPrepare()
        if animatesFocus {
            animatesFocus = false
            framePhotosSmoothly()
        }
        showLocatingBannerIfNeeded()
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
        mapView.tintColor = PwgColor.tintColor
        for annotationView in annotationViews.allObjects {
            annotationView.applyColorPalette()
        }
    }


    // MARK: - Map Mode
    private var mapMode: LocationMapMode {
        return LocationMapMode(rawValue: ImageVars.shared.locationMapMode) ?? .explore
    }

    /// Since iOS 26, a button of the navigation bar at the right of the title, the compass below it at the top right
    /// of the map. Before, a button over the map as in the location panel, with the compass below it.
    private func configureMapModeButton() {
        let compass = MKCompassButton(mapView: mapView)
        compass.compassVisibility = .adaptive
        compass.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(compass)

        if #available(iOS 26.0, *) {
            let barButton = UIBarButtonItem(image: nil, menu: nil)
            barButton.accessibilityLabel = String(localized: "locationMapMode_title", comment: "Map Mode")
            barButton.accessibilityIdentifier = "mapModeButton"
            navigationItem.rightBarButtonItem = barButton
            mapModeBarButton = barButton
            NSLayoutConstraint.activate([
                compass.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
                compass.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16)
            ])
        } else {
            let button = UIButton(type: .system)
            var configuration = UIButton.Configuration.plain()
            configuration.background.backgroundColor = .secondarySystemBackground
            configuration.background.cornerRadius = 10
            button.configuration = configuration
            button.showsMenuAsPrimaryAction = true
            button.accessibilityLabel = String(localized: "locationMapMode_title", comment: "Map Mode")
            button.accessibilityIdentifier = "mapModeButton"
            button.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(button)
            mapModeButton = button
            NSLayoutConstraint.activate([
                button.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
                button.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
                compass.topAnchor.constraint(equalTo: button.bottomAnchor, constant: 12),
                compass.centerXAnchor.constraint(equalTo: button.centerXAnchor)
            ])
        }
        mapMode.apply(to: mapView)
        updateMapModeMenu()
    }

    /// The icon of the current mode; the satellite icon follows the area at the centre of the map
    private func updateMapModeIcon() {
        let image = UIImage(systemName: mapMode.symbolName(near: mapView.centerCoordinate))
        mapModeBarButton?.image = image
        mapModeButton?.configuration?.image = image
    }

    private func updateMapModeMenu() {
        updateMapModeIcon()
        let actions = LocationMapMode.allCases.map { mode in
            UIAction(title: mode.title, image: UIImage(systemName: mode.symbolName(near: mapView.centerCoordinate)),
                     state: mode == mapMode ? .on : .off) { [weak self] _ in
                guard let self else { return }
                ImageVars.shared.locationMapMode = mode.rawValue
                mode.apply(to: mapView)
                updateMapModeMenu()
            }
        }
        let menu = UIMenu(title: String(localized: "locationMapMode_title", comment: "Map Mode"),
                          options: .singleSelection, children: actions)
        mapModeBarButton?.menu = menu
        mapModeButton?.menu = menu
    }

    // MARK: - Photos
    /// The annotations follow the photos of the cache: photos loaded while the map is shown appear on it
    private func updateAnnotations() {
        var newPhotos = [Int64: LocationPanelPhoto]()
        var newObjectIDs = [Int64: NSManagedObjectID]()
        for image in images.fetchedObjects ?? [] {
            let coordinate = CLLocationCoordinate2D(latitude: image.latitude, longitude: image.longitude)
            guard CLLocationCoordinate2DIsValid(coordinate) else { continue }
            newPhotos[image.pwgID] = LocationPanelPhoto(imageID: image.pwgID, coordinate: coordinate,
                                                        thumbnailURL: nil, thumbnailSize: thumbnailSize,
                                                        serverID: image.server?.uuid, fileSize: image.fileSize)
            newObjectIDs[image.pwgID] = image.objectID
        }
        objectIDsByID = newObjectIDs

        // Photos removed or moved
        for (imageID, annotation) in annotationsByID {
            if let photo = newPhotos[imageID],
               photo.coordinate.latitude == annotation.coordinate.latitude,
               photo.coordinate.longitude == annotation.coordinate.longitude {
                continue
            }
            annotationsByID[imageID] = nil
            requestedThumbnailIDs.remove(imageID)
        }

        // Photos added or moved
        for (imageID, photo) in newPhotos where annotationsByID[imageID] == nil {
            annotationsByID[imageID] = LocationPhotoAnnotation(photo)
        }

        // The groups follow, once the map shows the photos
        photosByID = newPhotos
        grouper.setPhotos(Array(annotationsByID.values))
        updateSubtitle()
    }

    /// Number of photos of the cache shown on the map, e.g. "28 geotagged photos in cache", also when there is none,
    /// or of the album shown with the command Show on Map, e.g. "3 geotagged photos in album"
    private func updateSubtitle() {
        let subtitle: String
        if showsAlbum, let highlightedImageIDs {
            subtitle = String.localizedStringWithFormat(
                String(localized: "categoryDiscoverMap_inAlbum", comment: "%lld geotagged photos in album"),
                Int64(highlightedImageIDs.count))
        } else {
            subtitle = String.localizedStringWithFormat(
                String(localized: "categoryDiscoverMap_cached", comment: "%lld geotagged photos in cache"),
                Int64(photosByID.count))
        }
        if #available(iOS 26.0, *) {
            navigationItem.titleView = glassTitleView(withTitle: title ?? "", subtitle: subtitle)
        } else {
            navigationItem.titleView = titleView(withTitle: title ?? "", subtitle: subtitle)
        }
    }

    /// Since iOS 26, the bar is transparent and does not blur the map: the title and the subtitle float on glass,
    /// like the button of the map modes. Tapping the capsule shows all the photos again.
    @available(iOS 26.0, *)
    private func glassTitleView(withTitle title: String, subtitle: String) -> UIView {
        let stack = titleView(withTitle: title, subtitle: subtitle)
        (stack as? UIStackView)?.arrangedSubviews.first.flatMap { $0 as? UILabel }?.textColor = .label
        (stack as? UIStackView)?.arrangedSubviews.last.flatMap { $0 as? UILabel }?.textColor = .secondaryLabel
        (stack as? UIStackView)?.arrangedSubviews.last?.isHidden = subtitle.isEmpty
        stack.isAccessibilityElement = false
        stack.translatesAutoresizingMaskIntoConstraints = false

        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        let capsule = UIVisualEffectView(effect: glass)
        capsule.cornerConfiguration = .capsule()
        capsule.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: capsule.contentView.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor, constant: -18)
        ])
        capsule.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(showAllPhotos)))
        // The navigation bar sizes its title view with its frame: a zero frame conflicts with the margins of the labels
        capsule.frame = CGRect(origin: .zero,
                               size: capsule.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize))
        capsule.isAccessibilityElement = true
        capsule.accessibilityLabel = subtitle.isEmpty ? title : title + ", " + subtitle
        capsule.accessibilityTraits = [.header, .button]
        return capsule
    }

    /// The map shows all the photos again
    @objc private func showAllPhotos() {
        guard photosByID.isEmpty == false else { return }
        focusedPoints = nil
        highlightedImageIDs = nil
        showsAlbum = false
        grouper.highlightedImageIDs = nil
        updateSubtitle()
        framePhotosSmoothly()
    }

    /// The area is found as when the map is first shown, then reached smoothly from the current one.
    /// framePhotos() tries several areas before finding one MapKit can show: animating them would show each of them.
    private func framePhotosSmoothly() {
        let currentRect = mapView.visibleMapRect
        framePhotos()
        let targetRect = mapView.visibleMapRect
        mapView.setVisibleMapRect(currentRect, animated: false)
        mapView.setVisibleMapRect(targetRect, animated: true)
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
        // Long translations on small screens: slightly smaller rather than truncated
        subtitleLabel.adjustsFontSizeToFitWidth = true
        subtitleLabel.minimumScaleFactor = 0.8
        for label in [titleLabel, subtitleLabel] {
            label.textAlignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.adjustsFontForContentSizeCategory = true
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

    // MARK: - Locating Banner
    /// Banner at the bottom of the map, shown once after the map appears while photos may still appear on it,
    /// hidden after a few seconds or when tapped. It gives no number of photos to come: many photos have no location.
    private func showLocatingBannerIfNeeded() {
        guard isLocatingPhotos, showsAlbum == false, didShowLocatingBanner == false,
              view.window != nil, locatingBanner == nil
        else { return }
        didShowLocatingBanner = true

        let message = String(localized: "categoryDiscoverMap_locating",
                             comment: "More photos will appear as their details are retrieved.")
        let label = UILabel()
        label.text = message
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false

        let banner: UIVisualEffectView
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            banner = UIVisualEffectView(effect: glass)
            banner.cornerConfiguration = .uniformCorners(radius: 20)
        } else {
            banner = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
            banner.layer.cornerRadius = 14
            banner.clipsToBounds = true
        }
        banner.translatesAutoresizingMaskIntoConstraints = false
        banner.contentView.addSubview(label)
        banner.isAccessibilityElement = true
        banner.accessibilityLabel = message
        banner.accessibilityTraits = .staticText
        banner.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(hideLocatingBanner)))
        banner.alpha = 0
        view.addSubview(banner)

        // Above the legal mentions of MapKit, at most as wide as a table view cell
        let guide = view.safeAreaLayoutGuide
        let maxWidth = banner.widthAnchor.constraint(lessThanOrEqualToConstant: 340)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: banner.contentView.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: banner.contentView.bottomAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: banner.contentView.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: banner.contentView.trailingAnchor, constant: -16),
            banner.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            banner.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 16),
            banner.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -40),
            maxWidth
        ])
        locatingBanner = banner

        UIView.animate(withDuration: 0.3) { banner.alpha = 1 }
        // VoiceOver users hear the message, and get more time before it disappears
        unsafe UIAccessibility.post(notification: .announcement, argument: message)
        let delay: TimeInterval = unsafe UIAccessibility.isVoiceOverRunning ? 10 : 5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.hideLocatingBanner()
        }
    }

    @objc private func hideLocatingBanner() {
        guard let banner = locatingBanner else { return }
        locatingBanner = nil
        UIView.animate(withDuration: 0.3) {
            banner.alpha = 0
        } completion: { _ in
            banner.removeFromSuperview()
        }
    }

    /// Thumbnails from the cache, or downloaded as in the album, when a view without thumbnail appears
    private func loadThumbnail(ofImageWithID imageID: Int64) {
        guard requestedThumbnailIDs.contains(imageID) == false, let photo = photosByID[imageID],
              let objectID = objectIDsByID[imageID],
              let image = (try? mainContext.existingObject(with: objectID)) as? Image else { return }
        requestedThumbnailIDs.insert(imageID)
        let thumbnailURL = image.url(forMaxSize: photo.thumbnailSize)
        let scale = max(traitCollection.displayScale, 1)
        let pixelSize = CGSize(width: LocationPhotoAnnotationView.side * scale, height: LocationPhotoAnnotationView.side * scale)
        Task { [weak self] in
            await ImageDownloader.shared.getImage(withID: imageID, ofSize: photo.thumbnailSize, type: .image,
                                                  atURL: thumbnailURL, fromServer: photo.serverID,
                                                  fileSize: photo.fileSize) { fileURL in
                let thumbnail = ImageUtilities.downsample(imageAt: fileURL, to: pixelSize, for: .image)
                Task { @MainActor in self?.setThumbnail(thumbnail, ofImageWithID: imageID) }
            } failure: { @Sendable [weak self] _ in
                // A later appearance of its view tries again
                Task { @MainActor in self?.requestedThumbnailIDs.remove(imageID) }
            }
        }
    }

    private func setThumbnail(_ thumbnail: UIImage, ofImageWithID imageID: Int64) {
        guard let annotation = annotationsByID[imageID] else { return }
        annotation.thumbnail = thumbnail
        // Views of the photo and of the groups which contain it
        for annotationView in annotationViews.allObjects {
            annotationView.updateThumbnail()
        }
    }

    /// The scale shows where all photos were taken; if they are too far apart, the largest group is centred
    private func framePhotos() {
        framedMapSize = mapView.bounds.size
        // The groups are computed for the area finally shown, not for the default one of MapKit
        defer {
            grouper.isEnabled = true
            grouper.update()
            didPrepare()
        }
        if let focusedPoints {
            frame(focusedPoints, zoomingOnLargestGroup: true)
        } else {
            frame(photosByID.values.map { MKMapPoint($0.coordinate) }, zoomingOnLargestGroup: false)
        }
    }

    /// Shows the given points; when too far apart, the largest group is centred at the widest scale,
    /// or framed at the scale showing all its photos.
    private func frame(_ points: [MKMapPoint], zoomingOnLargestGroup: Bool) {
        guard let first = points.first else { return }
        var rect = points.reduce(MKMapRect(origin: first, size: MKMapSize())) {
            $0.union(MKMapRect(origin: $1, size: MKMapSize()))
        }
        // Photos taken a few metres apart: a scale where streets can be seen
        let minSide = 500 * MKMapPointsPerMeterAtLatitude(rect.origin.coordinate.latitude)
        rect = rect.insetBy(dx: -max(0, minSide - rect.size.width) / 2, dy: -max(0, minSide - rect.size.height) / 2)
        let insets = framingInsets
        let photosRect = rect
        mapView.setVisibleMapRect(rect, edgePadding: insets, animated: false)

        // MapKit adopts the nearest scale it supports, which may hide the photos at the edges: zoom out until all are seen
        for _ in 0..<4 where mapView.visibleMapRect.contains(photosRect) == false {
            rect = rect.insetBy(dx: -rect.size.width * 0.25, dy: -rect.size.height * 0.25)
            // A rect larger than the world leaves MapKit beyond its widest scale: no tiles are drawn, no zoom possible
            rect = rect.intersection(MKMapRect.world)
            mapView.setVisibleMapRect(rect, edgePadding: insets, animated: false)
        }
        guard mapView.visibleMapRect.contains(photosRect) == false else { return }

        // Too far apart for the widest scale MapKit supports: the largest group of photos is centred
        let visible = mapView.visibleMapRect, bounds = mapView.bounds.size
        let innerWidth = bounds.width - insets.left - insets.right, innerHeight = bounds.height - insets.top - insets.bottom
        guard innerWidth > 0, innerHeight > 0 else { return }
        let window = MKMapSize(width: visible.size.width * innerWidth / bounds.width,
                               height: visible.size.height * innerHeight / bounds.height)
        if zoomingOnLargestGroup {
            let largest = Self.largestGroup(of: points, fittingIn: window)
            if largest.isEmpty == false, largest.count < points.count {
                frame(largest, zoomingOnLargestGroup: false)
            }
        } else {
            let largest = Self.largestGroup(of: points, fittingIn: window)
            let rect = largest.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize())) }
            guard rect.isNull == false else { return }
            mapView.setCenter(MKMapPoint(x: rect.midX, y: rect.midY).coordinate, animated: false)
        }
    }

    /// Points of the largest group fitting in the window, found in a time proportional to the number of points:
    /// the points are counted in cells a quarter of the window wide and high, and the block of 4 × 4 cells
    /// holding the most points is retained. Testing every point against every other one, as the first group
    /// of LocationPanelViewController.groups() does, took 13 s for 12,000 photos on an iPhone 16 Pro.
    private static func largestGroup(of points: [MKMapPoint], fittingIn window: MKMapSize) -> [MKMapPoint] {
        guard points.isEmpty == false, window.width > 0, window.height > 0 else { return points }
        struct Cell: Hashable {
            let column: Int, row: Int
        }
        let steps = 4
        let cellWidth = window.width / Double(steps), cellHeight = window.height / Double(steps)
        func cell(of point: MKMapPoint) -> Cell {
            Cell(column: Int((point.x / cellWidth).rounded(.down)), row: Int((point.y / cellHeight).rounded(.down)))
        }

        var countByCell = [Cell: Int]()
        for point in points {
            countByCell[cell(of: point), default: 0] += 1
        }
        // Blocks of cells, identified by their top-left cell: a block is as wide and high as the window
        var countByBlock = [Cell: Int]()
        for (cell, count) in countByCell {
            for column in (cell.column - steps + 1)...cell.column {
                for row in (cell.row - steps + 1)...cell.row {
                    countByBlock[Cell(column: column, row: row), default: 0] += count
                }
            }
        }
        // The same block is retained at each opening when several hold as many points
        guard let best = countByBlock.max(by: {
            ($0.value, -$0.key.column, -$0.key.row) < ($1.value, -$1.key.column, -$1.key.row)
        })?.key else { return points }
        let columns = best.column..<(best.column + steps), rows = best.row..<(best.row + steps)
        return points.filter {
            let cell = cell(of: $0)
            return columns.contains(cell.column) && rows.contains(cell.row)
        }
    }

    /// Margins keeping the thumbnails inside the part of the map which is not under the bars
    private var framingInsets: UIEdgeInsets {
        let insets = LocationPhotoAnnotationView.framingInsets, safeArea = view.safeAreaInsets
        return UIEdgeInsets(top: insets.top + safeArea.top, left: insets.left + safeArea.left,
                            bottom: insets.bottom + safeArea.bottom, right: insets.right + safeArea.right)
    }


    // MARK: - Groups of Photos
    /// A group whose photos share an album presents it. Otherwise, the map zooms in on the group until
    /// its photos share an album; photos which no zoom separates let the user choose among their albums.
    private func didSelect(_ photos: [LocationPhotoAnnotation], from sourceView: UIView) {
        let imageIDs = Set(photos.map(\.imageID))
        let groupImages = (images.fetchedObjects ?? []).filter { imageIDs.contains($0.pwgID) }
        guard groupImages.isEmpty == false else { return }

        // Albums of each photo, smart albums excluded. The cache keeps a copy of each album per user account
        /// and a photo is linked to the copies of all accounts: only those of the current user are kept.
        let albumsOfImages = groupImages.map { image in
            Set((image.albums ?? []).filter { album in
                album.pwgID > Int32.zero && album.user?.username == ServerVars.shared.username
                    && album.user?.server?.path == ServerVars.shared.serverPath
            })
        }
        let orphans = zip(groupImages, albumsOfImages).filter { $0.1.isEmpty }.map(\.0)

        // Photos belonging to no album
        if orphans.count == groupImages.count {
            showOrphans(orphans)
            return
        }

        // Photos sharing at least one album
        if orphans.isEmpty, let first = albumsOfImages.first {
            let commonAlbums = albumsOfImages.dropFirst().reduce(first) { $0.intersection($1) }
            if commonAlbums.count == 1, let album = commonAlbums.first {
                goToAlbum(album)
                return
            }
            if commonAlbums.isEmpty == false {
                chooseAlbum(among: commonAlbums, orphans: [], from: sourceView)
                return
            }
        }

        // Photos of different albums: zoom in while it separates them
        if zoomIn(on: photos) { return }

        // Photos taken at the same place
        let allAlbums = albumsOfImages.reduce(Set<Album>()) { $0.union($1) }
        chooseAlbum(among: allAlbums, orphans: orphans, from: sourceView)
    }

    /// - Returns: false when the map already shows the group at the scale where streets can be seen
    private func zoomIn(on photos: [LocationPhotoAnnotation]) -> Bool {
        guard let first = photos.first else { return false }
        var rect = photos.reduce(MKMapRect(origin: MKMapPoint(first.coordinate), size: MKMapSize())) {
            $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize()))
        }
        let minSide = 200 * MKMapPointsPerMeterAtLatitude(rect.origin.coordinate.latitude)
        rect = rect.insetBy(dx: -max(0, minSide - rect.size.width) / 2, dy: -max(0, minSide - rect.size.height) / 2)
        let insets = framingInsets
        let target = mapView.mapRectThatFits(rect, edgePadding: insets)
        guard target.size.width < mapView.visibleMapRect.size.width * 0.8 else { return false }
        mapView.setVisibleMapRect(rect, edgePadding: insets, animated: true)
        return true
    }

    /// The albums of the photos, and the album of orphans if some belong to no album
    private func chooseAlbum(among albums: Set<Album>, orphans: [Image], from sourceView: UIView) {
        let alert = UIAlertController(title: String(localized: "imageOptions_goToAlbum", comment: "Go To Album…"),
                                      message: nil, preferredStyle: .actionSheet)
        for album in albums.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            alert.addAction(UIAlertAction(title: album.name, style: .default) { [weak self] _ in
                self?.goToAlbum(album)
            })
        }
        if orphans.isEmpty == false {
            alert.addAction(UIAlertAction(title: pwgSmartAlbum.orphans.name, style: .default) { [weak self] _ in
                self?.showOrphans(orphans)
            })
        }
        alert.addAction(UIAlertAction(title: Localized.cancel, style: .cancel))
        alert.view.tintColor = PwgColor.tintColor
        alert.popoverPresentationController?.sourceView = sourceView
        alert.popoverPresentationController?.sourceRect = sourceView.bounds
        present(alert, animated: true) {
            alert.view.tintColor = PwgColor.tintColor
        }
    }

    /// Presents the album above its parent albums, as the command Go To Album… does,
    /// and keeps the map below them so that the user can return to it
    private func goToAlbum(_ album: Album) {
        guard let navController = navigationController,
              let rootAlbumVC = navController.viewControllers.first as? AlbumViewController
        else { return }
        let path = album.upperIds.components(separatedBy: ",").compactMap({ Int32($0) }).filter({ $0 > Int32.zero })
        let albumVCs = path.map { AlbumViewController.instantiate(forAlbumWithID: $0) }
        navController.setViewControllers([rootAlbumVC, self] + albumVCs, animated: true)
    }

    /// The album of orphans contains the photos of the group which belong to no album
    private func showOrphans(_ orphans: [Image]) {
        guard let navController = navigationController,
              let rootAlbumVC = navController.viewControllers.first as? AlbumViewController,
              let orphansAlbum = try? AlbumProvider().getOrCreateAlbum(withID: pwgSmartAlbum.orphans.rawValue,
                                                                       inContext: mainContext)
        else { return }
        orphansAlbum.removeFromImages(orphansAlbum.images ?? [])
        orphansAlbum.addToImages(Set(orphans))
        orphansAlbum.nbImages = Int64(orphans.count)
        orphansAlbum.totalNbImages = Int64(orphans.count)
        mainContext.saveIfNeeded()

        let orphansVC = AlbumViewController.instantiate(forAlbumWithID: pwgSmartAlbum.orphans.rawValue)
        navController.setViewControllers([rootAlbumVC, self, orphansVC], animated: true)
    }
}


// MARK: - MKMapViewDelegate
extension AlbumMapViewController: MKMapViewDelegate
{
    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        guard annotation is LocationPhotoGroup else { return nil }
        let annotationView = mapView.dequeueReusableAnnotationView(
            withIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier, for: annotation)
        if let photoView = annotationView as? LocationPhotoAnnotationView {
            annotationViews.add(photoView)
            photoView.onNeedsThumbnail = { [weak self] photo in
                self?.loadThumbnail(ofImageWithID: photo.imageID)
            }
            photoView.updateThumbnail()
        }
        return annotationView
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        defer { mapView.deselectAnnotation(view.annotation, animated: false) }
        if let group = view.annotation as? LocationPhotoGroup {
            didSelect(group.photos, from: view)
        }
    }

    func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
        LocationPhotoGrouper.fadeIn(views)
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        // Groups for the new scale and area
        grouper.update()
        // The satellite icon follows the area at the centre of the map
        if mapMode == .satellite {
            updateMapModeIcon()
        }
    }
}


// MARK: - NSFetchedResultsControllerDelegate
extension AlbumMapViewController: @MainActor NSFetchedResultsControllerDelegate
{
    func controllerDidChangeContent(_ controller: NSFetchedResultsController<any NSFetchRequestResult>) {
        updateAnnotations()
        // The first photos loaded while the map is empty are framed
        if needsFramingPhotos, photosByID.isEmpty == false, view.window != nil {
            needsFramingPhotos = false
            framePhotos()
        }
    }
}
