//
//  AppDelegate.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 20/06/2021.
//  © 2021—2027 Pigolabs
//

import AVFoundation
import BackgroundTasks
import CoreData
import CoreHaptics
import Foundation
import Intents
import LocalAuthentication
import Photos
import UIKit

import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
        
    nonisolated static let logger = PwgLogger(subsystem: "org.piwigo", category: String(describing: AppDelegate.self))

    private let k1WeekInDays: TimeInterval  = 60 * 60 * 24 *  7.0
    private let k2WeeksInDays: TimeInterval = 60 * 60 * 24 * 14.0
    private let k3WeeksInDays: TimeInterval = 60 * 60 * 24 * 21.0
    
    var window: UIWindow?
    var privacyView: UIView?
    var isAuthenticatingWithBiometrics = false
    var didCancelBiometricsAuthentication = false
    var networkMonitor: NetworkMonitor?

    // MARK: - Core Data Objects
    @MainActor
    private lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext


    // MARK: - App Initialisation
    func application(_ application: UIApplication, didFinishLaunchingWithOptions
                        launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool
    {
        // Register App Metrics
        #if DEBUG
        AppMetrics.shared.start()
        #endif
        
        // Register transformers at the very beginning
        ValueTransformer.setValueTransformer(DescriptionValueTransformer(), forName: .descriptionToDataTransformer)
        ValueTransformer.setValueTransformer(RelativeURLValueTransformer(), forName: .relativeUrlToDataTransformer)
        ValueTransformer.setValueTransformer(ResolutionValueTransformer(), forName: .resolutionToDataTransformer)

        // Secure background time before writing to the persistent cache in the background
        BackgroundTimeProvider.shared.backgroundTime = BackgroundTime(request: {
            BackgroundTimeTask.request(to: application)
        })
        
        // Register notifications for displaying number of uploads to perform in app badge
        UNUserNotificationCenter.current().requestAuthorization(options: .badge) { granted, Error in
//                if granted { debugPrint("request succeeded!") }
        }
        
        // Migrate values to shared defaults
        migrateToSharedDefaults()
        
        // Color palette depends on system settings
        UITools.shared.applyColorPalette(for: UITraitCollection.current.userInterfaceStyle)
                
        // "0 day" option added in v3.1.2 for allowing user to disable "recent" icon
        ServerVars.shared.correctRecentPeriodIndex()
        
        // Piwigo account added in v4.1.2 for dissociating persistent cache data from credentials
        ServerVars.shared.createPiwigoUsernameAccountIfNeeded()
        
        // Set Settings Bundle data
        setSettingsBundleData()
        
        // In absence of passcode, albums are always accessible
        /// The App Lock remains enabled when the Keychain cannot be read, e.g. when the app
        /// is launched in the background before the first unlock of the device.
        AppLockPasscode.deleteIfLeftByPreviousInstallation()
        if AppLockPasscode.state == .notSet {
            UIVars.shared.isAppLockActive = false
            AppVars.shared.isAppUnlocked = true
        }

        // If a migration is planned:
        // - disable Core Data usage
        // - postpone background tasks
        // until the migration is done.
        let migrator = DataMigrator()
        CacheVars.shared.isMigrationRunning = migrator.requiresMigration()
        
        // Delete the backup left by a migration performed with a previous version of the app
        if CacheVars.shared.isMigrationRunning == false {
            migrator.deleteUnusedBackup()
        }
        
        // Register launch handlers for tasks
        /// All launch handlers must be registered before application finishes launching.
        /// Will have to check if pwg.images.uploadAsync is available
        #if !targetEnvironment(simulator)
        registerBgTasks()
        #elseif DEBUG
        // Refresh the cache on request of the UI tests producing the screenshots
        registerScreenshotsCacheRefresh()
        #endif

        // Register network connection changes
        Task { @MainActor in
            // Start network monitoring
            self.networkMonitor = await NetworkMonitor()
        }

        // Register left upload requests notifications updating the badge
        NotificationCenter.default.addObserver(self, selector: #selector(updateBadge),
                                               name: Notification.Name.pwgUpdateNberOfUploadsToComplete, object: nil)
        
        // Register auto-upload appender failures
        NotificationCenter.default.addObserver(self, selector: #selector(displayAutoUploadErrorAndResume),
                                               name: Notification.Name.pwgAppendAutoUploadRequestsFailed, object: nil)
        return true
    }
        
    private func migrateToSharedDefaults() {
        // Get shared store
        let sharedDefaults = UserDefaults.dataSuite

        // Keys of variables to migrate
        var keys: [String] = []
        keys.append("recentCategories")                 // List of albums recently visited / used (AlbumVars -> CacheVars)
        keys.append("maxNberRecentCategories")          // Maximum number of recent abums  presented to the user (AlbumVars -> CacheVars)
        keys.append("isDarkPaletteActive")              // Colour palette settings shared by main app and extensions
        keys.append("switchPaletteAutomatically")
        keys.append("isDarkPaletteModeActive")
        keys.append("isLightPaletteModeActive")
        keys.append("isAppLockActive")                  // App lock settings shared by main app and extensions
        keys.append("appLockKey")
        keys.append("isBiometricsEnabled")
        
        // Only migrate values that have not been moved yet
        for key in keys {
            if sharedDefaults.object(forKey: key) == nil,
               let value = UserDefaults.standard.object(forKey: key) {
                sharedDefaults.set(value, forKey: key)
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
    

    // MARK: - Scene Configuration
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {

        // Check connection options for user activities and attempt to generate an ActivityType
        var currentActivity: ActivityType?
        options.userActivities.forEach {
            currentActivity = ActivityType(rawValue: $0.activityType)
        }

        // Default acitivty depends if user connected an external display
        var activity: ActivityType!
        if #available(iOS 16.0, *) {
            switch connectingSceneSession.role {
            case .windowApplication:                    /* Main display     */
                // User activity defaults to displaying albums
                activity = currentActivity ?? ActivityType.album

            case .windowExternalDisplayNonInteractive:  /* External display */
                // User activity defaults to displaying albums
                activity = currentActivity ?? ActivityType.external

            default:
                #if DEBUG
                debugPrint("••> Un-managed scene session role!")
                #endif
                activity = currentActivity ?? ActivityType.album
            }
        } else {
            // Fallback on earlier versions
            switch connectingSceneSession.role {
            case .windowApplication:                    /* Main display     */
                // User activity defaults to displaying albums
                activity = currentActivity ?? ActivityType.album

            case .windowExternalDisplay:                /* External display */
                // User activity defaults to displaying albums
                activity = currentActivity ?? ActivityType.external

            default:
                #if DEBUG
                debugPrint("••> Un-managed scene session role!")
                #endif
                activity = currentActivity ?? ActivityType.album
            }
        }
        
        return activity.sceneConfiguration()
    }

    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        // Called when the system, due to a user interaction or a request from the application itself, removes one or more representation from the -[UIApplication openSessions] set
        // If sessions are discarded while the application is not running, this method is called shortly after the applications next launch.
        sceneSessions.forEach { sceneSession in
            let wantedRole: UISceneSession.Role!
            if #available(iOS 16.0, *) {
                wantedRole = .windowExternalDisplayNonInteractive
            } else {
                // Fallback on earlier versions
                wantedRole = .windowExternalDisplay
            }
            if sceneSession.role == wantedRole,
                let delegate = sceneSession.scene?.delegate as? ExternalDisplaySceneDelegate {
                 delegate.tearDownWindow(for: sceneSession.persistentIdentifier)
            }
        }
   }

    
    // MARK: - App Remote Notifications
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        #if DEBUG
        debugPrint("Did fail to register notifications.")
        #endif
    }
    

    // MARK: - Transitioning to the Background
    func applicationWillTerminate(_ application: UIApplication) {
        #if DEBUG
        debugPrint("••> App will terminate.")
        #endif
        // Called when the application is about to terminate.
        // Save data if appropriate. See also applicationDidEnterBackground:.
        
        // Should we save changes in cache?
        if CacheVars.shared.isMigrationRunning == false {
            // Save cached data in the main thread
            mainContext.saveIfNeeded()
        }

        // Cancel tasks and close session
        dataSession.invalidateAndCancel()

        // Unregister network connection changes
        Task { @MainActor in
            // Stop network monitoring
            await self.networkMonitor?.stopMonitoring()
        }

        // Clean up /tmp directory
        cleanUpTemporaryDirectory(immediately: false)

        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    

    // MARK: - Background Task | Uploads
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession
                        identifier: String, completionHandler: @escaping () -> Void) {
        #if DEBUG
        debugPrint("    > Handle events for background session with ID: \(identifier)");
        #endif
        
        // Upload session of the app?
        if identifier.hasPrefix(pwgUploadBckgSessionID) {
            // Store the handler under this identifier before the session can finish its events
            uploadSessionCompletionHandlers[identifier] = completionHandler
            #if DEBUG
            debugPrint("••> Rejoining session with CompletionHandler.")
            #endif

            Task { @UploadManagerActor in
                // Recreate the matching session so its delegate events flow in.
                let count = Int(identifier.components(separatedBy: ".").last ?? "") ?? 2
                UploadSessionManager.shared.reattach(identifier: identifier, maxConnections: count)
            }
        }
    }
    
    /// Contains any `URLSession` instances associated with app extensions.
