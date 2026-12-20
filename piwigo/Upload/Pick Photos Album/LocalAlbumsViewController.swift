//
//  LocalAlbumsViewController.swift
//  piwigo
//
//  Created by Spencer Baker on 3/31/15.
//  Copyright (c) 2015 bakercrew. All rights reserved.
//
//  Converted to Swift 5.1 by Eddy Lelièvre-Berna on 13/04/2020
//

import CoreData
import MobileCoreServices
import Photos
import PhotosUI
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

@MainActor
protocol LocalAlbumsSelectorDelegate: NSObjectProtocol {
    func didSelectPhotoAlbum(withId: String)
}

final class LocalAlbumsViewController: UIViewController {
    
    weak var delegate: (any LocalAlbumsSelectorDelegate)?
    
    @IBOutlet var localAlbumsTableView: UITableView!
    
    var categoryId: Int32 = AlbumVars.shared.defaultCategory
    var categoryCurrentCounter: Int64 = UploadVars.shared.categoryCounterInit
    var userData: UserProperties!
    weak var albumDelegate: (any AlbumViewControllerDelegate)?
    
    // Actions to perform after selection
    enum pwgAlbumSelectAction : Int {
        case none
        case presentLocalAlbum
        case setAutoUploadAlbum
    }
    var wantedAction: pwgAlbumSelectAction = .none
    
    private var selectPhotoLibraryItemsButton: UIBarButtonItem?
    private var cancelBarButton: UIBarButtonItem?
    var hasImagesInPasteboard: Bool = false
    private var pasteboardChangeCount: Int = .min
    private var pasteboardTimer: Timer?
    
    let maxNberOfAlbumsInSection = 23
    var hasLimitedNberOfAlbums: [LocalAlbumType : Bool] = [.pasteboard   : false,
                                                           .localAlbums  : false,
                                                           .eventsAlbums : false,
                                                           .syncedAlbums : false,
                                                           .facesAlbums  : false,
                                                           .sharedAlbums : false,
                                                           .mediaTypes   : false,
                                                           .otherAlbums  : false]
    lazy var localAlbumsProvider: LocalAlbumsProvider = {
        let provider = LocalAlbumsProvider.shared
        provider.fetchedLocalAlbumsDelegate = self
        provider.includingEmptyAlbums = (wantedAction == .setAutoUploadAlbum)
        return provider
    }()
    lazy var pasteboardTypes : [String] = {
        var types = [UTType.image.identifier, UTType.movie.identifier]
        if ServerVars.shared.serverFileTypes.contains("pdf") {
            types.append(UTType.pdf.identifier)
        }
        if ServerVars.shared.serverFileTypes.contains("eps") {
            types.append(UTType.eps.identifier)
        }
        return types
    }()
        
    
    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Title
        title = String(localized: "localAlbums", comment: "Photo Library")
        
        // Button for selecting Photo Library items (.limited access mode)
        selectPhotoLibraryItemsButton = UIBarButtonItem(barButtonSystemItem: .camera, target: self, action: #selector(selectPhotoLibraryItems))
        
        // Button for returning to albums/images collections
        cancelBarButton = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(quitUpload))
        cancelBarButton?.accessibilityIdentifier = "cancelLocalAlbums"
                
