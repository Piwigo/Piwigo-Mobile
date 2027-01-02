//
//  SettingsViewController.swift
//  piwigo
//
//  Created by Spencer Baker on 1/20/15.
//  Copyright (c) 2015 bakercrew. All rights reserved.
//
//  Converted to Swift 5 by Eddy Lelièvre-Berna on 12/04/2020.
//

import CoreData
import Intents
import MessageUI
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

enum SettingsSection: Int {
    case server
    case logout
    case albums
    case images
    case videos
    case uploads
    case privacy
    case appearance
    case cache
    case clear
    case about
    case troubleshoot
    case count
}

let kHelpUsTitle: String = "Help Us!"
let kHelpUsTranslatePiwigo: String = "Piwigo is only partially translated in your language. Could you please help us complete or improve the translation?"

@MainActor
@objc protocol ChangedSettingsDelegate: NSObjectProtocol {
    func didChangeDefaultAlbum()
    func didChangeRecentPeriod()
}

final class SettingsViewController: UIViewController {
    
    enum TextFieldTag : Int {
        case author
    }
    
    weak var settingsDelegate: (any ChangedSettingsDelegate)?
    
    @IBOutlet var settingsTableView: UITableView!
    
    private var tableViewBottomConstraint: NSLayoutConstraint?
    private var closeBarButton: UIBarButtonItem?
    private var helpBarButton: UIBarButtonItem?
    
    // Remember current user's recent period index
    private var oldRecentPeriodIndex = ServerVars.shared.recentPeriodIndex
    
    // Tell which cell triggered the keyboard appearance
    var editedRow: IndexPath?
    
    // The image sort type is returned with album data since Piwigo 14.0.
    lazy var defaultSortUnknown: Bool = ServerVars.shared.pwgVersion
        .compare("14.0", options: .numeric) == .orderedAscending
    