//    private lazy var appExtensionSessions: [URLSession] = []

    /// Creates an identical `URLSession` for the given identifier or returns an existing `URLSession` if it was already registered.
    /// - Parameter identifier: The `URLSessionConfiguration` identifier to use for recreating the `URLSession`.
    /// - Returns: A newly created or existing `URLSession` instance matching the given identifier.
    /// The URL sessions are cached in appExtensionSessions.
//    private func session(for identifier: String) -> URLSession {
//        if let existingSession = appExtensionSessions.first(where: { $0.configuration.identifier == identifier }) {
//            return existingSession
//        }
//
//        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
//        configuration.sharedContainerIdentifier = UserDefaults.appGroup
//        let appExtensionSession = URLSession(configuration: configuration,
//                                             delegate: AutoUploadSessionDelegate.shared,
//                                             delegateQueue: nil)
//        appExtensionSessions.append(appExtensionSession)
//        return appExtensionSession
//    }

    private func registerBgTasks() {
        // Register background upload task
        registerBgUploadImagesTask()
        
        // Register background album data refresh task
        registerAlbumRefreshTask()

        // Register background image listing task
        registerImageListingTask()

        // Register background image details task
        registerImageInfosTask()

        // Register continued background upload task
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 26.0, *) {
            registerBgContinuedUploadImagesTask()
        }
        #endif
    }
    
    @objc func updateBadge(_ notification: Notification) {
        // Verify user info
        guard let nberOfUploads = notification.userInfo?["nberOfUploadsToComplete"] as? Int
        else { preconditionFailure("!!! Expected an integer !!!") }
                
        // Update the badge of the app
        if #available(iOS 16, *) {
            UNUserNotificationCenter.current().setBadgeCount(nberOfUploads)
        } else {
            UIApplication.shared.applicationIconBadgeNumber = nberOfUploads
        }
        
        // Always re-enable sleep mode if uploads are completed
        if nberOfUploads == 0 {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    @objc func displayAutoUploadErrorAndResume(_ notification: Notification) {
        // Retrieve message and error
        guard let message = notification.userInfo?["message"] as? String else { return }
        let errorMsg = notification.userInfo?["errorMsg"] as? String

        // Display error message and resume Upload Manager operation
        let title = String(localized: "settings_autoUpload", comment: "Auto Upload")
        let keyWindows = UIApplication.shared.connectedScenes
            .filter({$0.session.role == .windowApplication})
            .filter({$0.activationState == .foregroundActive})
            .map({$0 as? UIWindowScene})
            .compactMap({$0})
            .first?.windows
            .filter({$0.isKeyWindow})
        if let keyWindow = keyWindows?.first,
           let topViewController = keyWindow.windowScene?.rootViewController(),
           topViewController is UINavigationController,
           let visibleVC = (topViewController as! UINavigationController).visibleViewController {
            // Inform user
            visibleVC.dismissPiwigoError(withTitle: title, message: message, errorMessage: errorMsg ?? "") { }
        }
    }


    // MARK: - Cleaning
    /// Delete files stored in the temporary directory after a week i.e. after the timeout period of the UploadSessionDelegate
    func cleanUpTemporaryDirectory(immediately: Bool) {
        DispatchQueue.global(qos: .background).async { [self] in
            let fm = FileManager.default
            guard let tmpDirectory = try? fm.contentsOfDirectory(atPath: NSTemporaryDirectory())
            else {
                #if DEBUG
                debugPrint("••> Could not read the content of the temporary directory")
                #endif
                return
            }
            for file in tmpDirectory {
                // A file which cannot be deleted must not prevent the deletion of the next ones
                let path = "\(NSTemporaryDirectory())\(file)"
                do {
                    if immediately == false {
                        let attrs = try fm.attributesOfItem(atPath: path)
                        guard let fileCreationDate = attrs[FileAttributeKey.creationDate] as? Date,
                              fileCreationDate.timeIntervalSinceReferenceDate + k1WeekInDays < Date.timeIntervalSinceReferenceDate
                        else { continue }
                    }
                    try fm.removeItem(atPath: path)
                }
                catch {
                    #if DEBUG
                    debugPrint("••> Could not delete \(file) from the temporary directory: \(error.localizedDescription)")
                    #endif
                }
            }
        }
    }
    
    // MARK: - Intents (before iOS 16.4)
    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        switch intent {
        case is AutoUploadIntent:
            return AutoUploadIntentHandler()
        default:
            return nil
        }
    }
    
    func application(_ application: UIApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([any UIUserActivityRestoring]?) -> Void) -> Bool {
        #if DEBUG
        debugPrint(userActivity)
        #endif
        return true
    }
    
