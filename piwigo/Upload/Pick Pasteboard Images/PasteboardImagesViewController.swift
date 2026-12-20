//
//  PasteboardImagesViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 6 December 2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import CoreData
import MobileCoreServices
import Photos
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

final class PasteboardImagesViewController: UIViewController, UIScrollViewDelegate {
    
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
        // Pasteboard objects never yield two halves, but this last descriptor keeps the order of
        // requests sharing a date defined, as in the fetch request of the UploadProvider.
        sortDescriptors.append(NSSortDescriptor(key: #keyPath(Upload.assetPart), ascending: true))
        fetchRequest.sortDescriptors = sortDescriptors

        // Retrieves only non-completed upload requests
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
        andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        return fetchRequest
    }()

    public lazy var uploads: NSFetchedResultsController<Upload> = {
        let uploads = NSFetchedResultsController(fetchRequest: fetchUploadRequest,
                                                 managedObjectContext: mainContext,
                                                 sectionNameKeyPath: nil,
                                                 cacheName: nil)
        unsafe uploads.delegate = self
        return uploads
    }()
    

    // MARK: - Variables and Cached Values
    var categoryId: Int32 = AlbumVars.shared.defaultCategory
    var categoryCurrentCounter: Int64 = UploadVars.shared.categoryCounterInit
    weak var albumDelegate: (any AlbumViewControllerDelegate)?
    var reUploadAllowed = false

    let pendingOperations = PendingOperations()     // Operations in queue for preparing files
    var generation = 0                              // Identifies the objects retrieved from the pasteboard
    lazy var imageCellSize: CGSize = getImageCellSize()

    var selection = PhotoLibrarySelection()         // Images selected for upload, by position in the pasteboard objects
    var uploadStatesByIdentifier = [String: pwgUploadState]()   // State of the upload request of each image, by identifier
    var uploadStatesByMD5 = [String: pwgUploadState]()          // Same by MD5 checksum, to recognise an image copied again
    var uploadedImages = [String: String]()         // Identifier of the upload request of the images uploaded earlier, by MD5 checksum of the pasteboard data
    var queuedPositions = IndexSet()                // Positions of the images which already have an upload request
    var imagesBeingTouched = [IndexPath]()          // Array of indexPaths of touched images
    var uploadRequests = [UploadProperties]()       // Array of upload requests

    // Collection of images in the pasteboard
    var pbObjects = [PasteboardObject]()            // Objects in pasteboard
    var pbChangeCount = -1                          // Pasteboard change count at last retrieve
    lazy var pasteboardTypes : [String] = {
        var types = [UTType.image.identifier, UTType.movie.identifier]
        if ServerVars.shared.serverFileTypes.contains("pdf") {
            types.append(UTType.pdf.identifier)
        }
        if ServerVars.shared.serverFileTypes.contains("eps") {
            types.append(UTType.eps.identifier)
        }
        // GIF is already covered by the generic image type above, so this entry does not
        // widen the item set: it only tells checkPasteboard() that a GIF representation
        // may be preferred to the other image representations of the same item.
        if ServerVars.shared.serverFileTypes.contains("gif") {
            types.append(UTType.gif.identifier)
        }
        return types
    }()
    
    
    // MARK: - View
    @IBOutlet weak var localImagesCollection: UICollectionView!
    @IBOutlet weak var collectionFlowLayout: UICollectionViewFlowLayout!
        
    // Buttons
    var cancelBarButton: UIBarButtonItem!               // For cancelling the selection of images
    var uploadBarButton: UIBarButtonItem!               // for uploading selected images
    var actionBarButton: UIBarButtonItem!               // For allowing to re-upload images


    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Collection view — Register the cell before using it
        collectionFlowLayout?.scrollDirection = .vertical
        localImagesCollection?.register(UINib(nibName: "LocalImageCollectionViewCell", bundle: nil), forCellWithReuseIdentifier: "LocalImageCollectionViewCell")
        localImagesCollection?.accessibilityIdentifier = "Pasteboard"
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
        
        // We provide the state of the upload requests
        // so that we can show images in upload queue at start
        // and prevent their selection
        do {
            try uploads.performFetch()
        } catch {
            #if DEBUG
            debugPrint("Error: \(error.localizedDescription)")
            #endif
        }
        refreshUploadStates()
        forgetDeletedUploads()
        
        // Navigation bar
        navigationController?.navigationBar.accessibilityIdentifier = "PasteboardImagesNav"
        
        // The cancel button is used to cancel the selection of images to upload (left side of navigation bar)
        cancelBarButton = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelSelect))
        cancelBarButton.accessibilityIdentifier = "Cancel"
        
        // The upload button is available after having selecting images
        if #available(iOS 17.0, *) {
            uploadBarButton = UIBarButtonItem(image: UIImage(systemName: "arrowshape.up.fill"),
                                              style: .plain, target: self, action: #selector(didTapUploadButton))
        } else {
            // Fallback on previous version
            uploadBarButton = UIBarButtonItem(image: UIImage(named: "arrowshape.up.fill"),
                                              style: .plain, target: self, action: #selector(didTapUploadButton))
        }
        uploadBarButton.isEnabled = false
        uploadBarButton.accessibilityIdentifier = "Upload"
        uploadBarButton.accessibilityLabel = String(localized: "tabBar_upload", comment: "Upload")
        
        // Title
        title = String(localized: "categoryUpload_pasteboard", comment: "Clipboard")

        // Retrieve pasteboard objects, store them in the Uploads directory
        // and refresh the collection view (must be called after the creation of the bar buttons)
        checkPasteboard()

        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)

        // Register upload progress
        NotificationCenter.default.addObserver(self, selector: #selector(applyUploadProgress),
                                               name: Notification.Name.pwgUploadProgress, object: nil)

        // Register app becoming active for updating the pasteboard
        NotificationCenter.default.addObserver(self, selector: #selector(checkPasteboard),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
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

        // Prepare again the objects whose preparation was stopped when the view disappeared
        resumePreparation()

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
                // Reload the tableview on orientation change, to match the new width of the table.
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
        
        // Cancel operations if needed, they will be started again if the view appears
        pendingOperations.preparationQueue.cancelAllOperations()
        pendingOperations.preparationsInProgress.removeAll()

        // Allow device to sleep
        UIApplication.shared.isIdleTimerDisabled = false
    }

    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
        #if DEBUG
        debugPrint("••> PasteboardImagesViewController released memory")
        #endif
    }

    
    // MARK: - Show Upload Options
    @objc func didTapUploadButton() {
        // Upload requests of the selected images, in the order they are shown
        uploadRequests = selection.positions.compactMap { position in
            guard position < pbObjects.count else { return nil }
            return UploadProperties(localIdentifier: pbObjects[position].identifier,
                                    fileName: pbObjects[position].fileName, category: categoryId)
        }
        if uploadRequests.isEmpty { return }

        // Show upload parameter views
        presentUploadOptions()
    }

    /// Presents the upload parameter views for the requests stored in "uploadRequests"
    func presentUploadOptions() {
        // Disable buttons
        cancelBarButton?.isEnabled = false
        uploadBarButton?.isEnabled = false
        actionBarButton?.isEnabled = false

        // Show upload parameter views
        let uploadSwitchSB = UIStoryboard(name: "UploadSwitchViewController", bundle: nil)
        guard let uploadSwitchVC = uploadSwitchSB.instantiateViewController(withIdentifier: "UploadSwitchViewController") as? UploadSwitchViewController
        else { preconditionFailure("Could not load UploadSwitchViewController") }
        
        uploadSwitchVC.delegate = self
        uploadSwitchVC.userData = self.userData
        uploadSwitchVC.categoryId = self.categoryId
        uploadSwitchVC.categoryCurrentCounter = self.categoryCurrentCounter
        uploadSwitchVC.canDeleteImages = false
        uploadSwitchVC.uploadRequests = self.uploadRequests
        
        // Push Edit view embedded in navigation controller
        let navController = UINavigationController(rootViewController: uploadSwitchVC)
        #if targetEnvironment(macCatalyst)
        navController.modalPresentationStyle = .formSheet
        navController.modalTransitionStyle = .coverVertical
        #else
        navController.modalPresentationStyle = .popover
        navController.modalTransitionStyle = .coverVertical
        navController.popoverPresentationController?.sourceView = view
        navController.popoverPresentationController?.barButtonItem = uploadBarButton
        navController.popoverPresentationController?.permittedArrowDirections = .up
        #endif
        present(navController, animated: true)
    }
}