    // For displaying cache sizes
    var dataCacheSize: String = Localized.loading {
        didSet {
            DispatchQueue.main.async {
                self.updateDataCacheCell()
            }
        }
    }
    var thumbCacheSize: String = Localized.loading {
        didSet {
            DispatchQueue.main.async {
                self.updateThumbCacheCell()
            }
        }
    }
    var photoCacheSize: String = Localized.loading {
        didSet {
            DispatchQueue.main.async {
                self.updatePhotoCacheCell()
            }
        }
    }
    var videoCacheSize: String = Localized.loading {
        didSet {
            DispatchQueue.main.async {
                self.updateVideoCacheCell()
            }
        }
    }
    var uploadCacheSize: String = Localized.loading {
        didSet {
            DispatchQueue.main.async {
                self.updateUploadCacheCell()
            }
        }
    }
    
    
    // MARK: - Core Data Objects
    @MainActor
    lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext
    var userData: UserProperties!
    lazy var userProvider: UserProvider = {
        return UserProvider()
    }()
    
    
    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Calculate cache sizes
        guard let server = try? ServerProvider().getCurrentServer(inContext: mainContext)
        else { preconditionFailure("!!! User not provided !!!!") }
        self.dataCacheSize = getDataCacheSize(of: server)
        // The folders are measured in the background: listing thousands of cached files
        // kept the main thread busy for 0.45 s on an iPhone 16 Pro, delaying the opening of the view
        let serverUUID = server.uuid
        let thumbnailSizes = self.getThumbnailSizes(), photoSizes = self.getPhotoSizes()
        // The Uploads directory is shared by all servers and accounts: only the files of the requests
        // of the current account are measured
        let uploadCount = userData.hasUploadRights ? server.getUploadCount(inContext: mainContext) : nil
        let uploadPrefixes = userData.hasUploadRights ? UploadProvider().getFilePrefixes(inContext: mainContext) : []
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let cacheSizes = Server.getCacheSizes(ofServerWithUUID: serverUUID, thumbnailSizes: thumbnailSizes,
                                                  photoSizes: photoSizes)
            let uploadsSize = DataDirectories.appUploadsDirectory.folderSize(ofFilesWithPrefixes: uploadPrefixes)
            let uploadsDirectorySize = uploadCount == nil ? nil :
                ByteCountFormatter.string(fromByteCount: Int64(uploadsSize), countStyle: .file)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.thumbCacheSize = cacheSizes.thumbnails
                self.photoCacheSize = cacheSizes.photos
                self.videoCacheSize = cacheSizes.videos
                if let uploadCount, let uploadsDirectorySize {
                    self.uploadCacheSize = uploadCount + " | " + uploadsDirectorySize
                }
            }
        }
        
        // Retrieve data from server in the background
        if userData.hasAdminRights {
            Task.detached(priority: .background) { [self] in
                do {
                    // Check session
                    try await LoginUtilities().checkSessionOfCurrentUser()
                    
                    // Collect stats from server and store them in cache
                    try await JSONManager.shared.getInfos()
                    
                    // Collect recentPeriod chosen by user (no API method available for non admins)
                    let usersData = try await JSONManager.shared.getUserInfo(.recent_period, forUserName: userData.username)
                    
                    // Update current index and reload corresponding cell
                    await MainActor.run { [self] in
                        // Is the retrieved recent period different?
                        guard let nberOfDays = usersData.recentPeriod?.intValue,
                              let index = ServerVars.shared.recentPeriodList.firstIndex(of: nberOfDays),
                              index != self.oldRecentPeriodIndex
                        else { return }
                        
                        // Update user's recent period parameter
                        self.userData.recentPeriod = Int16(nberOfDays)
                        try? self.userProvider.updateRecentPeriod(self.userData.recentPeriod,
                                                                  pwgID: self.userData.pwgID,
                                                                  inContext: self.mainContext)
                        self.oldRecentPeriodIndex = index
                        ServerVars.shared.recentPeriodIndex = index
                        let indexPath = IndexPath(row: 3, section: SettingsSection.albums.rawValue)
                        let cell = self.settingsTableView.cellForRow(at: indexPath) as? SliderTableViewCell
                        cell?.updateDisplayedValue(Float(index))
                    }
                }
                catch {
                    // -> no error report
                    print("Error retrieving server info: \(error)")
                }
            }
        }
        
        // Title
        title = String(localized: "tabBar_preferences", comment: "Settings")
        
        // Button for returning to albums/images
        closeBarButton = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(quitSettings))
        
        // Button for displaying help pages
        helpBarButton = UIBarButtonItem.helpButton(target: self, action: #selector(displayHelp))
        
        // Table view
        settingsTableView.accessibilityIdentifier = "org.piwigo.settings"
        settingsTableView.rowHeight = UITableView.automaticDimension
        settingsTableView.estimatedRowHeight = TableViewUtilities.rowHeight
        
        // Check whether we should display the max size options
        if UploadVars.shared.resizeImageOnUpload,
           UploadVars.shared.photoMaxSize == 0, UploadVars.shared.videoMaxSize == 0 {
            UploadVars.shared.resizeImageOnUpload = false
        }
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the view
        view.backgroundColor = PwgColor.background
        
        // Navigation bar appearance
        navigationController?.navigationBar.configAppearance(withLargeTitles: true)
        
        // Table view
        settingsTableView?.separatorColor = PwgColor.separator
        settingsTableView?.indicatorStyle = UIVars.shared.isDarkPaletteActive ? .white : .black
        settingsTableView?.reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Set colors, fonts, etc.
        applyColorPalette()
        
        // Set navigation buttons
        navigationItem.setLeftBarButtonItems([closeBarButton].compactMap { $0 }, animated: true)
        navigationItem.setRightBarButtonItems([helpBarButton].compactMap { $0 }, animated: true)
        
        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        
        // Register font changes
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeContentSizeCategory),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
        
        // Register auto-upload option enabled/disabled
        NotificationCenter.default.addObserver(self, selector: #selector(updateAutoUpload),
                                               name: Notification.Name.pwgAutoUploadChanged, object: nil)
        
        // Register keyboard appearance/disappearance
        NotificationCenter.default.addObserver(self, selector: #selector(onKeyboardWillShow(_:)),
                                               name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onKeyboardDidShow(_:)),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onKeyboardWillHide(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        // Update title of current scene (iPad only)
        view.window?.windowScene?.title = title
        
        // Invite user to translate the app
        let langCode: String = NSLocale.current.languageCode ?? "en"
        let now: Double = Date.timeIntervalSinceReferenceDate
        // Comment the below line and uncomment the next one for debugging
        let dueDate: Double = AppVars.shared.dateOfLastTranslationRequest + 3 * AppVars.shared.pwgOneMonth
        //        let dueDate: Double = AppVars.shared.dateOfLastTranslationRequest
        if now > dueDate, ["ar","da","hu","id","it","ja","nl","ru","sv"].contains(langCode) {
            // Store date of last translation request
            AppVars.shared.dateOfLastTranslationRequest = now
            
            // Request a translation
            let alert = UIAlertController(title: kHelpUsTitle, message: kHelpUsTranslatePiwigo, preferredStyle: .alert)
            let cancelAction = UIAlertAction(title: String(localized: "alertNoButton", comment: "No"), style: .destructive, handler: { action in
            })
            let defaultAction = UIAlertAction(title: Localized.yes, style: .default, handler: { action in
                if let url = URL(string: "https://crowdin.com/project/piwigo-mobile") {
                    UIApplication.shared.open(url)
                }
            })
            
            alert.addAction(cancelAction)
            alert.addAction(defaultAction)
            alert.view.tintColor = PwgColor.tintColor
            alert.overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
            present(alert, animated: true, completion: {
                // Bugfix: iOS9 - Tint not fully Applied without Reapplying
                alert.view.tintColor = PwgColor.tintColor
            })
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // Update upload counter in case user cleared the cache
        Task(priority: .utility) { @UploadManagerActor in
            UploadManager.shared.updateNberOfUploadsToComplete()
        }
        // Did the user change the recent period?
        let recentPeriodIndex = ServerVars.shared.recentPeriodIndex
        if userData.hasUploadRights, oldRecentPeriodIndex != recentPeriodIndex {
            // Update recent period on Piwigo server
            Task.detached {
                do {
                    // Check session
                    try await LoginUtilities().checkSessionOfCurrentUser()
                    
                    // Update server data
                    let periodInDays = ServerVars.shared.recentPeriodList[recentPeriodIndex]
                    try await JSONManager.shared.setRecentPeriod(periodInDays)
                }
                catch {
                    // No reporting
                }
            }
            // Reload root/default album
            self.settingsDelegate?.didChangeRecentPeriod()
        }
    }
    
    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    
    
    // MARK: - Actions Methods
    @objc func quitSettings() {
        dismiss(animated: true)
    }
    
    @objc func displayHelp() {
        let helpVC = HelpUtilities.getHelpViewController()
        if view.layoutTraitCollection.hasRegularWidthAndHeight == false {
            helpVC.popoverPresentationController?.permittedArrowDirections = .up
            navigationController?.present(helpVC, animated:true)
        } else {
            helpVC.modalPresentationStyle = .currentContext
            helpVC.modalTransitionStyle = .flipHorizontal
            helpVC.popoverPresentationController?.sourceView = view
            navigationController?.present(helpVC, animated: true)
        }
    }
    
    @objc func updateAutoUpload(_ notification: Notification) {
        // NOP if the option is not available
        if !userData.hasUploadRights { return }
        
        // Reload section instead of row because user's rights may have changed after logout/login
        children.forEach {
            if $0 is SettingsViewController {
                settingsTableView?.reloadSections(IndexSet(integer: SettingsSection.uploads.rawValue), with: .automatic)
            }
        }
        
        // Inform user if Settings are presented
        if view.window != nil,
           let title = notification.userInfo?["title"] as? String, title.isEmpty == false,
           let message = notification.userInfo?["message"] as? String {
            dismissPiwigoError(withTitle: title, message: message) { }
        }
    }
    
    @MainActor
    func loginLogout() {
        // Set date of use of server and user
        /// Only that attribute: the album IDs in which the user may upload images
        /// belong to the album import
        userData.lastUsed = Date.timeIntervalSinceReferenceDate
        try? userProvider.updateLastUsed(userData.lastUsed, inContext: mainContext)
        
        // Guest user?
        if ServerVars.shared.username.isEmpty || ServerVars.shared.username.lowercased() == "guest" {
            ClearCache.closeSession()
            return
        }
        
        // Ask user for confirmation
        let alert = UIAlertController(title: "", message: String(localized: "logoutConfirmation_message", comment: "Are you sure you want to logout?"), preferredStyle: .actionSheet)
        
        let cancelAction = UIAlertAction(title: Localized.cancel,
                                         style: .cancel, handler: { action in })
        
        let logoutAction = UIAlertAction(title: String(localized: "logoutConfirmation_title", comment: "Logout"), style: .destructive, handler: { _ in
            self.logout()
        })
        
        let forgetAction = UIAlertAction(title: String(localized: "logoutConfirmation_forget", comment: "Logout and Forget Password"), style: .destructive, handler: { _ in
            self.logout(forgettingCredentials: true)
        })
        forgetAction.accessibilityIdentifier = "logoutAndForget"
        
        // Add actions
        alert.addAction(cancelAction)
        alert.addAction(logoutAction)
        alert.addAction(forgetAction)
        
        // Determine position of cell in table view
        let rowAtIndexPath = IndexPath(row: 0, section: SettingsSection.logout.rawValue)
        let rectOfCellInTableView = settingsTableView?.rectForRow(at: rowAtIndexPath)
        
        // Present list of actions
        alert.view.tintColor = PwgColor.tintColor
        alert.overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
        alert.popoverPresentationController?.sourceView = settingsTableView
        alert.popoverPresentationController?.permittedArrowDirections = [.up, .down]
        alert.popoverPresentationController?.sourceRect = rectOfCellInTableView ?? CGRect.zero
        present(alert, animated: true, completion: {
            // Bugfix: iOS9 - Tint not fully Applied without Reapplying
            alert.view.tintColor = PwgColor.tintColor
        })
        
        // This title is long in several languages
        alert.wrapTitle(of: forgetAction)
    }
    
    @MainActor
    private func logout(forgettingCredentials: Bool = false) {
        // Show HUD
        let title = String(localized: "login_closeSession", comment: "Closing Session...")
        navigationController?.showHUD(withTitle: title)

        // Perform Logout on background
        Task.detached {
            do {
                try await JSONManager.shared.sessionLogout()
                
                // Close UI session
                await MainActor.run {
                    self.navigationController?.hideHUD(afterDelay: pwgDelayHUD) {
                        ClearCache.closeSession(forgettingCredentials: forgettingCredentials)
                    }
                }
            }
            catch {
                // Failed! This may be due to the replacement of a self-signed certificate.
                // So we inform the user that there may be something wrong with the server,
                // or simply a connection drop.
                await MainActor.run {
                    self.navigationController?.hideHUD {
                        self.navigationController?.dismissPiwigoError(withTitle: String(localized: "logoutFail_title", comment: "Logout Failed"),
                                                                      message: error.localizedDescription) {
                            ClearCache.closeSession(forgettingCredentials: forgettingCredentials)
                        }
                    }
                }
            }
        }
    }
    
    
    // MARK: - Content Sizes
    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        // Update content sizes
//        guard let info = notification.userInfo,
//              let contentSizeCategory = info[UIContentSizeCategory.newValueUserInfoKey] as? UIContentSizeCategory
//        else { return }
        
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Animated update for smoother experience
            self.settingsTableView?.beginUpdates()
            self.settingsTableView?.endUpdates()

            // Update navigation bar
            self.navigationController?.navigationBar.configAppearance(withLargeTitles: true)
        }
    }
}


// MARK: - MFMailComposeViewControllerDelegate
extension SettingsViewController: @MainActor MFMailComposeViewControllerDelegate {
    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: (any Error)?) {
        // Check the result or perform other tasks.

        // Dismiss the mail compose view controller.
        dismiss(animated: true)
    }
}
