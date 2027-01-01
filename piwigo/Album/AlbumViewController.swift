//
//  AlbumViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 04/05/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import CoreData
import Foundation
import MessageUI
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

enum pwgImageAction {
    case edit, syncMetadata, delete, share
    case copyImages, moveImages
    case favorite, unfavorite
    case rotateImagesLeft, rotateImagesRight
}

@MainActor
protocol AlbumViewControllerDelegate: NSObjectProtocol {
    func didSelectCurrentCounter(value: Int64)
}

final class AlbumViewController: UIViewController
{
    weak var albumDelegate: (any AlbumViewControllerDelegate)?

    @IBOutlet weak var noAlbumLabel: UILabel!
    @IBOutlet weak var collectionView: UICollectionView!
    
    var categoryId = Int32.zero
    lazy var sortOption: pwgImageSort = {
        switch categoryId {
        case pwgSmartAlbum.visits.rawValue:
            // As with the web UI, uses the below sort option w/o possibility to change it.
            // Note: 'visits' is always accessible
            return pwgImageSort.visitsDescending
        case pwgSmartAlbum.best.rawValue:
            // As with the web UI, uses the below sort option w/o possibility to change it.
            // Note: 'ratingScore' is not always accessible (only returned by pwg.images.getInfo)
            // so the image collection might not be sorted as with the web UI.
            return pwgImageSort.ratingScoreDescending
        case pwgSmartAlbum.search.rawValue:
            // pwg.images.search returns: 'isFavorite', 'datePosted', 'dateCreated', 'visits'
            // The webUI proposes all sort options, so we do the same even if the result may be different.
            fallthrough
        case pwgSmartAlbum.favorites.rawValue:
            // pwg.users.favorites.getList returns: 'datePosted', 'dateCreated', 'visits'
            // The webUI proposes all sort options, so we do the same even if the result may be different.
            fallthrough
        case pwgSmartAlbum.tagged.rawValue:
            // pwg.tags.getImages returns: 'datePosted', 'dateCreated'
            // The webUI proposes all sort options, so we do the same even if the result may be different.
            fallthrough
        case pwgSmartAlbum.recent.rawValue:
            // Adopts sort option used by pwg.category.getImages
            // Note: 'datePosted' can be unknown and defaults to 01/01/1900 in such situation
            fallthrough
        default:  // Sorting option chosen by user
            return AlbumVars.shared.defaultSort
        }
    }()
    
    // MARK: - Bar Buttons
    // Keep back button title smaller than 10 characters when width <= 440 points
    // i.e. smaller than iPhone 16 Pro Max screen width (https://iosref.com/res)
    let minWidthForDefaultBackButton: CGFloat = 440.0
    // Bar buttons for root album
    lazy var settingsBarButton: UIBarButtonItem = getSettingsBarButton()            // before iOS 26
    lazy var discoverBarButton: UIBarButtonItem = getDiscoverButton()
    var addAlbumBarButton: UIBarButtonItem?                                         // since iOS 26
    var addImageBarButton: UIBarButtonItem?                                         // since iOS 26
    var uploadQueueBarButton: UIBarButtonItem?                                      // since iOS 26
    
    // Bar buttons for other albums
    var actionBarButton: UIBarButtonItem?
    lazy var deleteBarButton: UIBarButtonItem = getDeleteBarButton()
    var shareBarButton: UIBarButtonItem?
    var favoriteBarButton: UIBarButtonItem?
    
    // Bar buttons for image selection mode
    var selectBarButton: UIBarButtonItem?
    lazy var cancelBarButton: UIBarButtonItem = getCancelBarButton()
    
    // Bar buttons for album reorder mode
    lazy var cancelReorderBarButton: UIBarButtonItem = getCancelReorderBarButton()
    lazy var saveReorderBarButton: UIBarButtonItem = getSaveReorderBarButton()
    
    
    // MARK: - Buttons
    // Exclusively before iOS 26
    let kRadius: CGFloat = 25.0
    let kDeg2Rad: CGFloat = 3.141592654 / 180.0
    
    lazy var addButton: UIButton = getAddButton()
    lazy var addButtonOrange: UIButton.Configuration = getAddButtonOrangeConfiguration()
    lazy var addButtonGray: UIButton.Configuration = getAddButtonGrayConfiguration()
    lazy var uploadQueueButton: UIButton = getUploadQueueButton()
    lazy var homeAlbumButton: UIButton = getHomeAlbumButton()
    
    lazy var createAlbumOrange:UIButton.Configuration = getCreateAlbumButtonConfiguration()
    lazy var createAlbumButton: UIButton = getCreateAlbumButton()
    var createAlbumAction: UIAlertAction!
    
    lazy var uploadImagesOrange: UIButton.Configuration = getUploadImagesButtonConfiguration()
    lazy var uploadImagesButton: UIButton = getUploadImagesButton()
    lazy var progressLayer: CAShapeLayer = getProgressLayer()
    lazy var nberOfUploadsLabel: UILabel = getNberOfUploadsLabel()
    
    
    // MARK: - Search
    var searchController: UISearchController?
    
    
    // MARK: Image Managemennt
    var indexOfImageToRestore = Int.min
    var inSelectionMode = false
    var touchedImageIDs = [Int64]()
    /// IDs of all selected images and IDs of the users who added them to the Piwigo server.
    /// The uploader IDs are stored per image because several images may have been added
    /// by the same user: a set of uploader IDs could not be maintained on deselection.
    var selectedImages = [Int64 : Int16]()
    var selectedImageIDs: Set<Int64> { Set(selectedImages.keys) }
    var selectedAddedByIDs: Set<Int16> { Set(selectedImages.values) }
    var selectedFavoriteIDs = Set<Int64>()                  // IDs of selected images which are favorites
    var selectedVideosIDs = Set<Int64>()                    // IDs of images which are videos
    var selectedSections = [Int : SelectButtonState]()      // State of Select buttons
    
    
    // MARK: - Album Reordering
    var inReorderMode = false                               // True when the admin can drag albums
    var isSavingAlbumOrder = false                          // True while the new order is sent to the server
    var isShakingAlbums = false                             // True until an album is touched in reorder mode
    var isDraggingAlbum = false                             // True while an album follows the finger
    var dragAlbumOffset = CGPoint.zero                      // Position of the cell centre relative to the finger
    lazy var dragAlbumRecognizer: UILongPressGestureRecognizer = getDragAlbumRecognizer()
    
    
    // MARK: - Cached Values
    var timeCounter = CFAbsoluteTime(0)
    lazy var thumbSize = pwgImageSize(rawValue: AlbumVars.shared.defaultAlbumThumbnailSize) ?? .medium
    let defaultAlbumLabelsHeight: CGFloat = 50.0
    lazy var albumLabelsHeight: CGFloat = defaultAlbumLabelsHeight
    let defaultAlbumMaxWidth: CGFloat = 200.0
    lazy var albumMaxWidth: CGFloat = defaultAlbumMaxWidth
    lazy var imageSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
    let defaultImageHeaderHeight: CGFloat = 49.0
    lazy var imageHeaderHeight: CGFloat = defaultImageHeaderHeight
    