//    func application(_ application: UIApplication, handle intent: INIntent, completionHandler: @escaping (INIntentResponse) -> Void) {
//        switch intent {
//        case is AutoUploadIntent:
//            let handler = AutoUploadIntentHandler()
//            handler.handle(intent: intent as! AutoUploadIntent) { response in
//                completionHandler(response)
//            }
//        default:
//            break
//        }
//    }
    
    
    // MARK: - Settings bundle
    /// Updates the version and build numbers in the app's settings bundle.
    private func setSettingsBundleData() {
        
        // Get the Settings.bundle object
        let defaults = UserDefaults.standard
        
        // Get bunch of values from the .plist file and take note that the values that
        // we pull are generated in a Build Phase script that is definied in the Target.
        guard let appVersionString = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        guard let appBuildString = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return }
        
        // Create the version number
        let versionNumberInSettings = "\(appVersionString) (\(appBuildString))"
        
        // Set the build date and version number in the settings bundle reflected in app settings.
        defaults.setValue(versionNumberInSettings, forKey: "version_prefs")
    }

    
    // MARK: - Privacy & Passcode
    func addPrivacyProtection(to window: UIWindow?) {
        // Blur views if the App Lock is enabled
        /// The passcode window is not presented now so that the app
        /// does not request the passcode until it is put into the background.
        if privacyView == nil,
           let frame = window?.frame {
            if unsafe UIAccessibility.isReduceTransparencyEnabled {
                 // Settings ▸ Accessibility ▸ Display & Text Size ▸ Reduce Transparency is enabled
                 let storyboard = UIStoryboard(name: "LaunchScreen", bundle: nil)
                 let initialViewController = storyboard.instantiateInitialViewController()
                 privacyView = initialViewController?.view
             } else {
                 // Settings ▸ Accessibility ▸ Display & Text Size ▸ Reduce Transparency is disabled
                 let blurEffect = UIBlurEffect(style: .dark)
                 privacyView = UIVisualEffectView(effect: blurEffect)
                 privacyView?.frame = frame
             }
         }
        window?.addSubview(privacyView!)
        privacyView?.isHidden = false
    }

    func requestPasscode(onTopOf window: UIWindow?,
                         completion: @escaping (AppLockViewController) -> Void) {
        // Check if the passcode is already being requested
        guard let topViewController = window?.topMostViewController() else { return }
        if let appLockVC = topViewController as? AppLockViewController {
            // Passcode view controller already presented
            completion(appLockVC)
            return
        }

        // Create passcode view controller
        let appLockSB = UIStoryboard(name: "AppLockViewController", bundle: nil)
        guard let appLockVC = appLockSB.instantiateViewController(withIdentifier: "AppLockViewController") as? AppLockViewController else { return }
        appLockVC.config(forAction: .unlockApp)
        appLockVC.modalPresentationStyle = .overFullScreen
        appLockVC.modalTransitionStyle = .crossDissolve
        topViewController.present(appLockVC, animated: false, completion: {
            completion(appLockVC)
        })
    }
    
    func performBiometricAuthentication(completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        // Get a fresh context
        let context = LAContext()
        context.localizedFallbackTitle = ""
        context.localizedReason = Localized.enterPasscode

        // First check if we have the needed hardware support
        var error: NSError?
        let policy = LAPolicy.deviceOwnerAuthenticationWithBiometrics
        if unsafe context.canEvaluatePolicy(policy, error: &error) {
            // Exploit TouchID or FaceID
            self.isAuthenticatingWithBiometrics = true
            context.evaluatePolicy(policy, localizedReason: Localized.biometricsReason) { success, error in
                // LocalAuthentication replies on a private queue: the flags are read on the main thread
                DispatchQueue.main.async {
                    // Biometric authentication completed
                    self.isAuthenticatingWithBiometrics = false
                    // Did user authenticate successfully?
                    if success {
                        // User allowed to access app
                        AppVars.shared.isAppUnlocked = true
                        // Dismiss passcode view
                        completion(true)
                    }
                    else {
                        // Fall back to a asking for passcode
                        if let error = error as? LAError {
                            switch error.code {
                            case .userCancel, .userFallback, .invalidContext, .notInteractive:
                                self.didCancelBiometricsAuthentication = true
                            case .authenticationFailed, .systemCancel, .appCancel, .passcodeNotSet:
                                fallthrough
                            default:
                                #if DEBUG
                                debugPrint(error.localizedDescription)
                                #endif
                                break
                            }
                        }
                        completion(false)
                    }
                }
            }
        }
    }


    // MARK: - Data Migration View
    func loadMigrationView(in window: UIWindow?, startMigrationWith migrator: DataMigrator? = nil) {
        guard let window = window
        else { preconditionFailure("!!! No UIWindow !!!") }
        
        // Create data migration view
        let migrationSB = UIStoryboard(name: "DataMigrationViewController", bundle: nil)
        guard let migrationVC = migrationSB.instantiateViewController(withIdentifier: "DataMigrationViewController") as? DataMigrationViewController
        else { preconditionFailure("!!! No DataMigrationViewController !!!") }
        migrationVC.migrator = migrator
        
        // Show migration view in provided window
        let nav = UINavigationController(rootViewController: migrationVC)
        nav.setNavigationBarHidden(true, animated: false)
        window.rootViewController = nav

        // Transition to migration view
        UIView.transition(with: window, duration: 0.3,
                          options: .transitionCrossDissolve,
                          animations: nil) { _ in }
    }

    
    // MARK: - Login View
    private var _loginVC: LoginViewController!
    var loginVC: LoginViewController {
        // Already existing?
        if _loginVC != nil { return _loginVC }
        
        // Create login view controller
        let loginSB = UIStoryboard(name: "LoginViewController", bundle: nil)
        guard let loginVC = loginSB.instantiateViewController(withIdentifier: "LoginViewController") as? LoginViewController else {
            fatalError("!!! No LoginViewController !!!")
        }
        _loginVC = loginVC
        return _loginVC
    }

    func loadLoginView(in window: UIWindow?) {
        guard let window = window else { return }
        
        // Load Login view
        let nav = LoginNavigationController(rootViewController: loginVC)
        nav.setNavigationBarHidden(true, animated: false)
        window.rootViewController = nav

        // App launched cold from the Smart App Banner of a Piwigo website?
        if let sceneDelegate = window.windowScene?.delegate as? SceneDelegate {
            for context in sceneDelegate.savedUrlContexts {
                if case .smartAppBanner(let address, let username) = SceneDelegate.DeepLink(url: context.url) {
                    loginVC.prefill(with: address, username: username)
                }
            }
        }

        // Transition to login view
        UIView.transition(with: window, duration: 0.3,
                          options: .transitionCrossDissolve,
                          animations: nil) { _ in }
    }

    private func resumeUploadsWhenLeavingLowPowerMode() {
        if !ProcessInfo.processInfo.isLowPowerModeEnabled {
            resumeUploads()
        }
    }

    private func resumeUploadsWhenLeavingHighThermalState() {
        if [.nominal, .fair].contains(ProcessInfo.processInfo.thermalState) {
            resumeUploads()
        }
    }
    
    private func resumeUploads() {
        Task(priority: .utility) { @UploadManagerActor in
            #if os(iOS) && !targetEnvironment(macCatalyst) && !targetEnvironment(simulator)
            if #available(iOS 26.0, *) {
                UploadManager.shared.runContinuedUploadTask()
            }
            else {
                UploadVars.shared.didResumeUploads = false
                await UploadManager.shared.resumeInForeground()
            }
            #elseif targetEnvironment(macCatalyst) || targetEnvironment(simulator)
            UploadVars.shared.didResumeUploads = false
            await UploadManager.shared.resumeInForeground()
            #endif
        }
    }
    
    
    // MARK: - Album Navigator
    func loadNavigation(in window: UIWindow?) {
        guard let window = window else { return }
        
        // Display default album
        let albumSB = UIStoryboard(name: "AlbumViewController", bundle: nil)
        guard let albumVC = albumSB.instantiateViewController(withIdentifier: "AlbumViewController") as? AlbumViewController
        else { preconditionFailure("Could not load AlbumViewController") }
        albumVC.categoryId = AlbumVars.shared.defaultCategory
        window.rootViewController = AlbumNavigationController(rootViewController: albumVC)
        UIView.transition(with: window, duration: 0.3,
                          options: .transitionCrossDissolve) { }
        completion: { [self] success in
            if success {
                // Release memory
                self._loginVC = nil
                
                // Present album selected with the share extension?
                guard let sceneDelegate = window.windowScene?.delegate as? SceneDelegate,
                      sceneDelegate.savedUrlContexts.isEmpty == false
                else { return }
                for context in sceneDelegate.savedUrlContexts {
                    sceneDelegate.handleUrlContext(context.url)
                }
                // Don't handle these links again after the next login
                sceneDelegate.savedUrlContexts = []
            }
        }
        
        // Resume upload operations in background queue
        // and update badge, upload button of album navigator
        Task(priority: .utility) { @UploadManagerActor in
            #if os(iOS) && !targetEnvironment(macCatalyst) && !targetEnvironment(simulator)
            if #available(iOS 26.0, *) {
                UploadManager.shared.runContinuedUploadTask()
            }
            else {
                await UploadManager.shared.resumeInForeground()
            }
            #elseif targetEnvironment(macCatalyst) || targetEnvironment(simulator)
            await UploadManager.shared.resumeInForeground()
            #endif
        }
        
        // These notifications may be posted from any thread (UploadManagerActor, system),
        // so they are delivered on the main queue before calling main actor-isolated code.
        // Observe the PiwigoAddRecentAlbumNotification
        NotificationCenter.default.addObserver(forName: .pwgAddRecentAlbum,
                                               object: nil, queue: .main) { [weak self] notification in
            let categoryId = notification.userInfo?["categoryId"] as? Int32
            MainActor.assumeIsolated {
                self?.addRecentAlbum(withId: categoryId)
            }
        }

        // Observe the PiwigoRemoveRecentAlbumNotification
        NotificationCenter.default.addObserver(forName: .pwgRemoveRecentAlbum,
                                               object: nil, queue: .main) { [weak self] notification in
            let categoryId = notification.userInfo?["categoryId"] as? Int
            MainActor.assumeIsolated {
                self?.removeRecentAlbum(withId: categoryId)
            }
        }

        // Observe the Power State notification
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.resumeUploadsWhenLeavingLowPowerMode()
            }
        }

        // Observe the Thermal State notification
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.resumeUploadsWhenLeavingHighThermalState()
            }
        }
    }

    private func addRecentAlbum(withId categoryId: Int32?) {
        // NOP if albumId undefined, root or smart album
        guard let categoryId else {
            preconditionFailure("!!! Did not provide a category ID !!!")
        }
        if (categoryId <= 0) || (categoryId == Int32.min) { return }

        // Get album ID to add as string
        let categoryIdStr = String(categoryId)

        // Get current list of recent albums
        var recentAlbumsStr = CacheVars.shared.recentCategories.components(separatedBy: ",").compactMap({$0})
        
        // Add or put back album ID to beginning of list
        if recentAlbumsStr.contains(categoryIdStr) {
            recentAlbumsStr.removeAll { $0 == categoryIdStr }
        }
        recentAlbumsStr.insert(categoryIdStr, at: 0)

        // We will present 3 - 10 albums (5 by default), but because some recent albums
        // may not be suggested or other may be deleted, we store more than 10, say 20.
        let nberExtraCats: Int = max(0, recentAlbumsStr.count - 20)
        CacheVars.shared.recentCategories = recentAlbumsStr.dropLast(nberExtraCats).joined(separator: ",")
        #if DEBUG
        debugPrint("••> Added album \(categoryId); Recent albums: \(CacheVars.shared.recentCategories) (max: \(CacheVars.shared.maxNberRecentCategories))")
        #endif
    }

    private func removeRecentAlbum(withId categoryId: Int?) {
        // NOP if albumId undefined, root or smart album
        guard let categoryId else {
            preconditionFailure("!!! Did not provide a category ID !!!")
        }
        if (categoryId <= 0) || (categoryId == Int32.min) { return }

        // Get album ID to remove as string
        let categoryIdStr = String(categoryId)

        // Get current list of recent albums
        var recentAlbumsStr = CacheVars.shared.recentCategories.components(separatedBy: ",").compactMap({$0})

        // Remove album ID from list if necessary
        if recentAlbumsStr.contains(categoryIdStr) {
            recentAlbumsStr.removeAll { $0 == categoryIdStr }
        }

        // List should not be empty (add root album ID)
        if recentAlbumsStr.isEmpty {
            recentAlbumsStr.append(String(0))
        }

        // Update list
        CacheVars.shared.recentCategories = recentAlbumsStr.joined(separator: ",")
        #if DEBUG
        debugPrint("••> Removed album \(categoryIdStr); Recent albums: \(CacheVars.shared.recentCategories) (max: \(CacheVars.shared.maxNberRecentCategories))")
        #endif
    }
}


// MARK: - AppLockDelegate Methods
extension AppDelegate: AppLockDelegate {
    func loginOrReloginAndResumeUploads() {
        // Release memory
        privacyView?.removeFromSuperview()

        // Should we log in?
        if let rootVC = self.window?.rootViewController,
            let child = rootVC.children.first, child is LoginViewController {
            // Look for credentials if server address provided
            let username = ServerVars.shared.login
            let service = ServerVars.shared.serverPath
            var password = ""

            // Look for paswword in Keychain if server address and username are provided
            if service.count > 0, username.count > 0 {
                password = KeychainUtilities.password(forService: service, account: username)
            }

            // Login?
            if service.count > 0 || (username.count > 0 && password.count > 0) {
                #if DEBUG
                debugPrint("••> Call launchLogin() from AppDelegate.")
                #endif
                loginVC.launchLogin()
            }
            return
        }
    }
}
