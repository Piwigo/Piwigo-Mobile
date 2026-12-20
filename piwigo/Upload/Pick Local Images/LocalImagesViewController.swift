//
//  LocalImagesViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 25 March 2019.
//  Copyright © 2019 Piwigo.org. All rights reserved.
//
//  Converted to Swift 5.1 by Eddy Lelièvre-Berna on 18/04/2020
//

import CoreData
import Photos
import UIKit
import PwgKit
import PwgUploadKit
import PwgCacheKit
import PwgUIKit

enum SectionType: Int {
    case month
    case week
    case day
    case none
}

final class LocalImagesViewController: UIViewController
{
    // MARK: - Core Data Objects
    @MainActor
    lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext
    var userData: UserProperties!
    
    
    // MARK: - Core Data Source
    lazy var fetchUploadRequest: NSFetchRequest = {
        let fetchRequest = Upload.fetchRequest()
        // Priority to uploads requested manually, oldest ones first
        var sortDescriptors = [NSSortDescriptor(key: #keyPath(Upload.markedForAutoUpload), ascending: true)]
        sortDescriptors.append(NSSortDescriptor(key: #keyPath(Upload.requestDate), ascending: true))
        // Both halves of a Live Photo are requested at the very same date: this last descriptor
        // gives them a defined order, as in the fetch request of the UploadProvider.
        sortDescriptors.append(NSSortDescriptor(key: #keyPath(Upload.assetPart), ascending: true))
        fetchRequest.sortDescriptors = sortDescriptors
        
        // Retrieves upload requests
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
        andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.shouldRefreshRefetchedObjects = true
        return fetchRequest
    }()
    
    public lazy var uploads: NSFetchedResultsController<Upload> = {
        let uploads = NSFetchedResultsController(fetchRequest: fetchUploadRequest,
                                                 managedObjectContext: self.mainContext,
                                                 sectionNameKeyPath: nil,
                                                 cacheName: nil)
        unsafe uploads.delegate = self
        return uploads
    }()
    
    
    // MARK: - Variables and Cached Values
    var fetchedImages: PHFetchResult<PHAsset>!      // Collection of images in selected non-empty local album, newest first
    var sortType = SectionType(rawValue: Int(UploadVars.shared.localImagesGroupingRaw)) ?? .none
                                                    // Images grouped by Day, Week, Month or None, as chosen last time
    var appliedGrouping: SectionType = .none        // Grouping of the sections shown, which waits for the sections to be built
    var layout = PhotoLibraryLayout.single(count: 0)    // Sections shown, for the grouping and sort order in use
    var layouts: PhotoLibraryLayouts?               // Day, week and month sections, nil until they are built
    var isWaitingForSections = false                // A grouping was chosen before its sections were built
    var generation = 0                              // Identifies the fetched images the background jobs work on
    var layoutsTask: Task<Void, Never>?             // Builds the sections of the groupings
    var uploadsTask: Task<Void, Never>?             // Finds the positions of the images with an upload request
    var changeTask: Task<Void, Never>?              // Prepares the data after a change of the Photo Library
    let assetCache: NSCache<NSNumber, PHAsset> = {   // Assets by position, filled by prefetching
        let cache = NSCache<NSNumber, PHAsset>()
        cache.countLimit = 3_000
        return cache
    }()
    
    var selection = PhotoLibrarySelection()         // Images selected for upload, by position
    var uploadStates = [String: pwgUploadState]()   // State of the upload request of each asset, by local identifier
    var uploadPositions = [String: Int]()           // Position of the assets which have an upload request
    var queuedPositions = IndexSet()                // Same positions: those images cannot be selected
    var deletableUploads = Set<String>()            // Identifiers of the assets with an upload request which can be deleted
    var uploadsOutsideAlbum = Set<String>()         // Identifiers of the upload requests of assets of other albums
    var resolvingUploads = Set<String>()            // Identifiers whose position is being looked for
    var isIndexingUploads = true                    // Positions of the uploaded or queued images not known yet
    var needsPreparation = false                    // The background jobs were stopped before they were done
    var imagesBeingTouched = [IndexPath]()          // Array of indexPaths of touched images
    var uploadRequests = [UploadProperties]()       // Array of upload requests
    
    lazy var imageCellSize: CGSize = getImageCellSize()
    let defaultImageHeaderHeight: CGFloat = 42.0
    lazy var imageHeaderHeight: CGFloat = defaultImageHeaderHeight
    
    
    // MARK: - View
    var categoryId: Int32 = AlbumVars.shared.defaultCategory
    var categoryCurrentCounter: Int64 = UploadVars.shared.categoryCounterInit
    weak var albumDelegate: (any AlbumViewControllerDelegate)?
    var imageCollectionId: String = String()
    var imageCollectionName: String = String()
    
    @IBOutlet weak var localImagesCollection: UICollectionView!
    @IBOutlet weak var collectionFlowLayout: UICollectionViewFlowLayout!
    
    var cancelBarButton: UIBarButtonItem?           // For cancelling the selection of images
    var uploadBarButton: UIBarButtonItem?           // for uploading selected images
    var trashBarButton: UIBarButtonItem?            // For deleting uploaded images in regular width and height
    var actionBarButton: UIBarButtonItem?           // on iPhone:
                                                    //  - for reversing the sort order
                                                    //  - for grouping by day, week or month (or not)
                                                    //  - for deleting uploaded images
                                                    //  - for selecting images in the Photo Library
                                                    //  - for allowing to re-upload images
                                                    // on iPad:
                                                    //  - for reversing the sort order
                                                    //  - for grouping by day, week or month (or not)
                                                    //  - for selecting images in the Photo Library
                                                    //  - for allowing to re-upload images
    var reUploadAllowed = false
    
    
    // MARK: - View Lifecycle
    /// Option adopted for the assets whose upload was requested, by local identifier.
    /// A cell needs it to expect the right number of upload requests while its asset is
    /// uploading, which may differ from the default when the user overrode it. Assets which
    /// are not uploading are not listed and fall back to the default.
    var livePhotoOptionByIdentifier = [String: pwgUploadLivePhotoAs]()
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Initialise headers height
        updateContentSizes(for: traitCollection.preferredContentSizeCategory)
        
        // Collection view - Register the cell before using it
        collectionFlowLayout?.scrollDirection = .vertical
        localImagesCollection?.register(UINib(nibName: "LocalImageCollectionViewCell", bundle: nil), forCellWithReuseIdentifier: "LocalImageCollectionViewCell")
        localImagesCollection?.accessibilityIdentifier = "CameraRoll"
        if #available(iOS 26.0, *) {
            collectionFlowLayout?.sectionHeadersPinToVisibleBounds = false
        } else {
            collectionFlowLayout?.sectionHeadersPinToVisibleBounds = true
        }
        
        // Pan gesture for selecting a series of images by swiping over the cells
        // (gestureRecognizerShouldBegin restricts it to horizontal pans,
        // so it does not interfere with the vertical scrolling)
        let imageSeriesRecognizer = UIPanGestureRecognizer(target: self, action: #selector(touchedImages(_:)))
        imageSeriesRecognizer.minimumNumberOfTouches = 1
        imageSeriesRecognizer.maximumNumberOfTouches = 1
        imageSeriesRecognizer.cancelsTouchesInView = false
        imageSeriesRecognizer.delegate = self
        localImagesCollection?.addGestureRecognizer(imageSeriesRecognizer)
        
        // Check collection Id
        if imageCollectionId.count == 0 {
            PhotosFetch.shared.showPhotosLibraryAccessRestricted(in: self)
        }
        
        // Fetch a specific path of the Photo Library to reduce the workload
        // and store the fetched assets for future use
        fetchImagesByCreationDate()
        
        // We provide the state of the upload requests at once
        // so that we can show images in upload queue at start
        // and prevent their selection
        do {
            try uploads.performFetch()
        } catch {
            #if DEBUG
            debugPrint("Error: \(error.localizedDescription)")
            #endif
        }
        uploadStates = currentUploadStates()
        
        // At start, there is no image selected and images are not grouped:
        // the images are shown at once, the rest is prepared in the background
        updateLayout()
        localImagesCollection?.prefetchDataSource = self
        startPreparation()
        
        // Navigation bar
        navigationController?.navigationBar.accessibilityIdentifier = "org.piwigo.upload.images.navigation"
        
        // The cancel button is used to cancel the selection of images to upload
        cancelBarButton = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelSelect))
        cancelBarButton?.accessibilityIdentifier = "cancelLocalImages"
        
        // The upload button is available after having selecting images
        if #available(iOS 17.0, *) {
            uploadBarButton = UIBarButtonItem(image: UIImage(systemName: "arrowshape.up.fill"),
                                              style: .plain, target: self, action: #selector(didTapUploadButton))
        } else {
            // Fallback on previous version
            uploadBarButton = UIBarButtonItem(image: UIImage(named: "arrowshape.up.fill"),
                                              style: .plain, target: self, action: #selector(didTapUploadButton))
        }
        uploadBarButton?.isEnabled = false
        uploadBarButton?.accessibilityIdentifier = "org.piwigo.upload.images.upload"
        uploadBarButton?.accessibilityLabel = String(localized: "tabBar_upload", comment: "Upload")
        
        // The action button proposes:
        /// - to swap between ascending and descending sort orders,
        /// - to choose one of the 4 grouping options,
        /// - to select new photos in the Photo Library if the user did not grant full access to the Photo Library,
        /// - to allow/disallow re-uploading photos,
        /// - and to delete photos already uploaded to the Piwigo server when the trash button is not presented.
        var children: [UIMenuElement?] = [swapOrderAction(), groupMenu(),
                                          selectPhotosMenu(), reUploadAction()]
        if view.layoutTraitCollection.hasRegularWidthAndHeight == false {
            children.append(deleteMenu())
        }
        let menu = UIMenu(title: "", children: children.compactMap({$0}))
        if #available(iOS 26.0, *) {
            actionBarButton = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: menu)
        } else {
            // Fallback on previous version
            actionBarButton = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: menu)
        }
        actionBarButton?.accessibilityIdentifier = "Action"
        actionBarButton?.accessibilityLabel = String(localized: "moreOptions_title", comment: "More")

        // In regular width and height, the deletion of photos already uploaded to a Piwigo server
        // is performed with this trash button. Created in all cases since size classes may change.
        trashBarButton = UIBarButtonItem(barButtonSystemItem: .trash, target: self, action: #selector(self.deleteUploadedImages))
        trashBarButton?.isEnabled = false
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the views
        view.backgroundColor = PwgColor.background
        
        // Navigation bar appearance
        navigationController?.navigationBar.configAppearance(withLargeTitles: false)
        
        // Collection view
        localImagesCollection.indicatorStyle = UIVars.shared.isDarkPaletteActive ? .white : .black
        localImagesCollection.reloadData()
    }
        
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Set colors, fonts, etc.
        applyColorPalette()
        
        // Update navigation bar and title
        updateNavBar()
        
        // Resume the background jobs if they were stopped
        if needsPreparation {
            needsPreparation = false
            startPreparation()
        }
        
        // Register Photo Library changes
        PHPhotoLibrary.shared().register(self)
        
        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        
        // Register upload progress
        NotificationCenter.default.addObserver(self, selector: #selector(applyUploadProgress),
                                               name: Notification.Name.pwgUploadProgress, object: nil)
        
        // Register font changes
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeContentSizeCategory),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
        
        // Prevent device from sleeping if uploads are in progress before iOS 26
        if #unavailable(iOS 26.0) {
            UIApplication.shared.isIdleTimerDisabled = (UploadVars.shared.nberOfUploadsToComplete > 0)
        }
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        
        // Save position of collection view
        if localImagesCollection.visibleCells.count > 0,
           let cell = localImagesCollection.visibleCells.first {
            if let indexPath = localImagesCollection.indexPath(for: cell) {
                // Reload collection with appropriate cell sizes
                coordinator.animate(alongsideTransition: { [self] _ in
                    self.updateNavBar()
                    self.imageCellSize = self.getImageCellSize()
                    self.localImagesCollection.reloadData()
                    
                    // Scroll to previous position
                    self.localImagesCollection.scrollToItem(at: indexPath, at: .centeredVertically, animated: true)
                })
            }
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // Stop the background jobs, to be started again if the view appears before they are done
        if layouts == nil || isIndexingUploads { needsPreparation = true }
        cancelPreparation()
        
        // Allow device to sleep
        UIApplication.shared.isIdleTimerDisabled = false
        
        // Resume upload operations in background queue
        if UploadVars.shared.isPaused {
            UploadVars.shared.isPaused = false
            Task(priority: .utility) { @UploadManagerActor in
                #if os(iOS) && !targetEnvironment(macCatalyst) && !targetEnvironment(simulator)
                if #available(iOS 26.0, *) {
                    // Launch new continued upload task if possible
                    if UploadVars.shared.isContinuedProcessingTaskActive == false {
                        UploadManager.shared.runContinuedUploadTask()
                    }
                }
                else {
                    // Process next uploads if possible
                    await UploadManagerActor.shared.processNextUpload()
                }
                #elseif targetEnvironment(macCatalyst) || targetEnvironment(simulator)
                // Process next uploads if possible
                await UploadManagerActor.shared.processNextUpload()
                #endif
            }
        }
    }
    
    deinit {
        // Unregister Photo Library changes
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
        
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
        #if DEBUG
        debugPrint("••> LocalImagesViewController released memory")
        #endif
    }
    

    // MARK: - Content Sizes
    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        // Update content sizes
        guard let info = notification.userInfo,
              let contentSizeCategory = info[UIContentSizeCategory.newValueUserInfoKey] as? UIContentSizeCategory
        else { return }
        updateContentSizes(for: contentSizeCategory)
        
        // Apply modifications
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            
            // Invalidate layout to recalculate cell sizes
            self.localImagesCollection.collectionViewLayout.invalidateLayout()
            
            // Reload visible cells, headers, and footers
            self.localImagesCollection.reloadData()
            
            // Update navigation bar
            self.navigationController?.navigationBar.configAppearance(withLargeTitles: false)
            self.updateNavBar()
        }
    }
    
    private func updateContentSizes(for contentSizeCategory: UIContentSizeCategory) {
        // Constants
        let contentSizeCategory = UIApplication.shared.preferredContentSizeCategory
        
        // Set cell size according to the selected category
        /// https://developer.apple.com/design/human-interface-guidelines/typography#Specifications
        switch contentSizeCategory {
        case .extraSmall:
            // Image section header height: Subhead 12 pnts + Footnote 12 pnts
            imageHeaderHeight = defaultImageHeaderHeight - 3.0 - 1.0
        case .small:
            // Image section header height: Subhead 13 pnts + Footnote 12 pnts
            imageHeaderHeight = defaultImageHeaderHeight - 2.0 - 1.0
        case .medium:
            // Image section header height: Subhead 14 pnts + Footnote 12 pnts
            imageHeaderHeight = defaultImageHeaderHeight - 1.0 - 1.0
        case .large:    // default style
            // Image section header height: Subhead 15 pnts + Footnote 13 pnts
            imageHeaderHeight = defaultImageHeaderHeight
        case .extraLarge:
            // Image section header height: Subhead 17 pnts + Footnote 15 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 2.0 + 2.0
        case .extraExtraLarge:
            // Image section header height: Subhead 19 pnts + Footnote 17 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 4.0 + 4.0
        case .extraExtraExtraLarge:
            // Image section header height: Subhead 21 pnts + Footnote 19 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 6.0 + 6.0
        case .accessibilityMedium:
            // Image section header height: Subhead 25 pnts + Footnote 23 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 10.0 - 17.0
        case .accessibilityLarge:
            // Image section header height: Subhead 30 pnts + Footnote 27 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 15.0 - 17.0
        case .accessibilityExtraLarge:
            // Image section header height: Subhead 36 pnts + Footnote 33 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 21.0 - 17.0
        case .accessibilityExtraExtraLarge:
            // Image section header height: Subhead 42 pnts + Footnote 38 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 27.0 - 17.0
        case .accessibilityExtraExtraExtraLarge:
            // Image section header height: Subhead 49 pnts + Footnote 44 pnts
            imageHeaderHeight = defaultImageHeaderHeight + 34.0 - 17.0
        case .unspecified:
            fallthrough
        default:
            imageHeaderHeight = defaultImageHeaderHeight
        }
    }
}