        // Table view identifier
        localAlbumsTableView?.accessibilityIdentifier = "album selector"
        localAlbumsTableView?.rowHeight = UITableView.automaticDimension
        localAlbumsTableView?.estimatedRowHeight = TableViewUtilities.rowHeight

        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        
        // Register font changes
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeContentSizeCategory),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
        
        // Register app becoming active for updating the pasteboard
        NotificationCenter.default.addObserver(self, selector: #selector(checkPasteboard),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }
    
    @objc func selectPhotoLibraryItems() {
        // Proposes to change the Photo Library selection
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self)
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the view
        view.backgroundColor = PwgColor.background
        
        // Navigation bar appearance
        navigationController?.navigationBar.configAppearance(withLargeTitles: false)
        
        // Table view
        setTableViewMainHeader()
        localAlbumsTableView?.separatorColor = PwgColor.separator
        localAlbumsTableView?.indicatorStyle = UIVars.shared.isDarkPaletteActive ? .white : .black
        localAlbumsTableView?.reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Determine what to do after selection
        if let caller = delegate {
            if caller is AutoUploadViewController {
                wantedAction = .setAutoUploadAlbum
            } else {
                wantedAction = .none
            }
        } else {
            // The user wishes to upload photos
            wantedAction = .presentLocalAlbum
            
            // Navigation "Cancel" button and identifier
            navigationItem.setLeftBarButton(cancelBarButton, animated: true)
            navigationController?.navigationBar.accessibilityIdentifier = "org.piwigo.upload.album.navigation"
            
            // Check if there are photos/videos in the pasteboard
            let testTypes = UIPasteboard.general.contains(pasteboardTypes: pasteboardTypes) ? true : false
            let nberPhotos = UIPasteboard.general.itemSet(withPasteboardTypes: pasteboardTypes)?.count ?? 0
            hasImagesInPasteboard = testTypes && (nberPhotos > 0)
            pasteboardChangeCount = UIPasteboard.general.changeCount
        }
        
        // Set colors, fonts, etc.
        applyColorPalette()
        
        // Hide toolbar when returning from the LocalImages / PasteboardImages views
        navigationController?.isToolbarHidden = true
        
        // Navigation "Select Photo Library items" button
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited {
            navigationItem.setRightBarButton(selectPhotoLibraryItemsButton, animated: true)
        }
        
        // Register Low Power Mode status
        NotificationCenter.default.addObserver(self, selector: #selector(setTableViewMainHeader),
                                               name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
        
        // Register Thermal State notification
        NotificationCenter.default.addObserver(self, selector: #selector(setTableViewMainHeader),
                                               name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        
        // Save position of collection view
        if localAlbumsTableView.visibleCells.count > 0,
           let cell = localAlbumsTableView.visibleCells.first {
            if let indexPath = localAlbumsTableView.indexPath(for: cell) {
                // Reload the tableview on orientation change, to match the new width of the table.
                coordinator.animate(alongsideTransition: { [self] _ in
                    self.setTableViewMainHeader()
                    self.localAlbumsTableView.reloadData()
                    
                    // Scroll to previous position
                    self.localAlbumsTableView.scrollToRow(at: indexPath, at: .middle, animated: true)
                })
            }
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        // Update title of current scene (iPad only)
        view.window?.windowScene?.title = String(localized: "tabBar_upload", comment: "Upload")
        
        // Watch the pasteboard while the view is visible
        if wantedAction != .setAutoUploadAlbum {
            startPasteboardTimer()
        }
        
        // Show HUD while fetching local albums
        if self.localAlbumsProvider.didFetchAssetCollections == false {
            self.navigationController?.showHUD(withTitle: Localized.loading,
                detail: Localized.tabBar_albums, minWidth: 200)
        }
        
        // Fetch local albums in background thread
        // LocalAlbumsProvider is not Sendable yet: its shared instance is still used from this
        // background queue, as before, until the provider itself is made concurrency-safe.
        nonisolated(unsafe) let provider = localAlbumsProvider
        let maxNberOfAlbums = maxNberOfAlbumsInSection
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            guard self != nil else { return }

            // Fetch and filter asset collections
            provider.fetchAssetCollections()
            provider.filterLocalAlbums()
            
            // Determine limiters, applied on the main thread
            let albumCounts: [LocalAlbumType : Int] = [.localAlbums  : provider.localAlbums.count,
                                                       .eventsAlbums : provider.eventsAlbums.count,
                                                       .syncedAlbums : provider.syncedAlbums.count,
                                                       .facesAlbums  : provider.facesAlbums.count,
                                                       .sharedAlbums : provider.sharedAlbums.count,
                                                       .mediaTypes   : provider.mediaTypes.count,
                                                       .otherAlbums  : provider.otherAlbums.count]
            let limitedTypes = albumCounts.filter({ $0.value > maxNberOfAlbums }).map({ $0.key })
            
            // Set limiters and reload data
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for type in limitedTypes {
                    self.hasLimitedNberOfAlbums[type] = true
                }
                self.navigationController?.hideHUD { [weak self] in
                    self?.localAlbumsTableView?.reloadData()
                }
            }
        }
    }
    
    @objc func checkPasteboard() {
        DispatchQueue.main.async { [self] in
            // Don't consider the pasteboard if the cateogry is null.
            if wantedAction == .setAutoUploadAlbum { return }
            
            // Are there images in the pasteboard?
            let testTypes = UIPasteboard.general.contains(pasteboardTypes: pasteboardTypes) ? true : false
            let nberPhotos = UIPasteboard.general.itemSet(withPasteboardTypes: pasteboardTypes)?.count ?? 0
            let hasImages = testTypes && (nberPhotos > 0)
            
            // Reload tableView only if the pasteboard content changed.
            // Both tests are needed: the changeCount detects changes which don't flip
            // the boolean (e.g. 3 photos replaced by 1 photo, whose number is displayed
            // in the Clipboard row), while the boolean detects items removed at their
            // expirationDate, for which iOS is not documented to bump the changeCount.
            let changeCount = UIPasteboard.general.changeCount
            if hasImages != hasImagesInPasteboard || changeCount != pasteboardChangeCount {
                hasImagesInPasteboard = hasImages
                pasteboardChangeCount = changeCount
                self.setTableViewMainHeader()
                localAlbumsTableView.reloadData()
            }
        }
    }
    
    // iOS empties the pasteboard silently when its items expire (see the Clear Clipboard
    // privacy setting) and posts no notification for changes made by other apps while
    // this app remains active (e.g. in Split View). So the pasteboard is polled while
    // the view is visible.
    private func startPasteboardTimer() {
        pasteboardTimer?.invalidate()
        pasteboardTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop
            MainActor.assumeIsolated {
                self?.checkPasteboard()
            }
        }
    }
    
    private func stopPasteboardTimer() {
        pasteboardTimer?.invalidate()
        pasteboardTimer = nil
    }
    
    @objc func quitUpload() {
        switch wantedAction {
        case .setAutoUploadAlbum, .none:
            // Should never be called
            navigationController?.popViewController(animated: true)
        default:
            // Leave Upload action and return to albums/images collections
            dismiss(animated: true)
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)

        // Stop watching the pasteboard
        stopPasteboardTimer()

        // If user disallowed access to Photos, there is no album left for selection.
        // So in this case, we return an empty collection name as source for auto-uploading.
        if wantedAction == .setAutoUploadAlbum,
           self.localAlbumsProvider.localAlbums.isEmpty,
           self.localAlbumsProvider.eventsAlbums.isEmpty,
           self.localAlbumsProvider.syncedAlbums.isEmpty,
           self.localAlbumsProvider.facesAlbums.isEmpty,
           self.localAlbumsProvider.sharedAlbums.isEmpty,
           self.localAlbumsProvider.mediaTypes.isEmpty,
           self.localAlbumsProvider.otherAlbums.isEmpty  {
            delegate?.didSelectPhotoAlbum(withId: "")
        }
    }
    
    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    
    
    // MARK: - UITableView - Header
    @MainActor
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        
        // Adapt the main header to the safe area, e.g. when the vertical bar of iPhone Duo moves
        if localAlbumsTableView?.tableHeaderView != nil {
            setTableViewMainHeader()
        }
    }
    
    
    @objc private func setTableViewMainHeader() {
        // May be called from the notification center
        DispatchQueue.main.async { [self] in
            let headerView = SelectCategoryHeaderView(frame: .zero)
            let tableWidth = localAlbumsTableView.bounds.inset(by: localAlbumsTableView.safeAreaInsets).width
            var text = Localized.autoUploadSourceInfo
            switch wantedAction {
            case .presentLocalAlbum:
                if ProcessInfo.processInfo.isLowPowerModeEnabled {
                    text += "\r\r⚠️ " + String(localized: "uploadLowPowerMode", comment: "Low Power Mode enabled") + " ⚠️"
                } else if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) {
                    text += "\r\r⚠️ " + String(localized: "uploadThermalStateHigh", comment: "Thermal state high") + " ⚠️"
                } else if UploadVars.shared.wifiOnlyUploading && !ServerVars.shared.isConnectedToWiFi {
                    text += "\r\r⚠️ " + String(localized: "uploadNoWiFiNetwork", comment: "No Wi-Fi Connection") + " ⚠️"
                }
                headerView.configure(width: min(tableWidth, pwgPadSettingsWidth),
                                     text: text)
                
            case .setAutoUploadAlbum:
                headerView.configure(width: min(tableWidth, pwgPadSubViewWidth),
                                     text: text)
                
            default:
                preconditionFailure("Action not configured in setTableViewMainHeader().")
            }
            localAlbumsTableView.tableHeaderView = headerView
        }
    }
    
    
    // MARK: - Content Sizes
    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        // Update content sizes
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Update header
            self.setTableViewMainHeader()
            
            // Animated update for smoother experience
            self.localAlbumsTableView?.beginUpdates()
            self.localAlbumsTableView?.endUpdates()

            // Update navigation bar
            self.navigationController?.navigationBar.configAppearance(withLargeTitles: true)
        }
    }
}


// MARK: - LocalAlbumsProviderDelegate Methods
extension LocalAlbumsViewController: LocalAlbumsProviderDelegate
{
    nonisolated func didChangePhotoLibrary() {
        // Change notifications may be made on a background queue. Re-dispatch to the
        // main queue before updating the UI.
        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                localAlbumsTableView.reloadData()
            }
        }
    }
}