    var updateOperations = [BlockOperation]()
    
    /// Album of favorites, used to determine whether images are favorites.
    /// Checking Image.albums fires a Core Data fault per image, whereas the images of the favorites album are fetched in a single request.
    /// NB: This property is accessed by the cell provider, i.e. while a snapshot may be being applied, so the album is fetched without being created when
    /// it is missing — creating it would save the context and trigger a nested snapshot apply, i.e. a deadlock (case of a cleared cache).
    var _favAlbum: AlbumProperties? = nil
    var favAlbum: AlbumProperties? {
        guard userData.canManageFavorites() else { return nil }
        // Fetch or re-fetch the album if needed (e.g. after clearing the cache)
        if _favAlbum == nil {
            _favAlbum = albumProvider.getProperties(ofAlbumWithID: pwgSmartAlbum.favorites.rawValue,
                                                    inContext: mainContext)
        }
        return _favAlbum
    }
    
    lazy var prefersLargeTitles: Bool = {
        // Adopts large title only when showing the default album
        return categoryId == AlbumVars.shared.defaultCategory
    }()
    
    
    // MARK: - Image Animated Transitioning
    // See https://medium.com/@tungfam/custom-uiviewcontroller-transitions-in-swift-d1677e5aa0bf
    var animatedCell: ImageCollectionViewCell?
    var albumViewSnapshot: UIView?
    var cellImageViewSnapshot: UIView?
    var navBarSnapshot: UIView?
    /// The animator is not stored: it holds this view controller, which would then never
    /// be released. UIKit retains it for the duration of the transition anyway.
    
    
    // MARK: - Fetch
    // Number of images to download per page
    var oldImageIDs = Set<Int64>()
    var onPage = 0, lastPage = 0
    lazy var perPage: Int = {
        return max(AlbumUtilities.numberOfImagesToDownloadPerPage(), 100)
    }()
    
    
    // MARK: - Core Data Objects
    @MainActor
    lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext
    lazy var userProvider: UserProvider = {
        return UserProvider()
    }()
    lazy var albumProvider: AlbumProvider = {
        return AlbumProvider()
    }()
    lazy var imageProvider: ImageProvider = {
        return ImageProvider()
    }()
    
    
    // MARK: - Core Data Source
    typealias DataSource = UICollectionViewDiffableDataSource<String, NSManagedObjectID>
    typealias Snapshot = NSDiffableDataSourceSnapshot<String, NSManagedObjectID>
    /// Stored properties cannot be marked potentially unavailable with '@available'.
    // "var diffableDataSource: DataSource!" replaced by below lines
    var _diffableDataSource: NSObject? = nil
    var diffableDataSource: DataSource {
        if _diffableDataSource == nil {
            _diffableDataSource = configDataSource()
        }
        return _diffableDataSource as! DataSource
    }
    /// Copy of the snapshot applied to the diffable data source.
    /// diffableDataSource.snapshot() copies all identifiers at each call,
    /// which is too costly for methods called repeatedly during scrolling and layout.
    var currentSnapshot = Snapshot()
    
    // User properties
    lazy var userData: UserProperties = {
        // Get properties from User instance associated to album
        if let userData = try? userProvider.getPropertiesOfCurrentUser(inContext: mainContext) {
            return userData
        }
        // Unknown user instance! ► Back to login view
        ClearCache.closeSession()
        return UserProperties.init(withStatus: .guest)
    }()
    
    lazy var albumData: AlbumProperties = {
        return currentAlbumData()
    }()
    /// Plain version of the HTML description whose conversion was requested, see attributedComment()
    var convertedDescription: String?
    
    func currentAlbumData() -> AlbumProperties {
        // Get properties of album with given ID
        if let albumData = try? albumProvider.getOrCreateProperties(ofAlbumWithID: categoryId,
                                                                    inContext: mainContext) {
            return albumData
        }
        
        // Album not available anymore ► Back to default album?
        categoryId = AlbumVars.shared.defaultCategory
        if let albumData = try? albumProvider.getOrCreateProperties(ofAlbumWithID: categoryId,
                                                                    inContext: mainContext) {
            return albumData
        }
        
        // Default album deleted ► Back to root album?
        categoryId = pwgSmartAlbum.root.rawValue
        if let albumData = try? albumProvider.getOrCreateProperties(ofAlbumWithID: categoryId,
                                                                    inContext: mainContext) {
            return albumData
        }
        
        // No album data ► Return to login view
        ClearCache.closeSession()
        return AlbumProperties.init(withID: Int32.zero)
    }
    
    lazy var data = AlbumViewData(withData: albumData)
    lazy var albums: NSFetchedResultsController<Album> = {
        let albums: NSFetchedResultsController<Album> = data.albums
        unsafe albums.delegate = self
        return albums
    }()
    lazy var images: NSFetchedResultsController<Image> = {
        let images: NSFetchedResultsController<Image> = data.images(sortedBy: sortOption)
        unsafe images.delegate = self
        return images
    }()
    
    
    // MARK: - Instantiation
    /// Returns an album view controller titled before its view is loaded, so that the menu of
    /// the back button lists it when it is placed below the top of the navigation stack.
    @MainActor
    static func instantiate(forAlbumWithID albumID: Int32) -> AlbumViewController {
        let albumSB = UIStoryboard(name: "AlbumViewController", bundle: nil)
        guard let albumVC = albumSB.instantiateViewController(withIdentifier: "AlbumViewController") as? AlbumViewController
        else { preconditionFailure("Could not load AlbumViewController") }
        albumVC.categoryId = albumID
        albumVC.navigationItem.title = albumID == pwgSmartAlbum.root.rawValue
            ? Localized.tabBar_albums
            : AlbumProvider().getProperties(ofAlbumWithID: albumID, inContext: DataController.shared.mainContext)?.name
        return albumVC
    }


    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        #if DEBUG
        debugPrint("••> viewDidLoad — Album #\(categoryId): \(albumData.name)")
        #endif
        
        // Initialise album width and height
        updateContentSizes(for: traitCollection.preferredContentSizeCategory)
        
        // Collection view ID
        collectionView?.accessibilityIdentifier = "org.piwigo.albumCollectionView"
        
        // Register classes before using them
        collectionView?.isPrefetchingEnabled = true
        collectionView?.register(UINib(nibName: "AlbumHeaderReusableView", bundle: nil), forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "AlbumHeaderReusableView")
        collectionView?.register(UINib(nibName: "AlbumCollectionViewCell", bundle: nil), forCellWithReuseIdentifier: "AlbumCollectionViewCell")
        collectionView?.register(UINib(nibName: "AlbumDescCollectionViewCell", bundle: nil), forCellWithReuseIdentifier: "AlbumDescCollectionViewCell")
        collectionView?.register(UINib(nibName: "AlbumDescWideCollectionViewCell", bundle: nil), forCellWithReuseIdentifier: "AlbumDescWideCollectionViewCell")
        collectionView?.register(UINib(nibName: "ImageCollectionViewCell", bundle: nil), forCellWithReuseIdentifier: "ImageCollectionViewCell")
        collectionView?.register(UINib(nibName: "ImageHeaderReusableView", bundle: nil), forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "ImageHeaderReusableView")
        collectionView?.register(ImageFooterReusableView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter, withReuseIdentifier: "ImageFooterReusableView")
        
