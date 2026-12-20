//
//  UploadQueueViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 17/05/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import CoreData
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

final class UploadQueueViewController: UIViewController {
    
    // MARK: - Core Data Object Contexts
    @MainActor
    lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext

    
    // MARK: - Core Data Source
    typealias DataSource = UITableViewDiffableDataSource<String, NSManagedObjectID>
    typealias Snapshot = NSDiffableDataSourceSnapshot<String, NSManagedObjectID>
    /// Stored properties cannot be marked potentially unavailable with '@available'.
    // "private var diffableDataSource: DataSource!" replaced by below lines
    private var _diffableDataSource: NSObject? = nil
    var diffableDataSource: DataSource {
        if _diffableDataSource == nil {
            _diffableDataSource = configDataSource()
        }
        return _diffableDataSource as! DataSource
    }
    
    lazy var fetchPendingRequest: NSFetchRequest = {
        let fetchRequest = Upload.fetchRequest()
        // Sort upload requests by state and date
        // Priority to uploads requested manually, oldest ones first
        var sortDescriptors = [NSSortDescriptor(key: #keyPath(Upload.requestSectionKey), ascending: true)]
        sortDescriptors.append(NSSortDescriptor(key: #keyPath(Upload.markedForAutoUpload), ascending: true))
        sortDescriptors.append(NSSortDescriptor(key: #keyPath(Upload.requestDate), ascending: true))
        // Both halves of a Live Photo are requested at the very same date, so without this last
        // descriptor their relative order is undefined: the fetched results controller may swap
        // the two rows on any update and each cell then adopts the other half's progress.
        sortDescriptors.append(NSSortDescriptor(key: #keyPath(Upload.assetPart), ascending: true))
        fetchRequest.sortDescriptors = sortDescriptors
        
        // Retrieves non-completed upload requests:
        var andPredicates = [NSPredicate]()
        andPredicates.append(NSPredicate(format: "user.server.path == %@", ServerVars.shared.serverPath))
        andPredicates.append(NSPredicate(format: "user.username == %@", ServerVars.shared.username))
        var unwantedStates: [pwgUploadState] = [.finished, .moderated]
        andPredicates.append(NSPredicate(format: "NOT (requestState IN %@)", unwantedStates.map({$0.rawValue})))
        fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
        fetchRequest.fetchBatchSize = 20
        return fetchRequest
    }()
    
    lazy var uploads: NSFetchedResultsController<Upload> = {
        let uploads = NSFetchedResultsController(fetchRequest: fetchPendingRequest,
                                                 managedObjectContext: self.mainContext,
                                                 sectionNameKeyPath: "requestSectionKey",
                                                 cacheName: "org.piwigo.frgd.pendingUploads")
        unsafe uploads.delegate = self
        return uploads
    }()
    
    
    // MARK: - View
    @IBOutlet weak var queueTableView: UITableView?
    private var actionBarButton: UIBarButtonItem?
    private var doneBarButton: UIBarButtonItem?
    
    
    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Register section header view before using it
        queueTableView?.register(UploadImageHeaderView.self, forHeaderFooterViewReuseIdentifier:"UploadImageHeaderView")
        
        // Table view
        queueTableView?.accessibilityIdentifier = "Upload Queue"
        queueTableView?.rowHeight = UITableView.automaticDimension
        queueTableView?.estimatedRowHeight = TableViewUtilities.rowHeight
        
        // Menu & button
        if #available(iOS 26.0, *) {
            actionBarButton = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), style: .plain, target: self, action: #selector(didTapActionButton))
        } else {
            // Fallback on previous version
            actionBarButton = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), landscapeImagePhone: UIImage(systemName: "ellipsis.circle"), style: .plain, target: self, action: #selector(didTapActionButton))
        }
        actionBarButton?.accessibilityLabel = String(localized: "moreOptions_title", comment: "More")
        doneBarButton = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(quitUpload))
        doneBarButton?.accessibilityIdentifier = "Done"
        
        // Initialise dataSource
        _diffableDataSource = configDataSource()
        
        // Fetch data (setting up the initial snapshot)
        do {
            try uploads.performFetch()
        }
        catch {
            #if DEBUG
            debugPrint("••> Could not fetch uploads: \(error.localizedDescription)")
            #endif
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Set colors, fonts, etc.
        applyColorPalette()
        
        // Navigation bar button and identifier
        navigationItem.setLeftBarButtonItems([doneBarButton].compactMap { $0 }, animated: false)
        navigationController?.navigationBar.accessibilityIdentifier = "UploadQueueNav"
        updateNavBar()
        
        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        
        // Register Low Power Mode status
        NotificationCenter.default.addObserver(self, selector: #selector(setTableViewMainHeader),
                                               name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
        
        // Register Thermal State notification
        NotificationCenter.default.addObserver(self, selector: #selector(setTableViewMainHeader),
                                               name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        
        // Register upload progress
        NotificationCenter.default.addObserver(self, selector: #selector(applyUploadProgress),
                                               name: Notification.Name.pwgUploadProgress, object: nil)
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        
        // Save position of collection view
        if queueTableView?.visibleCells.count ?? 0 > 0,
           let cell = queueTableView?.visibleCells.first {
            if let indexPath = queueTableView?.indexPath(for: cell) {
                // Reload the tableview on orientation change, to match the new width of the table.
                coordinator.animate(alongsideTransition: { [self] _ in
                    self.queueTableView?.reloadData()
                    
                    // Scroll to previous position
                    self.queueTableView?.scrollToRow(at: indexPath, at: .middle, animated: true)
                })
            }
        }
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the view
        view.backgroundColor = PwgColor.background
        
        // Navigation bar
        navigationController?.navigationBar.configAppearance(withLargeTitles: false)
        
        // Table view
        queueTableView?.separatorColor = PwgColor.separator
        queueTableView?.indicatorStyle = UIVars.shared.isDarkPaletteActive ? .white : .black
        
        // Displayed table view items
        guard queueTableView?.window != nil else { return }
        queueTableView?.visibleCells.forEach { cell in
            guard let cell = cell as? UploadImageTableViewCell else { return }
            cell.backgroundColor = PwgColor.cellBackground
            cell.uploadInfoLabel.textColor = PwgColor.leftLabel
            cell.imageInfoLabel.textColor = PwgColor.rightLabel
        }
        for section in 0..<(queueTableView?.numberOfSections ?? 0) {
            let header = queueTableView?.headerView(forSection: section) as? UploadImageHeaderView
            header?.headerLabel.textColor = PwgColor.header
            header?.headerBckg.backgroundColor = PwgColor.background.withAlphaComponent(0.75)
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        // Update title of current scene (iPad only)
        view.window?.windowScene?.title = title
        
        // Header informing user on network status
        setTableViewMainHeader()
    }
    
    @MainActor
    @objc func setTableViewMainHeader() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Anything to do?
            guard let queueTableView, queueTableView.window != nil else { return }
            
            // No upload request in the queue?
            if UploadVars.shared.nberOfUploadsToComplete == 0 {
                queueTableView.tableHeaderView = nil
                UIApplication.shared.isIdleTimerDisabled = false
            }
            else if !ServerVars.shared.isConnectedToWiFi && UploadVars.shared.wifiOnlyUploading {
                // No Wi-Fi and user wishes to upload only on Wi-Fi
                let headerView = TableHeaderView(frame: .zero)
                headerView.configure(width: queueTableView.frame.size.width,
                                     text: String(localized: "uploadNoWiFiNetwork", comment: "No Wi-Fi Connection"))
                queueTableView.tableHeaderView = headerView
                UIApplication.shared.isIdleTimerDisabled = false
            }
            else if ProcessInfo.processInfo.isLowPowerModeEnabled {
                // Low Power mode enabled
                let headerView = TableHeaderView(frame: .zero)
                headerView.configure(width: queueTableView.frame.size.width,
                                     text: String(localized: "uploadLowPowerMode", comment: "Low Power Mode enabled"))
                queueTableView.tableHeaderView = headerView
                UIApplication.shared.isIdleTimerDisabled = false
            }
            else if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) {
                // Reduce usage of system resources at higher thermal states
                let headerView = TableHeaderView(frame: .zero)
                headerView.configure(width: queueTableView.frame.size.width,
                                     text: String(localized: "uploadThermalStateHigh", comment: "Thermal state high"))
                queueTableView.tableHeaderView = headerView
                UIApplication.shared.isIdleTimerDisabled = false
            }
            else {
                // Uploads in progress
                queueTableView.tableHeaderView = nil
                if #unavailable(iOS 26.0) {
                    UIApplication.shared.isIdleTimerDisabled = true
                }
            }
            self.viewWillLayoutSubviews()
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        // Allow device to sleep
        UIApplication.shared.isIdleTimerDisabled = false
    }
    
    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
        #if DEBUG
        debugPrint("••> UploadQueueViewController released memory")
        #endif
    }
    
    
    // MARK: - Action Menu
    func updateNavBar() {
        // Title
        var nberOfImagesInQueue = 0
        nberOfImagesInQueue = diffableDataSource.snapshot().numberOfItems
        title = unsafe nberOfImagesInQueue > 1
        ? String(format: "%ld %@", nberOfImagesInQueue, String(localized: "severalImages", comment: "Photos"))
        : String(format: "%ld %@", nberOfImagesInQueue, String(localized: "singleImage", comment: "Photo"))
        
        // Set title of current scene (iPad only)
        view.window?.windowScene?.title = title
        
        // Action menu
        var hasImpossibleUploadsSection = false
        var hasFailedUploadsSection = false
        if let _ = diffableDataSource.snapshot().indexOfSection(SectionKeys.Section1.rawValue) {
            hasImpossibleUploadsSection = true
        }
        if let _ = diffableDataSource.snapshot().indexOfSection(SectionKeys.Section2.rawValue) {
            hasFailedUploadsSection = true
        }
        if hasImpossibleUploadsSection || hasFailedUploadsSection {
            navigationItem.rightBarButtonItems = [actionBarButton].compactMap { $0 }
        } else {
            navigationItem.rightBarButtonItems = nil
        }
    }
    
    @objc func didTapActionButton() {
        let alert = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        
        // Cancel action
        let cancelAction = UIAlertAction(title: Localized.cancel,
                                         style: .cancel, handler: { action in })
        alert.addAction(cancelAction)
        
        // Resume upload requests in section 2
        if let _ = diffableDataSource.snapshot().indexOfSection(SectionKeys.Section2.rawValue) {
            let failedUploads = diffableDataSource.snapshot().numberOfItems(inSection: SectionKeys.Section2.rawValue)
            if failedUploads > 0 {
                let titleResume = unsafe failedUploads > 1 ? String(format: String(localized: "imageUploadResumeSeveral", comment: "Resume %@ Failed Uploads"), NumberFormatter.localizedString(from: NSNumber(value: failedUploads), number: .decimal)) : String(localized: "imageUploadResumeSingle", comment: "Resume Failed Upload")
                let resumeAction = UIAlertAction(title: titleResume, style: .default, handler: { action in
                    Task(priority: .utility) { @UploadManagerActor in
                        // Get Upload URI strings of active transfers
                        let activeUploadsURIstr = await UploadManager.shared.getUploadURIsOfTransfers()
                        // Clear upload requests which encountered an error
                        let cleared = await UploadManager.shared.clearFailedUploads(except: activeUploadsURIstr)
                        // Resume cleared upload
                        await UploadManager.shared.resumeUploads(toTransfer: cleared.toTransfer, andToPrepare: cleared.toPrepare)
                    }
                })
                alert.addAction(resumeAction)
            }
        }
        
        // Clear impossible upload requests in section 1
        if let _ = diffableDataSource.snapshot().indexOfSection(SectionKeys.Section1.rawValue) {
            let impossibleUploads = diffableDataSource.snapshot().numberOfItems(inSection: SectionKeys.Section1.rawValue)
            if impossibleUploads > 0 {
                let titleClear = unsafe impossibleUploads > 1 ? String(format: String(localized: "imageUploadClearFailedSeveral", comment: "Clear %@ Failed"), NumberFormatter.localizedString(from: NSNumber(value: impossibleUploads), number: .decimal)) : String(localized: "imageUploadClearFailedSingle", comment: "Clear 1 Failed")
                let clearAction = UIAlertAction(title: titleClear, style: .default, handler: { [weak self] action in
                    guard let self else { return }
                    // Delete uploads
                    let uploadIDs = self.diffableDataSource.snapshot().itemIdentifiers(inSection: SectionKeys.Section1.rawValue)
                    try? UploadProvider().deleteUploads(withID: uploadIDs, inContext: mainContext)
                    mainContext.saveIfNeeded()
                    
                    Task(priority: .utility) { @UploadManagerActor in
                        // Remove upload requests from queue
                        await UploadManagerActor.shared.removeUploads(withIDs: uploadIDs)
                        
                        // Update counter and app badge
                        UploadManager.shared.updateNberOfUploadsToComplete()
                    }
                })
                alert.addAction(clearAction)
            }
        }
        
        // Don't present the alert if there is only "Cancel"
        if alert.actions.count == 1 {
            updateNavBar()
            return
        }
        
        // Present list of actions
        alert.view.tintColor = PwgColor.tintColor
        alert.overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
        alert.popoverPresentationController?.barButtonItem = actionBarButton
        present(alert, animated: true) {
            // Bugfix: iOS9 - Tint not fully Applied without Reapplying
            alert.view.tintColor = PwgColor.tintColor
        }
    }
    
    @objc func quitUpload() {
        // Leave Upload action and return to Albums and Images
        dismiss(animated: true)
    }
    
    
    // MARK: - Content Sizes
    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        // Apply modifications
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
                        
            // Reload visible cells, headers, and footers
            self.queueTableView?.reloadData()
            
            // Update navigation bar
            self.navigationController?.navigationBar.configAppearance(withLargeTitles: false)
            self.updateNavBar()
        }
    }
}