        // Pan gesture for selecting a series of images by swiping over the cells
        // (only received in selection mode, and gestureRecognizerShouldBegin restricts it
        // to horizontal pans, so it does not interfere with the vertical scrolling)
        let imageSeriesRecognizer = UIPanGestureRecognizer(target: self, action: #selector(touchedImages(_:)))
        imageSeriesRecognizer.minimumNumberOfTouches = 1
        imageSeriesRecognizer.maximumNumberOfTouches = 1
        imageSeriesRecognizer.cancelsTouchesInView = false
        imageSeriesRecognizer.delegate = self
        collectionView?.addGestureRecognizer(imageSeriesRecognizer)
        
        // Long press gesture for dragging albums (only enabled in reorder mode)
        collectionView?.addGestureRecognizer(dragAlbumRecognizer)
        
        // Initialise "no album / no photo" label
        if albumData.pwgID == Int64.zero {
            noAlbumLabel.text = String(localized: "categoryMainEmtpy", comment: "No albums in your Piwigo yet. You may pull down to refresh or re-login.")
        } else {
            noAlbumLabel.text = String(localized: "noImages", comment:"No Images")
        }
        
        // Add buttons above table view and other buttons
        if #unavailable(iOS 26.0) {
            view.insertSubview(addButton, aboveSubview: collectionView)
            uploadQueueButton.layer.addSublayer(progressLayer)
            uploadQueueButton.addSubview(nberOfUploadsLabel)
            view.insertSubview(uploadQueueButton, belowSubview: addButton)
            view.insertSubview(homeAlbumButton, belowSubview: addButton)
            view.insertSubview(createAlbumButton, belowSubview: addButton)
            view.insertSubview(uploadImagesButton, belowSubview: addButton)
        }
        
        // No sticky section headers
        if let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            layout.sectionHeadersPinToVisibleBounds = false
        }
        
        // Refresh view
        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(self, action: #selector(self.refresh(_:)), for: .valueChanged)
        collectionView?.refreshControl = refreshControl
        
        // Initialise dataSource
        _diffableDataSource = configDataSource()
        
        // Fetch data, setting up the initial snapshot
        do {
            if categoryId >= Int32.zero {
                try albums.performFetch()
            }
            try images.performFetch()
        } catch {
            #if DEBUG
            debugPrint("Error: \(error)")
            #endif
        }
        
        // Place search bar in navigation bar of root album, reset fetching album flags
        if categoryId == pwgSmartAlbum.root.rawValue {
            initSearchBar()
            AlbumVars.shared.isFetchingAlbumData = Set<Int32>()
        }
        
        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        // Register font changes
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeContentSizeCategory),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
        
        // Register the Piwigo ID of the user, deduced after a first upload
        /// Registered here and not in viewWillAppear() so that parent albums,
        /// which are not visible, do also update the rights they grant.
        NotificationCenter.default.addObserver(self, selector: #selector(didUpdateUserID(_:)),
                                               name: Notification.Name.pwgUserIDdidChange, object: nil)
        
        // Register the changes of the album which this view presents
        /// Its number of images is adopted from the count returned by the server, e.g. when the
        /// lounge is emptied after a series of uploads. That happens well after the images were
        /// added to the cache, so the fetched results controllers — which watch the sub-albums
        /// and the images, not this album — do not announce it.
        NotificationCenter.default.addObserver(self, selector: #selector(didUpdateAlbumData(_:)),
                                               name: .NSManagedObjectContextObjectsDidChange,
                                               object: mainContext)
        
        // Register the return of the app to the foreground
        NotificationCenter.default.addObserver(self, selector: #selector(reloadImagesWhichFailedToLoad),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }
    
    @MainActor
    @objc func reloadImagesWhichFailedToLoad() {
        // Request again the thumbnails which could not be downloaded
        /// A cell requests its thumbnail only when it is configured, so the visible cells whose
        /// download failed, e.g. because the network was not available, would otherwise keep
        /// their placeholder until the user scrolls them out of the screen and back.
        guard isViewLoaded, let collectionView, _diffableDataSource != nil else { return }
        collectionView.indexPathsForVisibleItems.forEach { indexPath in
            if let cell = collectionView.cellForItem(at: indexPath) as? ImageCollectionViewCell,
               cell.didFailLoadingImage,
               let objectID = diffableDataSource.itemIdentifier(for: indexPath),
               let image = try? self.mainContext.existingObject(with: objectID) as? Image {
                cell.config(withImageData: image, size: self.imageSize, sortOption: self.sortOption)
            }
        }
    }
    
    @MainActor
    @objc func didUpdateAlbumData(_ notification: Notification) {
        // Did the album which this view presents change?
        let userInfo = notification.userInfo ?? [:]
        let changed = (userInfo[NSUpdatedObjectsKey] as? Set<NSManagedObject> ?? [])
            .union(userInfo[NSRefreshedObjectsKey] as? Set<NSManagedObject> ?? [])
        guard changed.contains(where: { ($0 as? Album)?.pwgID == categoryId })
        else { return }
        
        // Adopt the new properties of the album
        albumData = currentAlbumData()
        
        // Present the number of images of the album
        updateNberOfImagesInFooter()
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the view
        view.backgroundColor = PwgColor.background
        noAlbumLabel.textColor = PwgColor.header
        
        // Navigation bar
        navigationController?.navigationBar.configAppearance(withLargeTitles: prefersLargeTitles)
        setTitleViewFromAlbumData()
        
        // Search bar
        if categoryId == 0 {
            if let searchBar = searchController?.searchBar {
                searchBar.configAppearance()
                let placeholder = searchBar.searchTextField.attributedPlaceholder ?? NSAttributedString(string: "")
                let newPlaceholder = NSMutableAttributedString(attributedString: placeholder)
                let wholeRange = NSRange(location: 0, length: placeholder.length)
                let attributes = [
                    NSAttributedString.Key.foregroundColor: PwgColor.rightLabel
                ]
                newPlaceholder.addAttributes(attributes, range: wholeRange)
                searchBar.searchTextField.attributedPlaceholder = newPlaceholder
            }
        }

        // Buttons
        if #unavailable(iOS 26.0) {
            addButton.layer.shadowColor = PwgColor.shadow.cgColor
            createAlbumButton.layer.shadowColor = PwgColor.shadow.cgColor
            uploadImagesButton.layer.shadowColor = PwgColor.shadow.cgColor
            uploadQueueButton.layer.shadowColor = PwgColor.shadow.cgColor
            uploadQueueButton.configuration = getUploadQueueButtonConfiguration()
            nberOfUploadsLabel.textColor = PwgColor.background
            progressLayer.strokeColor = PwgColor.background.cgColor
            homeAlbumButton.configuration = getHomeAlbumConfiguration()
            homeAlbumButton.layer.shadowColor = PwgColor.shadow.cgColor
            
            if UIVars.shared.isDarkPaletteActive {
                addButton.layer.shadowRadius = 1.0
                addButton.layer.shadowOffset = CGSize.zero
                createAlbumButton.layer.shadowRadius = 1.0
                createAlbumButton.layer.shadowOffset = CGSize.zero
                uploadImagesButton.layer.shadowRadius = 1.0
                uploadImagesButton.layer.shadowOffset = CGSize.zero
                uploadQueueButton.layer.shadowRadius = 1.0
                uploadQueueButton.layer.shadowOffset = CGSize.zero
                homeAlbumButton.layer.shadowRadius = 1.0
                homeAlbumButton.layer.shadowOffset = CGSize.zero
            } else {
                addButton.layer.shadowRadius = 3.0
                addButton.layer.shadowOffset = CGSize(width: 0.0, height: 0.5)
                createAlbumButton.layer.shadowRadius = 3.0
                createAlbumButton.layer.shadowOffset = CGSize(width: 0.0, height: 0.5)
                uploadImagesButton.layer.shadowRadius = 3.0
                uploadImagesButton.layer.shadowOffset = CGSize(width: 0.0, height: 0.5)
                uploadQueueButton.layer.shadowRadius = 3.0
                uploadQueueButton.layer.shadowOffset = CGSize(width: 0.0, height: 0.5)
                homeAlbumButton.layer.shadowRadius = 3.0
                homeAlbumButton.layer.shadowOffset = CGSize(width: 0.0, height: 0.5)
            }
        }
        
        // Collection view
        collectionView?.backgroundColor = PwgColor.background
        collectionView?.indicatorStyle = UIVars.shared.isDarkPaletteActive ? .white : .black
        (collectionView?.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader) ?? []).forEach { header in
            if let header = header as? AlbumHeaderReusableView {
                header.applyColorPalette(withDescription: self.attributedComment())
            }
            else if let header = header as? ImageHeaderReusableView {
                header.applyColorPalette(withDescription: self.attributedComment())
                header.selectButton.setTitle(forState: selectedSections[header.section] ?? .none)
            }
        }
        (collectionView?.visibleCells ?? []).forEach { cell in
            if let albumCell = cell as? AlbumCollectionViewCell {
                albumCell.applyColorPalette()
            }
            else if let imageCell = cell as? ImageCollectionViewCell {
                imageCell.applyColorPalette()
            }
        }
        (collectionView?.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionFooter) ?? []).forEach { footer in
            if let footer = footer as? ImageFooterReusableView {
                footer.nberImagesLabel?.textColor = PwgColor.header
            }
        }
        
        // Refresh controller
        collectionView?.refreshControl?.backgroundColor = PwgColor.background
        collectionView?.refreshControl?.tintColor = PwgColor.header
        let attributesRefresh = [
            NSAttributedString.Key.foregroundColor: PwgColor.header,
            NSAttributedString.Key.font: UIFont.systemFont(ofSize: 17, weight: .light)
        ]
        collectionView?.refreshControl?.attributedTitle = NSAttributedString(string: String(localized: "pullToRefresh", comment: "Reload Photos"), attributes: attributesRefresh)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        #if DEBUG
        debugPrint("••> viewWillAppear — Album #\(categoryId): \(albumData.name)")
        #endif
        
        // Always open this view with a navigation bar
        // (might have been hidden during Image Previewing)
        navigationController?.setNavigationBarHidden(false, animated: true)
        navigationItem.largeTitleDisplayMode = prefersLargeTitles ? .always : .never
        navigationItem.backButtonDisplayMode = view.layoutTraitCollection.hasRegularWidthAndHeight ? .generic : .minimal
        
        // Should we reload the collection view?
        /// AlbumDescCollectionViewCell is a subclass of AlbumCollectionViewCell
        if let albumCell = collectionView.visibleCells.first(where: { $0 is AlbumCollectionViewCell }),
           AlbumVars.shared.displayAlbumDescriptions != (albumCell is AlbumDescCollectionViewCell) {
            collectionView?.reloadData()
        }
        
        // Set colors, fonts, etc. and title view
        applyColorPalette()

        // Register Low Power Mode status
//        NotificationCenter.default.addObserver(self, selector: #selector(setTableViewMainHeader),
//                                               name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
        
        // Register fetch progress
        NotificationCenter.default.addObserver(self, selector: #selector(updateTitleView(_:)),
                                               name: Notification.Name.pwgFetchedImages, object: nil)
        
        // Register upload queue changes for reporting inability to upload and updating upload queue button
        NotificationCenter.default.addObserver(self, selector: #selector(updateNberOfUploads(_:)),
                                               name: Notification.Name.pwgUpdateNberOfUploadsToComplete, object: nil)
        
        // Register upload progress if displaying default album
        if [0, AlbumVars.shared.defaultCategory].contains(categoryId) {
            NotificationCenter.default.addObserver(self, selector: #selector(updateUploadQueueButton(withProgress:)),
                                                   name: Notification.Name.pwgUploadProgress, object: nil)
        }
        
        // Set navigation bar and buttons
        /// Not animated because the view is not on screen yet: the bars have no width
        /// and animating their content makes UIKit lay out the buttons at zero width.
        initBarsInPreviewMode(animated: false)
        if #unavailable(iOS 26.0) {
            relocateButtons()
            updateButtons()
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        #if DEBUG
        debugPrint("••> viewDidAppear — Album #\(categoryId): \(albumData.name)")
        #endif
        
        // The user may have cleared the cached data
        // Display an empty root album in that case
        if categoryId == Int32.zero {
            do throws(PwgKitError) {
                albumData = try albumProvider.getOrCreateProperties(ofAlbumWithID: pwgSmartAlbum.root.rawValue,
                                                                    inContext: mainContext)
            }
            catch {
                ClearCache.closeSession()
            }
        }
        
        // Header informing user on network status
        setTableViewMainHeader()
        
        // Hide the search bar when scrolling
        navigationItem.hidesSearchBarWhenScrolling = true
        
        // Check conditions before loading album and image data
        let lastLoad = Date.timeIntervalSinceReferenceDate - albumData.dateGetImages
        let nbImages = nberOfImages()
        let isSmartAlbum = self.categoryId < 0
        let expectedNbImages = self.albumData.nbImages
        let missingImages = (expectedNbImages > 0) && (nbImages < expectedNbImages)
        /// The images linked to this album when listing another album are already presented:
        /// the HUD is only shown when less than half of the images are in cache.
        let missingMostImages = missingImages && (2 * nbImages < expectedNbImages)
        if navigationController?.topViewController !== self {
            // Only the album which is presented fetches data
            /// Restoring a scene pushes every album of the restored path and each of them
            /// appears, so this method runs once per restored album. The albums which are
            /// not presented are refreshed when the user comes back to them, i.e. when they
            /// appear again. Without this, they would all fetch data at once, and the
            /// concurrent session checks would race each other (see PwgSessionChecker).
        }
        else if AlbumVars.shared.isFetchingAlbumData.intersection([0, categoryId]).isEmpty,
           isSmartAlbum || missingImages ||
            (lastLoad > TimeInterval(3600) || AlbumVars.shared.fetchAlbumDataRecursively)
        {
            // Fetch album/image data after checking session
            // and refresh the list of shared albums if needed
            self.startFetchingAlbumAndImages(withHUD: isSmartAlbum || missingMostImages)
        }
        else {
            // Refresh the share of this album, which also tells whether this user
            // may share albums after a restoration of the scene (see fetchShareOfAlbum)
            Task {
                do throws(PwgKitError) {
                    // Check session
                    /// Without a session, the plugin considers the user as a guest and rejects the
                    /// request with a 403 error, which fetchShareOfAlbum() would take for a definitive
                    /// "this user may not share albums" and remember for the rest of the session.
                    try await LoginUtilities().checkSessionOfCurrentUser()

                    // Fetch Share Album data
                    await fetchShareOfAlbum()
                }
                catch {
                    await MainActor.run {
                        // Could not check the session ► Remove current album
                        // from list of albums being fetched
                        AlbumVars.shared.isFetchingAlbumData.remove(self.categoryId)

                        // End refreshing if needed
                        self.collectionView?.refreshControl?.endRefreshing()

                        // Session logout required?
                        if error.requiresLogout {
                            ClearCache.closeSessionWithPwgError(from: self, error: error)
                            return
                        }
                        
                        // Report error
                        self.navigationController?.hideHUD {
                            let title = String(localized: "internetErrorGeneral_title", comment: "Connection Error")
                            self.dismissPiwigoError(withTitle: title, message: error.localizedDescription) { }
                        }
                    }
                }
            }
        }
        
        // Display What's New in Piwigo if needed
        if presentWhatsNewIfNeeded() { return }
        
        // Display help views if needed
        if presentHelpViewsIfNeeded() { return }

        // Invite the user to update the app if a new version is available
        inviteToUpdateAppIfNeeded()

        // Replace iRate as from v2.1.5 (75) — See https://github.com/nicklockwood/iRate
        // Tells StoreKit to ask the user to rate or review the app, if appropriate.
        //#if !defined(DEBUG)
        //    if (NSClassFromString(@"SKStoreReviewController")) {
        //        [SKStoreReviewController requestReview];
        //    }
        //#endif
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        
        // Hide HUD if needded
        navigationController?.hideHUD { }
        
        // Update the navigation bar on orientation change, to match the new width of the table.
        coordinator.animate(alongsideTransition: { [self] _ in
            // Reload collection with appropriate cell sizes
            collectionView?.reloadData()

            // Update album view according to its position in the hierarchy
            let children = (self.navigationController?.viewControllers ?? [])
                .compactMap({ $0 as? AlbumViewController })
            let index = children.firstIndex(of: self) ?? -1
            switch index {
            case 0: // Root album
                // Update position of buttons (recalculated after device rotation)
                if #unavailable(iOS 26.0) {
                    addButton.frame = getAddButtonFrame()
                    createAlbumButton.frame = getCreateAlbumButtonFrame(isHidden: createAlbumButton.isHidden)
                    uploadQueueButton.frame = getUploadQueueButtonFrame(isHidden: uploadQueueButton.isHidden)
                }

            case children.count - 2: // Parent of displayed album
                // Update position of buttons (recalculated after device rotation)
                if #unavailable(iOS 26.0) {
                    homeAlbumButton.frame = getHomeAlbumButtonFrame(isHidden: homeAlbumButton.isHidden)
                    createAlbumButton.frame = getCreateAlbumButtonFrame(isHidden: createAlbumButton.isHidden)
                    uploadImagesButton.frame = getUploadImagesButtonFrame(isHidden: uploadImagesButton.isHidden)
                }
                
                // Reset title and back button
                setTitleViewFromAlbumData() // with or without update info below the name
                
            default: // Other albums including the visible one
                // Update position of buttons (recalculated after device rotation)
                if #unavailable(iOS 26.0) {
                    addButton.frame = getAddButtonFrame()
                    homeAlbumButton.frame = getHomeAlbumButtonFrame(isHidden: homeAlbumButton.isHidden)
                    createAlbumButton.frame = getCreateAlbumButtonFrame(isHidden: createAlbumButton.isHidden)
                    uploadImagesButton.frame = getUploadImagesButtonFrame(isHidden: uploadImagesButton.isHidden)
                }
                
                // Reset title and back button
                setTitleViewFromAlbumData() // with or without update info below the name
            }
        })
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)

        // Should we update the user interface based on the appearance?
        UITools.shared.applyColorPalette(for: traitCollection.userInterfaceStyle)

        // Bar buttons are placed according to size classes, which change when
        // the window is resized or when iPhone Duo is opened or closed.
        if let previousTraitCollection, previousTraitCollection.horizontalSizeClass != .unspecified,
           previousTraitCollection.horizontalSizeClass != traitCollection.horizontalSizeClass ||
            previousTraitCollection.verticalSizeClass != traitCollection.verticalSizeClass,
           navigationController?.topViewController === self {
            if inSelectionMode {
                initBarsInSelectMode()
            } else {
                initBarsInPreviewMode()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        #if DEBUG
        debugPrint("••> viewWillDisappear — Album #\(categoryId): \(albumData.name)")
        #endif

        // Cancel remaining tasks
        let catIDstr = String(self.categoryId)
        dataSession.getAllTasks { tasks in
            // Select tasks related with this album if any
            let tasksToCancel = tasks.filter({ $0.originalRequest?
                .value(forHTTPHeaderField: HTTPCatID) == catIDstr })
            // Cancel remaining tasks related with this completed upload request
            tasksToCancel.forEach({
                #if DEBUG
                debugPrint("\(DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)) > Cancel task \($0.taskIdentifier) related with album \(catIDstr)")
                #endif
                $0.cancel()
            })
        }
        
        // Hide upload button during transition
        if #unavailable(iOS 26.0) {
            addButton.isHidden = true
        }
        
        // Hide HUD if still presented
        self.navigationController?.hideHUD { }
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        #if DEBUG
        debugPrint("••> viewDidDisappear — Album #\(categoryId): \(albumData.name)")
        #endif

        // Make sure buttons are back to initial state
        if #unavailable(iOS 26.0) {
            didCancelTapAddButton()
        }
    }
    
    deinit {
        // Cancel all block operations
        for operation in updateOperations {
            autoreleasepool {
                operation.cancel()
            }
        }
        updateOperations.removeAll(keepingCapacity: false)

        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
        #if DEBUG
        debugPrint("••> AlbumViewController released memory")
        #endif
    }


    // MARK: - User Data
    /// The Piwigo ID of a Community user is deduced from the 'added_by' attribute
    /// of an image he/she has uploaded, i.e. it becomes known after a first upload.
    /// Until then, the app grants him/her the rights of an uploader (see UserProperties).
    @MainActor
    @objc func didUpdateUserID(_ notification: Notification) {
        // Check notification data
        guard let pwgID = notification.userInfo?["pwgID"] as? Int16,
              notification.userInfo?["userURIstr"] as? String == userData.URIstr,
              userData.pwgID != pwgID
        else { return }

        // Adopt the ID returned by the server
        userData.pwgID = pwgID

        // Review the rights granted to that user
        if inSelectionMode {
            updateBarsInSelectMode()
        } else {
            updateBarsInPreviewMode()
        }
    }


    // MARK: - Album Data
    func changeAlbumID() {
        // Add/remove search bar
        if categoryId == 0 {
            // Initialise search bar
            initSearchBar()
        } else {
            // Remove search bar from the navigation bar
            navigationItem.searchController = nil
        }

        // Reset predicates and reload albums and images
        resetPredicatesAndPerformFetch()

        // Reload album
        collectionView?.reloadData()
        
        // Reset buttons and menus
        initBarsInPreviewMode()
        if #unavailable(iOS 26.0) {
            updateBarsInPreviewMode()
        }
        setTitleViewFromAlbumData()
    }
    
    func resetPredicatesAndPerformFetch() {
        // Update album content
        data.switchToAlbum(withID: categoryId)
        try? albums.performFetch()
        try? images.performFetch()
    }

    func startFetchingAlbumAndImages(withHUD: Bool) {
        // The orphans are photos of the map found in the cache: the server cannot list them
        if categoryId == pwgSmartAlbum.orphans.rawValue {
            collectionView?.refreshControl?.endRefreshing()
            return
        }

        // Remember that the app is uploading this album data
        AlbumVars.shared.isFetchingAlbumData.insert(categoryId)
        
        // Display "loading" in title view
        self.setTitleViewFromAlbumData()
        
        // Display HUD while downloading album data
        if withHUD {
            self.navigationController?.showHUD(withTitle: Localized.loading,
                detail: String(localized: "severalImages", comment: "Photos"), minWidth: 200)
        }
        
        // Fetch album data and then image data
        Task {
            do throws(PwgKitError) {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                // Fetch album and image data
                await self.fetchAlbumsAndImages()
            }
            catch {
                await MainActor.run {
                    // Could not check the session ► Remove current album
                    // from list of albums being fetched
                    AlbumVars.shared.isFetchingAlbumData.remove(self.categoryId)

                    // End refreshing if needed
                    self.collectionView?.refreshControl?.endRefreshing()

                    // Session logout required?
                    if error.requiresLogout {
                        ClearCache.closeSessionWithPwgError(from: self, error: error)
                        return
                    }
                    
                    // Report error
                    self.navigationController?.hideHUD {
                        let title = String(localized: "internetErrorGeneral_title", comment: "Connection Error")
                        self.dismissPiwigoError(withTitle: title, message: error.localizedDescription) { }
                    }
                }
            }
        }
    }

    @objc func refresh(_ refreshControl: UIRefreshControl?) {
        // Do not fetch data while the admin is reordering albums
        if inReorderMode {
            self.collectionView?.refreshControl?.endRefreshing()
            return
        }
        
        // Already being fetching album data?
        if AlbumVars.shared.isFetchingAlbumData.intersection([0, categoryId]).isEmpty == false {
            #if DEBUG
            debugPrint("••> Still fetching data in albums with IDs: \(AlbumVars.shared.isFetchingAlbumData.debugDescription) (wanted \(categoryId))")
            #endif
            // End animated refresh if needed
            self.collectionView?.refreshControl?.endRefreshing()
            return
        }
        
        // Check that the root album exists
        // (might have been deleted with a clear of the cache)
        if categoryId == Int32.zero {
            do {
                albumData = try albumProvider.getOrCreateProperties(ofAlbumWithID: pwgSmartAlbum.root.rawValue,
                                                                    inContext: mainContext)
            }
            catch {
                ClearCache.closeSession()
                return
            }
        }
        
        // Fetch album/image data after checking session
        self.startFetchingAlbumAndImages(withHUD: true)
    }
    
    @objc func fetchCompleted() async {
        // Done fetching album and image data
        // ► Remove current album from list of albums being fetched
        AlbumVars.shared.isFetchingAlbumData.remove(categoryId)

        DispatchQueue.main.async { [self] in
            // Hide HUD if needed
            self.navigationController?.hideHUD { }

            // Update title
            self.setTitleViewFromAlbumData()

            // Update number of images in footer
            self.updateNberOfImagesInFooter()

            // Set navigation bar buttons
            if self.inSelectionMode {
                self.updateBarsInSelectMode()
            } else {
                self.updateBarsInPreviewMode()
            }

            // End refreshing if needed
            self.collectionView?.refreshControl?.endRefreshing()
        }

        // Fetch favorites in the background if needed
        if userData.canManageFavorites(), categoryId != pwgSmartAlbum.favorites.rawValue,
           "2.10.0".compare(ServerVars.shared.pwgVersion, options: .numeric) != .orderedDescending,
           ServerVars.shared.pwgVersion.compare("13.0.0", options: .numeric) == .orderedAscending,
           AlbumVars.shared.isFetchingAlbumData.contains(pwgSmartAlbum.favorites.rawValue) == false,
           let favAlbum,
           Date.timeIntervalSinceReferenceDate - favAlbum.dateGetImages > TimeInterval(86400) { // i.e. a day
            // Remember that the app is fetching favorites
            AlbumVars.shared.isFetchingAlbumData.insert(pwgSmartAlbum.favorites.rawValue)
            // Fetch favorites in the background
            await self.loadFavoritesInBckg()
        }
    }


    // MARK: - Content Sizes
    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        // Apply new content size
        guard let info = notification.userInfo,
              let contentSizeCategory = info[UIContentSizeCategory.newValueUserInfoKey] as? UIContentSizeCategory
        else { return }
        updateContentSizes(for: contentSizeCategory)
        
        // Apply changes
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            // Search bar
            if let textField = self.searchController?.searchBar.searchTextField as? UITextField {
                textField.font = UIFont.preferredFont(forTextStyle: .body)
                self.searchController?.searchBar.invalidateIntrinsicContentSize()
                self.searchController?.searchBar.layer.setNeedsLayout()
                self.searchController?.searchBar.layoutIfNeeded()
            }

            // Invalidate layout to recalculate cell sizes
            self.collectionView.collectionViewLayout.invalidateLayout()
            
            // Reload visible cells, headers, and footers
            self.collectionView.reloadData()
            
            // Update navigation bar
            self.navigationController?.navigationBar.configAppearance(withLargeTitles: prefersLargeTitles)
            self.setTitleViewFromAlbumData()
        }
    }
    
    private func updateContentSizes(for contentSizeCategory: UIContentSizeCategory) {
        // Set cell size according to the selected category
        /// https://developer.apple.com/design/human-interface-guidelines/typography#Specifications
        switch contentSizeCategory {
        case .extraSmall:
            // Album banner: Headline 14 pnts + Footnote 12 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight - 3.0 - 1.0
            albumMaxWidth = defaultAlbumMaxWidth
            // Image section header height: Subhead 12 pnts + Footnote 12 pnts
            imageHeaderHeight = defaultImageHeaderHeight - 3.0 - 1.0
        case .small:
            // Album banner: Headline 15 pnts + Footnote 12 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight - 2.0 - 1.0
            albumMaxWidth = defaultAlbumMaxWidth
            // Image section header height: Subhead 13 pnts + Footnote 12 pnts
            imageHeaderHeight = defaultImageHeaderHeight - 2.0 - 1.0
        case .medium:
            // Album banner: Headline 16 pnts + Footnote 12 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight - 1.0 - 1.0
            albumMaxWidth = defaultAlbumMaxWidth
            // Image section header height: Subhead 14 pnts + Footnote 12 pnts
            imageHeaderHeight = defaultImageHeaderHeight - 1.0 - 1.0
        case .large:    // default style
            // Album banner: Headline 17 pnts + Footnote 13 pnts (see XIB)
            albumLabelsHeight = defaultAlbumLabelsHeight
            albumMaxWidth = defaultAlbumMaxWidth
            // Image section header height: Subhead 15 pnts + Footnote 13 pnts
            imageHeaderHeight = defaultImageHeaderHeight
        case .extraLarge:
            // Album banner: Headline 19 pnts + Footnote 15 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight + 2.0 + 2.0
            albumMaxWidth = defaultAlbumMaxWidth + 16.0
            // Image section header height: Subhead 17 pnts + Footnote 15 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 2.0 + 2.0
        case .extraExtraLarge:
            // Album banner: Headline 21 pnts + Footnote 17 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight + 4.0 + 4.0
            albumMaxWidth = defaultAlbumMaxWidth + 32.0
            // Image section header height: Subhead 19 pnts + Footnote 17 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 4.0 + 4.0
        case .extraExtraExtraLarge:
            // Album banner: Headline 23 pnts + Footnote 19 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight + 6.0 + 6.0
            albumMaxWidth = defaultAlbumMaxWidth + 48.0
            // Image section header height: Subhead 21 pnts + Footnote 19 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 6.0 + 6.0
        case .accessibilityMedium:
            // Album banner: Headline 28 pnts + Footnote 23 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight + 11.0 + 10.0
            albumMaxWidth = defaultAlbumMaxWidth + 84.0
            // Image section header height: Subhead 25 pnts + Footnote 23 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 10.0 - 17.0
        case .accessibilityLarge:
            // Album banner: Headline 33 pnts + Footnote 27 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight + 16.0 + 14.0
            albumMaxWidth = defaultAlbumMaxWidth + 120.0
            // Image section header height: Subhead 30 pnts + Footnote 27 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 15.0 - 17.0
        case .accessibilityExtraLarge:
            // Album banner: Headline 40 pnts + Footnote 33 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight + 23.0 + 20.0
            albumMaxWidth = defaultAlbumMaxWidth + 172.0
            // Image section header height: Subhead 36 pnts + Footnote 33 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 21.0 - 17.0
        case .accessibilityExtraExtraLarge:
            // Album banner: Headline 47 pnts + Footnote 38 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight + 30.0 + 25.0
            albumMaxWidth = defaultAlbumMaxWidth + 220.0
            // Image section header height: Subhead 42 pnts + Footnote 38 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 27.0 - 17.0
        case .accessibilityExtraExtraExtraLarge:
            // Album banner: Headline 53 pnts + Footnote 44 pnts
            albumLabelsHeight = defaultAlbumLabelsHeight + 36.0 + 31.0
            albumMaxWidth = defaultAlbumMaxWidth + 268.0
            // Image section header height: Subhead 49 pnts + Footnote 44 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 34.0 - 17.0
        case .unspecified:
            fallthrough
        default:
            albumLabelsHeight = defaultAlbumLabelsHeight
            albumMaxWidth = defaultAlbumMaxWidth
            imageHeaderHeight = defaultImageHeaderHeight
        }
    }
    

    // MARK: - Utilities
    func nberOfAlbums() -> Int {
        var nberOfAlbums = Int.zero
        let snapshot = currentSnapshot
        if let _ = snapshot.indexOfSection(pwgAlbumGroup.none.sectionKey) {
            nberOfAlbums = snapshot.numberOfItems(inSection: pwgAlbumGroup.none.sectionKey)
        }
        return nberOfAlbums
    }

    func nberOfImages() -> Int {
        let snapshot = currentSnapshot
        var nberOfImages = snapshot.numberOfItems
        if let _ = snapshot.indexOfSection(pwgAlbumGroup.none.sectionKey) {
            nberOfImages -= snapshot.numberOfItems(inSection: pwgAlbumGroup.none.sectionKey)
        }
        return nberOfImages
    }
    
    @objc func setTableViewMainHeader() {
        // May be called by the notification center
//        DispatchQueue.main.async { [self] in
//            if albumImageTableView?.window == nil { return }
//            // Any upload request in the queue?
//            if UploadVars.shared.shared.nberOfUploadsToComplete == 0 {
//                albumImageTableView.tableHeaderView = nil
//                UIApplication.shared.isIdleTimerDisabled = false
//            }
//            else if !ServerVars.shared.isConnectedToWiFi() && UploadVars.shared.wifiOnlyUploading {
//                // No Wi-Fi and user wishes to upload only on Wi-Fi
//                let headerView = TableHeaderView(frame: .zero)
//                headerView.configure(width: albumImageTableView.frame.size.width,
//                                     text: String(localized: "uploadNoWiFiNetwork", comment: "No Wi-Fi Connection"))
//                albumImageTableView.tableHeaderView = headerView
//                UIApplication.shared.isIdleTimerDisabled = false
//            }
//            else if ProcessInfo.processInfo.isLowPowerModeEnabled {
//                // Low Power mode enabled
//                let headerView = TableHeaderView(frame: .zero)
//                headerView.configure(width: albumImageTableView.frame.size.width,
//                                     text: String(localized: "uploadLowPowerMode", comment: "Low Power Mode enabled"))
//                albumImageTableView.tableHeaderView = headerView
//                UIApplication.shared.isIdleTimerDisabled = false
//            } else {
//                // Uploads in progress ► Prevents device to sleep
//                albumImageTableView.tableHeaderView = nil
//                UIApplication.shared.isIdleTimerDisabled = true
//            }
//        }
    }

    @objc func returnToDefaultCategory() {
        // Does the default album view controller already exists?
        var cur = 0, index = 0
        var rootAlbumViewController: AlbumViewController? = nil
        for viewController in navigationController?.viewControllers ?? []
        {
            // Look for AlbumViewControllers
            if let thisViewController = viewController as? AlbumViewController
            {
                // Is this the view controller of the default album?
                if thisViewController.categoryId == AlbumVars.shared.defaultCategory {
                    // The view controller of the parent category already exist
                    rootAlbumViewController = thisViewController
                }

                // Is this the current view controller?
                if thisViewController.categoryId == categoryId {
                    // This current view controller will become the child view controller
                    index = cur
                }
            }
            cur = cur + 1
        }

        // The view controller of the default album does not exist yet
        if rootAlbumViewController == nil {
            let defaultAlbumSB = UIStoryboard(name: "AlbumViewController", bundle: nil)
            guard let defaultAlbum = defaultAlbumSB.instantiateViewController(withIdentifier: "AlbumViewController") as? AlbumViewController
            else { preconditionFailure("Could not load AlbumViewController") }
            defaultAlbum.categoryId = AlbumVars.shared.defaultCategory
            rootAlbumViewController = defaultAlbum
            
            if let rootAlbumViewController = rootAlbumViewController,
               var arrayOfVC = navigationController?.viewControllers {
                arrayOfVC.insert(rootAlbumViewController, at: index)
                navigationController?.viewControllers = arrayOfVC
            }
        }

        // Present the root album
        if let rootAlbumViewController = rootAlbumViewController {
            navigationController?.popToViewController(rootAlbumViewController, animated: true)
        }
    }


    // MARK: - Presents What's New, Help Views, Update
    /// Presents What's New in Piwigo after an update of the app. Returns true if it was presented.
    private func presentWhatsNewIfNeeded() -> Bool {
        /// Next line to be used for dispalying What's New in Piwigo:
#if DEBUG
//if categoryId == Int32.zero {
//    AppVars.shared.didShowWhatsNewAppVersion = "4.2"
//}
#endif
        if let appVersionString = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            if AppVars.shared.didShowWhatsNewAppVersion.compare("4.5", options: .numeric) == .orderedAscending,
               appVersionString.compare(AppVars.shared.didShowWhatsNewAppVersion, options: .numeric) == .orderedDescending {
                // Display What's New in Piwigo
                let whatsNewSB = UIStoryboard(name: "WhatsNewViewController", bundle: nil)
                guard let whatsNewVC = whatsNewSB.instantiateViewController(withIdentifier: "WhatsNewViewController") as? WhatsNewViewController
                else { preconditionFailure("Could not load WhatsNewViewController") }
                if view.layoutTraitCollection.hasRegularWidthAndHeight == false {
                    whatsNewVC.modalPresentationStyle = .pageSheet
                    whatsNewVC.isModalInPresentation = true
                    if let sheet = whatsNewVC.sheetPresentationController {
                        sheet.detents = [.medium()]
                        sheet.prefersGrabberVisible = false
                        sheet.preferredCornerRadius = 40
                    }
                    present(whatsNewVC, animated: true)
                }
                else {
                    // Present the view in a form sheet of the width of the settings view
                    whatsNewVC.modalTransitionStyle = .coverVertical
                    whatsNewVC.modalPresentationStyle = .formSheet
                    whatsNewVC.isModalInPresentation = true
                    let windowBounds = view.window?.bounds ?? .zero
                    whatsNewVC.popoverPresentationController?.sourceRect = CGRect(
                        x: windowBounds.midX, y: windowBounds.midY,
                        width: 0, height: 0)
                    whatsNewVC.preferredContentSize = CGSize(
                        width: pwgPadSettingsWidth,
                        height: ceil(windowBounds.height > windowBounds.width ? windowBounds.height / 2 : windowBounds.height * 2/3))
                    present(whatsNewVC, animated: true)
                }
                return true
            } else {
                // Store current version for future use
                AppVars.shared.didShowWhatsNewAppVersion = appVersionString
            }
        }
        return false
    }
    
    /// Presents the help views the user has not seen yet, when showing regular albums. Returns true if some were presented.
    private func presentHelpViewsIfNeeded() -> Bool {
        // Display help views only when showing regular albums
        // and less than once a day
        let dateOfLastHelpView = AppVars.shared.dateOfLastHelpView
        let diff = Date.timeIntervalSinceReferenceDate - dateOfLastHelpView
        if categoryId <= 0 || diff > TimeInterval(86400) { return false }
        
        // Determine which help pages should be presented
        var displayHelpPagesWithID = [UInt16]()
        if nberOfImages() > 5,
           (AppVars.shared.didWatchHelpViews & 0b00000000_00000001) == 0 {
            displayHelpPagesWithID.append(1) // i.e. multiple selection of images
        }
        if nberOfAlbums() > 2, userData.hasAdminRights {
            if (AppVars.shared.didWatchHelpViews & 0b00000000_00000100) == 0 {
                displayHelpPagesWithID.append(3) // i.e. management of albums w/ description
            }
            if (AppVars.shared.didWatchHelpViews & 0b00000001_00000000) == 0 {
                displayHelpPagesWithID.append(9) // i.e. management of albums w/o description
            }
        }
        if albumData.upperIds.count > 3,
           (AppVars.shared.didWatchHelpViews & 0b00000000_10000000) == 0 {
            displayHelpPagesWithID.append(8) // i.e. back to parent album
        }
        if displayHelpPagesWithID.count > 0 {
            // Present unseen help views
            let helpVC = HelpUtilities.getHelpViewController(showingPagesWithIDs: displayHelpPagesWithID)
            if view.layoutTraitCollection.hasRegularWidthAndHeight == false {
                helpVC.popoverPresentationController?.permittedArrowDirections = .up
                present(helpVC, animated: true)
            } else {
                helpVC.modalPresentationStyle = UIModalPresentationStyle.formSheet
                helpVC.modalTransitionStyle = UIModalTransitionStyle.coverVertical
                present(helpVC, animated: true)
            }
            return true
        }
        return false
    }

    /// Invites the user to update the app when the App Store offers a newer version,
    /// once per version (see AppUpdateChecker), from the root album only.
    private func inviteToUpdateAppIfNeeded() {
        guard categoryId == Int32.zero else { return }

        /// Uncomment the next lines to simulate a new version on the App Store
        /// (the App Store is not queried for the next 24 hours):
#if DEBUG
//AppVars.shared.dateOfLastUpdateCheck = Date.timeIntervalSinceReferenceDate
//AppVars.shared.latestStoreVersion = "99.0"
//AppVars.shared.latestStoreURL = "https://apps.apple.com/app/piwigo/id472225196"
//AppVars.shared.latestStoreMinimumOS = "16.0"    // Use "99.0" to check that no alert is shown
//AppVars.shared.lastInvitedStoreVersion = ""
#endif
        Task {
            guard let update = await AppUpdateChecker.updateToPropose() else { return }

            // Do not interfere with another view being presented or with another album
            /// The invitation will come again the next time the root album appears.
            guard presentedViewController == nil,
                  navigationController?.topViewController === self,
                  view.window != nil
            else { return }

            AppUpdateChecker.markInvitationAsShown(for: update)
            let updateAction = UIAlertAction(title: String(localized: "appUpdate_update", comment: "Update"),
                                             style: .default) { _ in
                UIApplication.shared.open(update.storeURL)
            }
            let laterAction = UIAlertAction(title: String(localized: "appUpdate_later", comment: "Later"),
                                            style: .cancel)
            unsafe presentPiwigoAlert(withTitle: String(localized: "appUpdate_title", comment: "New Version Available"),
                                      message: String(format: String(localized: "appUpdate_message", comment: "Piwigo %@ is available on the App Store. Would you like to update now?"), update.version),
                                      actions: [laterAction, updateAction])
        }
    }
}


// MARK: - MFMailComposeViewControllerDelegate
extension AlbumViewController: @MainActor MFMailComposeViewControllerDelegate {
    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: (any Error)?) {
        // Check the result or perform other tasks.

        // Dismiss the mail compose view controller.
        dismiss(animated: true)
    }
}
