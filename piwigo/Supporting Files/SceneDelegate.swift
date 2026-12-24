//
//  SceneDelegate.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 15/09/2020.
//  Copyright © 2020 Piwigo. All rights reserved.
//

import AVFoundation
import BackgroundTasks
import CoreData
import ImageIO
import LocalAuthentication
import Photos
import UIKit
import UniformTypeIdentifiers

import PwgKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    // Logs the creation of upload requests from shared files
    static let logger = PwgLogger(subsystem: "org.piwigo", category: String(describing: SceneDelegate.self))

    var window: UIWindow?
    private var privacyView: UIView?
    
    // List of known shortcut actions.
    enum ActionType: String {
        case showFavoritesAction = "ShowFavoritesAction"
        case showRecentPhotosAction = "ShowRecentPhotosAction"
        case showMapAction = "ShowMapAction"
    }
    var savedShortCutItem: UIApplicationShortcutItem!
    var savedUrlContexts: Set<UIOpenURLContext> = []
    
    // MARK: - Core Data Objects
    @MainActor
    lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext

    
    // MARK: - Connecting and Disconnecting scenes
    /** Apps configure their UIWindow and attach it to the provided UIWindowScene scene.
     The system calls willConnectTo shortly after the app delegate's "configurationForConnecting" function.
     Use this function to optionally configure and attach the UIWindow `window` to the provided UIWindowScene `scene`.
     
     When using a storyboard file, as specified by the Info.plist key, UISceneStoryboardFile, the system automatically configures
     the window property and attaches it to the windowScene.
     
     Remember to retain the SceneDelegate's UIWindow.
     The recommended approach is for the SceneDelegate to retain the scene's window.
     */
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        
        // Process the quick action if the user selected one to launch the app.
        if let shortcutItem = connectionOptions.shortcutItem {
            // Save shortcut for later when app becomes active
            savedShortCutItem = shortcutItem
        }
        
        // App was launched cold via deep link?
        if connectionOptions.urlContexts.isEmpty == false {
            // Save URL context for later when app becomes active
            savedUrlContexts = connectionOptions.urlContexts
        }
        
        #if DEBUG
        debugPrint("••> \(session.persistentIdentifier): Scene will connect to session.")
        #endif
        guard let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate,
              let windowScene = (scene as? UIWindowScene) else { return }
        let window = UIWindow(windowScene: windowScene)
        
        // Remember the scale of the display presenting the app for future initialisations
        /// Read from the scene rather than from the main screen:
        /// iPhone Duo presents the app on either of its two displays.
        if windowScene.traitCollection.displayScale > 0 {
            AppVars.shared.currentDeviceScale = windowScene.traitCollection.displayScale
        }
        
        // Color palette depends on system settings
        UITools.shared.applyColorPalette(for: windowScene.traitCollection.userInterfaceStyle)
        
        // Get other existing scenes of the main screen
        let otherScenes = UIApplication.shared.connectedScenes
            .filter({($0.session.role == .windowApplication) &&
                ($0.session.persistentIdentifier != session.persistentIdentifier)})
        
        // Determine the user activity from a new connection or from a session's state restoration.
        guard let userActivity = connectionOptions.userActivities.first ?? session.stateRestorationActivity else {
            // No scene to restore
            // Check whether this is the first created scene
            if otherScenes.isEmpty {
                // Check if a migration is necessary
                let migrator = DataMigrator()
#if DEBUG
                // For debugging purposes | Force a migration
                // Restore the database from the files available in the AppGroup Piwigo folder
//                let SQLfileName = "DataModel.sqlite"
//                let storeURL = DataDirectories.appGroupDirectory
//                    .appendingPathComponent(SQLfileName)
//                migrator.restoreStore(storeURL: storeURL)
#endif
                if migrator.requiresMigration() {
                    // Tell user to wait until migration is completed and launch the migration
                    appDelegate.loadMigrationView(in: window, startMigrationWith: migrator)
                }
                else {
                    // Create login view
                    appDelegate.loadLoginView(in: window)
                    
                    // Blur views if the App Lock is enabled
                    addPrivacyProtection(toFirstScene: true)
                }
            } else {
                // Create additional scene ► default album unless a migration is running
                if otherScenes.filter({($0 as? UIWindowScene)?.topMostViewController() is DataMigrationViewController}).isEmpty,
                   CacheVars.shared.isMigrationRunning == false {
                    // Create additional scene ► default album
                    appDelegate.loadNavigation(in: window)
                    
                    // Blur views if the App is locked
                    addPrivacyProtection(toFirstScene: false)
                } else {
                    // Tell user to wait until migration is completed
                    appDelegate.loadMigrationView(in: window)
                }
            }
            
            // Hold and present login window
            self.window = window
            window.makeKeyAndVisible()
            return
        }
        
        // Check whether this is the first scene to restore
        if otherScenes.isEmpty {
            // Check if a migration is necessary
            let migrator = DataMigrator()
            if migrator.requiresMigration() {
                // Tell user to wait until migration is completed and launch the migration
                appDelegate.loadMigrationView(in: window, startMigrationWith: migrator)
            }
            else {
                // Restore scene
                if configure(window: window, session: session, with: userActivity) {
                    // Remember this activity for later when this app quits or suspends.
                    scene.userActivity = userActivity
                    // Set the title for this scene to allow the system to differentiate multiple scenes for the user.
                    scene.title = userActivity.title
                    // Blur views if the App Lock is enabled
                    addPrivacyProtection(toFirstScene: true)
                } else {
                    #if DEBUG
                    debugPrint("••> Failed to restore scene from \(userActivity)")
                    #endif
                }
            }
        } else {
            // Restore additional scene ► default album / login view OR wait for migration?
            if otherScenes.filter({($0 as? UIWindowScene)?.topMostViewController() is DataMigrationViewController}).isEmpty,
               CacheVars.shared.isMigrationRunning == false {
                // Restore scene
                if configure(window: window, session: session, with: userActivity) {
                    // Remember this activity for later when this app quits or suspends.
                    scene.userActivity = userActivity
                    // Set the title for this scene to allow the system to differentiate multiple scenes for the user.
                    scene.title = userActivity.title
                    // Blur views if the App is locked
                    addPrivacyProtection(toFirstScene: false)
                } else {
                    #if DEBUG
                    debugPrint("••> Failed to restore scene from \(userActivity)")
                    #endif
                }
            } else {
                // Tell user to wait until migration is completed
                appDelegate.loadMigrationView(in: window)
            }
        }
        
        // Hold and present login window
        self.window = window
        window.makeKeyAndVisible()
    }
    
    func addPrivacyProtection(toFirstScene isFirstScene: Bool) {
        // Check whether this is the first restored scene
        if isFirstScene {
            // First created/restored scene ► Blur views if the App Lock is enabled
            /// The passcode window is not presented so that the app
            /// does not request the passcode until it is put into the background.
            if UIVars.shared.isAppLockActive {
                // Protect presented login view
                addPrivacyProtection()
            }
            else {
                // User is allowed to access albums
                AppVars.shared.isAppUnlocked = true
            }
        } else {
            // Additional created/restored scene —> Blur views if the App is locked
            if AppVars.shared.isAppUnlocked == false {
                // Protect presented login view
                addPrivacyProtection()
            }
        }
    }
    
    func configure(window: UIWindow?, session: UISceneSession, with activity: NSUserActivity) -> Bool {
        // Check the user activity type to know which part of the app to restore.
        if activity.activityType == ActivityType.album.rawValue {
            // The activity type is for restoring AlbumViewController.
            guard let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate,
                  let window = window
            else { return false }
            appDelegate.loadNavigation(in: window)
            return true
        }
        
        // The incoming userActivity is not recognizable here.
        return false
    }
    
    func sceneDidDisconnect(_ scene: UIScene) {
        #if DEBUG
        debugPrint("••> \(scene.session.persistentIdentifier): Scene did disconnect.")
        #endif
        // Called as the scene is being released by the system.
        // This occurs shortly after the scene enters the background, or when its session is discarded.
        // Release any resources associated with this scene that can be re-created the next time the scene connects.
        // The scene may re-connect later, as its session was not neccessarily discarded (see `application:didDiscardSceneSessions` instead).
    }
    
    
    // MARK: - Transitioning to the Foreground
    func sceneWillEnterForeground(_ scene: UIScene) {
        #if DEBUG
        debugPrint("••> \(scene.session.persistentIdentifier): Scene will enter foreground.")
        #endif
        // Called as the scene is about to begin running in the foreground and become visible to the user.
        // Use this method to undo the changes made on entering the background.
        
        // Start network monitoring
        Task { @MainActor in
            let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate
            await appDelegate?.networkMonitor?.startMonitoring()
        }
        
        // Flag used to:
        // - prevent the background processing upload task from running when the app is active,
        // - stop the network monitoring when ending the background continued processing upload task,
        // - resume upload activities after the completion iof a background task.
        UploadVars.shared.isApplicationActive = true
    }
    
    func sceneDidBecomeActive(_ scene: UIScene) {
        #if DEBUG
        debugPrint("••> \(scene.session.persistentIdentifier): Scene did become active.")
        #endif
        // Called when the scene has become active and is now responding to user events.
        // Use this method to restart any tasks that were paused (or not yet started) when the scene was inactive.
        
        // Did the user open the app with a Home menu quick action?
        if let savedShortCutItem {
            _ = handleShortCutItem(shortcutItem: savedShortCutItem)
            self.savedShortCutItem = nil
        }
        
        // Did the user open the app with a deep link?
//        if let savedUrlContext {
//            handleUrlContext(savedUrlContext)
//        }
        
        // Called during biometric authentication or data migration?
        guard let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate else { return }
        let isMigratingData = (scene as? UIWindowScene)?.topMostViewController() is DataMigrationViewController
        if appDelegate.isAuthenticatingWithBiometrics || isMigratingData || CacheVars.shared.isMigrationRunning { return }
        
        // Was the app unlocked from the share extension moments ago?
        if AppVars.shared.isAppUnlocked == false {
            let lastUnlock = Date(timeIntervalSinceReferenceDate: UIVars.shared.dateOfLastUnlock)
            if Date().timeIntervalSince(lastUnlock) < 60 {
                // Consume the unlock so it cannot be reused
                UIVars.shared.dateOfLastUnlock = Date.distantPast.timeIntervalSinceReferenceDate
                AppVars.shared.isAppUnlocked = true
            }
        }
        
        // Request passcode if necessary
        if AppVars.shared.isAppUnlocked == false {
            // Loop over all scenes
            let connectedScenes = UIApplication.shared.connectedScenes
            for scene in connectedScenes {
                // If passcode view controller presented ▶ NOP
                if (scene as? UIWindowScene)?.topMostViewController() is AppLockViewController { return }
            }
            
            // Request passcode for accessing app
            appDelegate.requestPasscode(onTopOf: window) { appLockVC in
                // Set delegate
                appLockVC.delegate = self
                // Remove privacy view
                self.privacyView?.removeFromSuperview()
                // Did user enable biometrics?
                if UIVars.shared.isBiometricsEnabled,
                   appDelegate.didCancelBiometricsAuthentication == false {
                    // Yes, perform biometrics authentication
                    appDelegate.performBiometricAuthentication() { success in
                        // Authentication successful?
                        if !success { return }
                        // Dismiss passcode view controller
                        appLockVC.dismiss(animated: true) {
                            // Unlock the app
                            self.loginOrReloginAndResumeUploads()
                        }
                    }
                }
            }
            return
        }
        
        // Login/relogin and resume uploads
        loginOrReloginAndResumeUploads()
    }
    
    
    // MARK: - Transitioning to the Background
    func sceneWillResignActive(_ scene: UIScene) {
        #if DEBUG
        debugPrint("••> \(scene.session.persistentIdentifier): Scene will resign active.")
        #endif
        // Called when the scene is about to resign the active state and stop responding to user events.
        // This may occur due to temporary interruptions (ex. an incoming phone call).
        
        // Called during biometric authentication?
        guard let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate else { return }
        if appDelegate.isAuthenticatingWithBiometrics { return }
        
        // Blur views if the App Lock is enabled
        /// The passcode window is not presented so that the app
        /// does not request the passcode until it is put into the background.
        if UIVars.shared.isAppLockActive {
            // Loop over all scenes
            let connectedScenes = UIApplication.shared.connectedScenes
            for scene in connectedScenes {
                if let sceneDelegate = scene.delegate as? SceneDelegate {
                    // Remove passcode view controller if presented
                    if let topViewController = (scene as? UIWindowScene)?.topMostViewController(),
                       topViewController is AppLockViewController {
                        // Protect presented views
                        sceneDelegate.addPrivacyProtection()
                        // Reset biometry flag
                        appDelegate.didCancelBiometricsAuthentication = false
                        // Dismiss passcode view
                        topViewController.dismiss(animated: true)
                    } else {
                        // Protect presented views
                        sceneDelegate.addPrivacyProtection()
                    }
                } else if let sceneDelegate = scene.delegate as? ExternalDisplaySceneDelegate,
                          let window = sceneDelegate.window {
                    sceneDelegate.addPrivacyProtection(to: window)
                }
            }
        } else {
            // Remember to not ask for passcode
            AppVars.shared.isAppUnlocked = true
        }
        
        // Prepare Home screen quick actions
        var quickActions: [UIApplicationShortcutItem] = []
        var albumIDs: Set<Int32> = []
        var isShowingMap = false
        if #available(iOS 26, *) {
            UIApplication.shared.connectedScenes.forEach { scene in
                if let window = (scene.delegate as? SceneDelegate)?.window,
                   let rootVC = window.windowScene?.rootViewController() {
                    let children = (rootVC as? UINavigationController)?.viewControllers ?? []
                    albumIDs.formUnion(children.compactMap({ $0 as? AlbumViewController}).map({ $0.categoryId }))
                    isShowingMap = isShowingMap || children.contains(where: { $0 is AlbumMapViewController })
                }
            }
        }
        if albumIDs.contains(pwgSmartAlbum.favorites.rawValue) == false {
            quickActions.append(contentsOf: [
                UIApplicationShortcutItem(type: ActionType.showFavoritesAction.rawValue,
                                          localizedTitle: pwgSmartAlbum.favorites.name,
                                          localizedSubtitle: nil,
                                          icon: UIApplicationShortcutIcon(systemImageName: "heart"))
            ])
        }
        if albumIDs.contains(pwgSmartAlbum.recent.rawValue) == false {
            quickActions.append(contentsOf: [
                UIApplicationShortcutItem(type: ActionType.showRecentPhotosAction.rawValue,
                                          localizedTitle: pwgSmartAlbum.recent.name,
                                          localizedSubtitle: nil,
                                          icon: UIApplicationShortcutIcon(systemImageName: "sparkles"))
            ])
        }
        if isShowingMap == false {
            // The globe showing the area where the device is, as in the menu of the root album
            let globe = LocationMapMode.globeSymbolName(near: AlbumMapViewController.approximateDeviceCoordinate)
            quickActions.append(
                UIApplicationShortcutItem(type: ActionType.showMapAction.rawValue,
                                          localizedTitle: String(localized: "categoryDiscoverMap_title", comment: "Map"),
                                          localizedSubtitle: nil,
                                          icon: UIApplicationShortcutIcon(systemImageName: globe))
            )
        }
        UIApplication.shared.shortcutItems = quickActions
    }
    
    func sceneDidEnterBackground(_ scene: UIScene) {
        #if DEBUG
        debugPrint("••> \(scene.session.persistentIdentifier): Scene did enter background.")
        #endif
        // Called when the scene is running in the background and is no longer onscreen.
        // Use this method to save data, release shared resources, and store enough scene-specific state information to restore the scene back to its current state.
        
        // NOP if at least another scene is active in the foreground
        let connectedScenes = UIApplication.shared.connectedScenes
        if connectedScenes.filter({$0.activationState == .foregroundActive}).count > 0 { return }
        
        // Remember to ask for passcode or not
        AppVars.shared.isAppUnlocked = !UIVars.shared.isAppLockActive
        
        // Remember to resume all upload activities at restart
        UploadVars.shared.didResumeUploads = false
        
        // Should we pause upload activities in the foreground?
        if CacheVars.shared.isMigrationRunning == false {
            // Pause upload activities (no BGContinuedProcessingTask)
            if #unavailable(iOS 26.0) {
                UploadVars.shared.isPaused = true
            }
            // Save changes in the app's managed object context
            mainContext.saveIfNeeded()
        }
        
        // Schedule background tasks after cancelling pending onces
        #if !targetEnvironment(simulator)
        BGTaskScheduler.shared.cancelAllTaskRequests()
        Task(priority: .utility) { @UploadManagerActor in
            UploadManager.shared.scheduleNextUpload()
        }
        #endif
        
        // Schedule the daily refresh of the album data exploited by the share extension
        let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate
        #if !targetEnvironment(simulator)
        appDelegate?.scheduleAlbumRefresh()
        #endif

        // Schedule the listing of the images of the albums not displayed yet
        #if !targetEnvironment(simulator)
        appDelegate?.scheduleImageListing()
        #endif

        // Schedule the fetch of the details of the images in cache
        #if !targetEnvironment(simulator)
        appDelegate?.scheduleImageInfos()
        #endif
        
        // Clean up /tmp directory
        appDelegate?.cleanUpTemporaryDirectory(immediately: false)
        
        // Flag used to:
        // - prevent the background processing upload task from running when the app is active,
        // - stop the network monitoring when ending the background continued processing upload task,
        // - resume upload activities after the completion iof a background task.
        UploadVars.shared.isApplicationActive = false
        
        // Reset list of albums being fetched
        AlbumVars.shared.isFetchingAlbumData = Set<Int32>()
        
        // Stop network monitoring if possible
        if UploadVars.shared.isContinuedProcessingTaskActive { return }
        Task { @MainActor in
            let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate
            await appDelegate?.networkMonitor?.stopMonitoring()
        }
    }
    
    
    // MARK: - Privacy & Passcode
    func addPrivacyProtection() {
        #if DEBUG
        debugPrint("••> \(window?.windowScene?.session.persistentIdentifier ?? "UNKNOWN"): Scene shows privacy protection window.")
        #endif
        // Blur views if the App Lock is enabled
        /// The passcode window is not presented now so that the app
        /// does not request the passcode until it is put into the background.
        if privacyView == nil, let frame = window?.frame {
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
    }
    
    
    // MARK: - Application Shortcut Support
    /** Called when the user activates the application by selecting a shortcut on the Home Screen,
        and the window scene is already connected.
     */
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        let handled = handleShortCutItem(shortcutItem: shortcutItem)
        completionHandler(handled)
    }
    
    private func handleShortCutItem(shortcutItem: UIApplicationShortcutItem) -> Bool {
        // Get top most view controller
        guard let topMostVC = window?.windowScene?.topMostViewController()
        else { return false }
        
        // NOP in absence of user session
        if topMostVC is LoginViewController {
            return false
        }
        
        // Dismiss non-album views
        topMostVC.dismissToAlbumNavigationController()
        
        // Load the requested view controller
        if let actionTypeValue = ActionType(rawValue: shortcutItem.type) {
            switch actionTypeValue {
            case .showFavoritesAction:
                
                // The root view controller should be the AlbumNavigationController
                if let navController = window?.rootViewController as? AlbumNavigationController {
                    // Return to root view controller
                    navController.popToRootViewController(animated: false)
                    
                    // Check that an album of favorites exists in cache (create it if necessary)
                    guard let _ = try? AlbumProvider().getOrCreateAlbum(withID: pwgSmartAlbum.favorites.rawValue,
                                                                        inContext: mainContext)
                    else { return false }
                    
                    // Present favorite images
                    let storyboard = UIStoryboard(name: "AlbumViewController", bundle: nil)
                    guard let favoritesVC = storyboard.instantiateViewController(withIdentifier: "AlbumViewController") as? AlbumViewController
                    else { preconditionFailure("Could not load AlbumViewController") }
                    favoritesVC.categoryId = pwgSmartAlbum.favorites.rawValue
                    navController.pushViewController(favoritesVC, animated: false)
                }
            case .showRecentPhotosAction:
                // The root view controller should be the AlbumNavigationController
                if let navController = window?.rootViewController as? AlbumNavigationController {
                    // Return to root view controller
                    navController.popToRootViewController(animated: false)
                    
                    // Present recent images
                    guard let albumVC = navController.viewControllers.first as? AlbumViewController
                    else { return false }
                    albumVC.discoverImages(inCategoryId: pwgSmartAlbum.recent.rawValue)
                }
            case .showMapAction:
                // The root view controller should be the AlbumNavigationController
                if let navController = window?.rootViewController as? AlbumNavigationController {
                    // Return to root view controller
                    navController.popToRootViewController(animated: false)

                    // Present the map of the photos in cache, with a HUD if preparing it takes a while
                    guard let albumVC = navController.viewControllers.first as? AlbumViewController
                    else { return false }
                    albumVC.showMap(animated: false)
                }
            }
        }
        return true
    }
    

    // MARK: - Application Deep Link Support
    /// piwigo://shareExtension/albumID=23 (piwigo-debug:// for the debug version)
    /// https://example.com/piwigo/?username=john (from the Smart App Banner of a Piwigo website)
    enum DeepLink: Sendable {
        case shareExtension(albumIDs: [Int32], date: String)
        case smartAppBanner(address: ServerAddress, username: String)
        
        init?(url: URL) {
            guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            else { return nil }
            
            // Address of a Piwigo website, with the username unless visited as guest?
            if ["https", "http"].contains(comps.scheme?.lowercased()) {
                guard let address = ServerAddress(url.absoluteString) else { return nil }
                let username = comps.queryItems?.first(where: { $0.name == "username" })?.value ?? ""
                self = .smartAppBanner(address: address, username: username)
                return
            }
            
            // Submitted to the right app?
            guard comps.scheme == pwgURLScheme else { return nil }
            
            // What should be done?
            switch comps.host {
            case "share-extension":
                guard let albumIDsList = comps.queryItems?.first(where: { $0.name == "albumIDs" })?.value as? String,
                      let date = comps.queryItems?.first(where: { $0.name == "date" })?.value as? String
                else { return nil }
                let albumIDs: [Int32] = albumIDsList.components(separatedBy: ",").compactMap { Int32($0) }
                self = .shareExtension(albumIDs: albumIDs, date: date)
            
            default:
                return nil
            }
        }
    }
    
    // App was launched warm via deep link
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            handleUrlContext(context.url)
        }
    }
    
    func handleUrlContext(_ url: URL) {
        // Get enum from URL
        #if DEBUG
        debugPrint("••> \(window?.windowScene?.session.persistentIdentifier ?? "UNKNOWN"): Scene received URL: \(url)")
        #endif
        guard let link = DeepLink(url: url) else { return }
        
        // What should be done?
        switch link {
        case .smartAppBanner(address: let address, username: let username):
            // Ignored if the user is already logged in
            guard let loginVC = window?.rootViewController?.children.first as? LoginViewController
            else { return }
            loginVC.prefill(with: address, username: username)
            
        case .shareExtension(albumIDs: let albumIDs, date: let shareDate):
            // Get top most view controller
            guard let topMostVC = window?.windowScene?.topMostViewController()
            else { return }
            
            // Uploads will start after login
            if topMostVC is LoginViewController {
                return
            }
            
            // Dismiss non-album views
            topMostVC.dismissToAlbumNavigationController() {
                // Get current top album view controller
                guard let defaultAlbum = self.window?.windowScene?.topMostViewController() as? AlbumViewController
                else { return }
                
                // Get source and destination albums
                guard let destinationAlbumID = albumIDs.last,
                      let sourceAlbum = AlbumProvider().getAlbum(withID: defaultAlbum.categoryId, inContext: self.mainContext),
                      let destinationAlbum = AlbumProvider().getAlbum(withID: destinationAlbumID, inContext: self.mainContext)
                else { return }
                
                // Get common path (don't use Set() which does not retain the order)
                let sourcePath = sourceAlbum.upperIds.components(separatedBy: ",").compactMap({ Int32($0) })
                let destinationPath = destinationAlbum.upperIds.components(separatedBy: ",").compactMap({ Int32($0) })
                let commonPath = sourcePath.filter({ destinationPath.contains($0) })
                if commonPath.isEmpty {
                    AlbumVars.shared.defaultCategory = pwgSmartAlbum.root.rawValue
                }
                let lastCommonAlbumId = Array(commonPath).last ?? Int32.zero
                
                // Keep the view controllers from which to push the remaining albums
                /// Note: firstAlbumVCs should at least contain the root album vew controller.
                /// The map may be in the stack, below the albums opened from it.
                var firstAlbumVCs: [UIViewController] = []
                guard let navController = self.window?.rootViewController as? AlbumNavigationController,
                      let indexOfCommonAlbumVC = navController.viewControllers.firstIndex(where: {
                          ($0 as? AlbumViewController)?.categoryId == lastCommonAlbumId })
                else { return }
                firstAlbumVCs = Array(navController.viewControllers[...indexOfCommonAlbumVC])
                
                // Create missing album view controllers
                let remainingPath = destinationPath.filter({ sourcePath.contains($0) == false })
                let newAlbumVCs = remainingPath.map({ AlbumViewController.instantiate(forAlbumWithID: $0) })
                
                // Update the stack of album view controllers
                let allViewControllers = firstAlbumVCs + newAlbumVCs
                navController.setViewControllers(allViewControllers, animated: false)
                guard let albumVC = allViewControllers.last as? AlbumViewController else { return }
                
                // Get files in the Uploads directory related with the current share
                var files = [URL]()
                do {
                    files = try FileManager.default.contentsOfDirectory(at: DataDirectories.appUploadsDirectory,
                                                                        includingPropertiesForKeys: nil,
                                                                        options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
                    files.removeAll(where: { $0.lastPathComponent.contains(shareDate) == false })
                    files.removeAll(where: { $0.lastPathComponent.hasSuffix(".json") == false })
                }
                catch {
                    #if DEBUG
                    debugPrint("••> Could not retrieve files in Uploads directory: \(error.localizedDescription)")
                    #endif
                }
                #if DEBUG
                files.forEach({ debugPrint("••> \($0.lastPathComponent)") })
                #endif
                
                // Prepare upload requests
                // When Piwigo has full access to the Photo Library, try to resolve each shared file
                // back to the asset it originates from, so the original can be offered for deletion
                // after a successful upload (see ShareExtensionAssetMatcher).
                // Resolving each shared file to its Photo Library asset reads image/video metadata
                // asynchronously, so build the requests and present the options on the main actor.
                let canAccessLibrary = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
                Task { @MainActor in
                    var uploadRequests: [UploadProperties] = []
                    for file in files {
                        do {
                            // Get data stored in JSON file
                            let data = try Data(contentsOf: file)
                            let uploadInfo = try JSONDecoder().decode([String: String].self, from: data)
                            guard let identifier = uploadInfo["identifier"], identifier.isEmpty == false,
                                  let fileName = uploadInfo["fileName"], fileName.isEmpty == false
                            else { continue }

                            // Create upload request
                            var uploadRequest = UploadProperties(localIdentifier: identifier,
                                                                 fileName: fileName,
                                                                 category: destinationAlbumID)

                            // Resolve the source Photo Library asset (unambiguous match only), so its
                            // original can be deleted after upload. Left nil when it cannot be matched.
                            let mediaURL = DataDirectories.appUploadsDirectory.appendingPathComponent(identifier + kOriginalSuffix)
                            if canAccessLibrary {
                                uploadRequest.deleteAssetIdentifier = await ShareExtensionAssetMatcher
                                    .localIdentifier(forFileAt: mediaURL, originalFileName: fileName)
                            }

                            // A share extension cannot reach the video half of a Live Photo, so the
                            // request which uploads it is created here, from the resolved asset.
                            // Without that asset, the shared file is not known to come from a Live
                            // Photo and is simply uploaded as the image it is, e.g. a Live Photo
                            // shared by Messages and not stored in the Photo Library.
                            let livePhotoChoice = UploadVars.shared.uploadLivePhotoAs
                            let sharedAsset = uploadRequest.deleteAssetIdentifier.flatMap({
                                PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject })
                            if livePhotoChoice != .photo {
                                /// A shared file whose asset cannot be resolved is not known to come from
                                /// a Live Photo, so it is uploaded as the image it is (see below).
                                SceneDelegate.logger.notice("Shared \(fileName): asset resolved: \(sharedAsset != nil), Live Photo: \(sharedAsset?.mediaSubtypes.contains(.photoLive) ?? false)")
                            }
                            if livePhotoChoice != .photo, let assetID = uploadRequest.deleteAssetIdentifier,
                               let asset = sharedAsset,
                               asset.mediaSubtypes.contains(.photoLive) {
                                // Upload the shared still unless only the video is wanted
                                if livePhotoChoice == .movie {
                                    // Discard the file copied by the share extension
                                    try? FileManager.default.removeItem(at: mediaURL)
                                } else {
                                    uploadRequests.append(uploadRequest)
                                }

                                // Video half, prepared from the asset like any Live Photo picked in the app
                                var movieRequest = UploadProperties(localIdentifier: assetID,
                                                                    category: destinationAlbumID)
                                movieRequest.assetPart = .pairedVideo
                                movieRequest.fileType = pwgImageFileType.video.rawValue
                                movieRequest.deleteAssetIdentifier = assetID
                                uploadRequests.append(movieRequest)
                            } else {
                                uploadRequests.append(uploadRequest)
                            }

                            // Delete JSON file
                            try? FileManager.default.removeItem(at: file)
                        }
                        catch {
                            #if DEBUG
                            debugPrint("••> Could not decode upload info: \(error.localizedDescription)")
                            #endif
                        }
                    }

                    // Show upload options views
                    let uploadSwitchSB = UIStoryboard(name: "UploadSwitchViewController", bundle: nil)
                    guard let uploadSwitchVC = uploadSwitchSB.instantiateViewController(withIdentifier: "UploadSwitchViewController") as? UploadSwitchViewController
                    else { preconditionFailure("Could not load UploadSwitchViewController") }

                    // Prepare upload options selector
                    uploadSwitchVC.delegate = nil
                    uploadSwitchVC.userData = albumVC.userData
                    uploadSwitchVC.categoryId = albumVC.categoryId
                    uploadSwitchVC.categoryCurrentCounter = destinationAlbum.currentCounter
                    // Offer to delete originals only for photos matched to a Photo Library asset
                    uploadSwitchVC.canDeleteImages = uploadRequests.contains(where: { $0.deleteAssetIdentifier != nil })
                    uploadSwitchVC.uploadRequests = uploadRequests

                    // Push upload options view embedded in navigation controller
                    let uploadNavController = UINavigationController(rootViewController: uploadSwitchVC)
                    uploadNavController.modalTransitionStyle = .coverVertical
                    uploadNavController.modalPresentationStyle = .pageSheet
                    albumVC.navigationController?.present(uploadNavController, animated: true)
                }
            }
        }
    }
}


// MARK: - AppLockDelegate Methods
extension SceneDelegate: AppLockDelegate {
    func loginOrReloginAndResumeUploads() {
        #if DEBUG
        debugPrint("••> \(window?.windowScene?.session.persistentIdentifier ?? "UNKNOWN"): Scene presents the login view or resume uploads.")
        #endif
        // Remove privacy view
        privacyView?.removeFromSuperview()
        
        // Any other scene in the foreground to unlock?
        let otherScenes = UIApplication.shared.connectedScenes
            .filter({$0.session.persistentIdentifier != window?.windowScene?.session.persistentIdentifier})
            .compactMap({$0})
        for scene in otherScenes {
            if let sceneDelegate = scene.delegate as? SceneDelegate {
                // Remove passcode view controller if presented
                if let topViewController = (scene as? UIWindowScene)?.topMostViewController(),
                   topViewController is AppLockViewController {
                    // Remove protection view
                    sceneDelegate.privacyView?.removeFromSuperview()
                    // Dismiss passcode view
                    topViewController.dismiss(animated: true)
                } else {
                    // Remove protection view
                    sceneDelegate.privacyView?.removeFromSuperview()
                }
            } else if let sceneDelegate = scene.delegate as? ExternalDisplaySceneDelegate {
                sceneDelegate.privacyView?.removeFromSuperview()
            }
        }
        
        // Piwigo will play audio even if the Silent switch set to silent or when the screen locks.
        // Furthermore, it will interrupt any other current audio sessions (no mixing)
        let audioSession = AVAudioSession.sharedInstance()
        let availableCategories = audioSession.availableCategories
        if availableCategories.contains(AVAudioSession.Category.playback) {
            DispatchQueue.global(qos: .background).async {
                try? audioSession.setCategory(.playback)
            }
        }

        // Should we log in?
        if let rootVC = window?.rootViewController,
           let child = rootVC.children.first, child is LoginViewController {
            return
        }
        
        // Resume upload operations in background queue
        // and update badge and upload button of album navigator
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
    }
}


// MARK: - Share Extension Asset Matching
/// Resolves the Photo Library asset a file shared via the share extension originates from, so that
/// the original can be deleted after a successful upload.
///
/// The share extension only ever hands the app a file copy (there is no PHAsset in an
/// `NSItemProvider`), so the match is a best-effort heuristic based on the file's capture date,
/// pixel dimensions and original file name. Because the result drives a **destructive** deletion,
/// a match is returned only when exactly one asset qualifies; any ambiguity (no candidate, or more
/// than one) yields nil and the original is left untouched.
///
/// Both still images (ImageIO) and videos (AVFoundation) are matched — photos by EXIF capture date,
/// videos by duration — plus pixel size and base file name. A file with no readable structural
/// signal returns nil, so the "Delete after upload" option simply does not appear for it.
fileprivate enum ShareExtensionAssetMatcher {

    private struct Signature {
        let captureDate: Date?      // nil for videos without creation-date metadata
        let pixelWidth: Int
        let pixelHeight: Int
        let duration: Double        // seconds; 0 for still images
        let mediaType: PHAssetMediaType
    }

    static func localIdentifier(forFileAt fileURL: URL, originalFileName: String) async -> String? {
        // Read a signature (capture date + pixel size) from the shared file
        guard let signature = await readSignature(forFileAt: fileURL, originalFileName: originalFileName) else { return nil }

        // Narrow the search with whatever structural signals the file yields, then let the original
        // base name make the final decision. Photos carry an EXIF capture date; videos may lack a
        // creation date (e.g. non-camera MP4s) but always expose a duration and track size.
        var predicates: [NSPredicate] = [
            NSPredicate(format: "mediaType == %d", signature.mediaType.rawValue)
        ]
        // Capture date, when available — a wide (±1 day) window absorbs time-zone ambiguity.
        if let captureDate = signature.captureDate {
            let window: TimeInterval = 24 * 60 * 60
            predicates.append(NSPredicate(format: "creationDate >= %@", captureDate.addingTimeInterval(-window) as NSDate))
            predicates.append(NSPredicate(format: "creationDate <= %@", captureDate.addingTimeInterval(window) as NSDate))
        }
        // Video duration — only as a fallback discriminator when there is no capture date. It is a
        // poor key for slow-motion clips, whose PHAsset presentation duration differs from the
        // shared file's real-time duration; dated videos are already pinned by date + size + name.
        if signature.captureDate == nil, signature.duration > 0 {
            let tolerance = 1.0
            predicates.append(NSPredicate(format: "duration >= %f AND duration <= %f",
                                          signature.duration - tolerance, signature.duration + tolerance))
        }
        // Pixel size is compared unordered: the file's stored dimensions are un-oriented whereas
        // PHAsset reports oriented dimensions, so a portrait photo has them swapped.
        if signature.pixelWidth > 0, signature.pixelHeight > 0 {
            predicates.append(NSPredicate(format: "(pixelWidth == %d AND pixelHeight == %d) OR (pixelWidth == %d AND pixelHeight == %d)",
                                          signature.pixelWidth, signature.pixelHeight,
                                          signature.pixelHeight, signature.pixelWidth))
        }
        // Never match on media type + base name alone — require at least one structural signal,
        // otherwise a destructive deletion could target the wrong asset.
        guard predicates.count > 1 else { return nil }

        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)

        // Keep assets whose original file name matches; bail as soon as it is ambiguous
        let assets = PHAsset.fetchAssets(with: options)
        var matchedIdentifier: String?
        var isAmbiguous = false
        // Compare file names WITHOUT extension because
        // only the base name is preserved ("IMG_1234.heic" → "IMG_1234.jpeg").
        let sharedBaseName = (originalFileName as NSString).deletingPathExtension
        unsafe assets.enumerateObjects { asset, _, stop in
            guard let name = PHAssetResource.assetResources(for: asset).first?.originalFilename else { return }
            let assetBaseName = (name as NSString).deletingPathExtension
            guard assetBaseName.caseInsensitiveCompare(sharedBaseName) == .orderedSame else { return }
            if matchedIdentifier == nil {
                matchedIdentifier = asset.localIdentifier
            } else {
                isAmbiguous = true
                unsafe stop.pointee = true
            }
        }
        return isAmbiguous ? nil : matchedIdentifier
    }

    private static func imageSignature(forFileAt fileURL: URL) -> Signature? {
        // Access the ImageIO property dictionary as an NSDictionary (toll-free bridged, no deep
        // copy) and read only the scalar keys we need — bridging the whole tree to a Swift
        // dictionary can trip over private CF value types ("unknown class" runtime traps).
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions),
              CGImageSourceGetCount(source) > 0,
              let cfProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
        else { return nil }
        let properties = cfProperties as NSDictionary

        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0

        // Capture date from EXIF (falls back to TIFF) — "yyyy:MM:dd HH:mm:ss", without time zone
        var dateString: String?
        if let exif = properties[kCGImagePropertyExifDictionary] as? NSDictionary {
            dateString = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
        }
        if dateString == nil, let tiff = properties[kCGImagePropertyTIFFDictionary] as? NSDictionary {
            dateString = tiff[kCGImagePropertyTIFFDateTime] as? String
        }
        guard let captureDate = exifDate(from: dateString) else { return nil }
        return Signature(captureDate: captureDate, pixelWidth: width, pixelHeight: height, duration: 0, mediaType: .image)
    }

    // Reads a signature from a video's container metadata (creation date + first track size).
    private static func videoSignature(forFileAt fileURL: URL, originalFileName: String) async -> Signature? {
        // AVURLAsset infers the container type from the path extension, but the shared file has none
        // on disk. On iOS 17+ override the MIME type directly; on older systems create a hard link in
        // the SAME directory (same filesystem, no data copy) carrying the original extension. A symlink
        // into the app's tmp does NOT work — AVFoundation resolves it to the extensionless real path.
        let ext = (originalFileName as NSString).pathExtension
        let asset: AVURLAsset
        var tempLinkURL: URL?
        if #available(iOS 17, *) {
            var options: [String: Any] = [:]
            if let utType = UTType(filenameExtension: ext), let mimeType = utType.preferredMIMEType {
                options[AVURLAssetOverrideMIMETypeKey] = mimeType
            }
            asset = AVURLAsset(url: fileURL, options: options)
        } else {
            var assetURL = fileURL
            if ext.isEmpty == false {
                let linkURL = fileURL.deletingLastPathComponent()
                    .appendingPathComponent("pwgMatch-" + UUID().uuidString).appendingPathExtension(ext)
                if (try? FileManager.default.linkItem(at: fileURL, to: linkURL)) != nil {
                    assetURL = linkURL
                    tempLinkURL = linkURL
                }
            }
            asset = AVURLAsset(url: assetURL)
        }
        defer { if let tempLinkURL { try? FileManager.default.removeItem(at: tempLinkURL) } }

        // Capture date: the common `creationDate` convenience is often nil for camera MOVs, so load
        // and search the QuickTime/common metadata across container formats.
        let captureDate = await creationDate(of: asset)
        
        // Natural (un-oriented) size of the first video track — compared unordered below
        var width = 0, height = 0
        if let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first {
            let size: CGSize
            if #available(iOS 16, *) {
                size = (try? await track.load(.naturalSize)) ?? .zero
            } else {
                size = track.naturalSize
            }
            width = abs(Int(size.width.rounded()))
            height = abs(Int(size.height.rounded()))
        }
        // Duration — a structural signal that survives Photos' re-export even when the creation
        // date does not (e.g. non-camera MP4s). Lets us match videos that carry no capture date.
        var duration = 0.0
        if #available(iOS 16, *) {
            duration = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        } else {
            duration = CMTimeGetSeconds(asset.duration)
        }
        if !duration.isFinite || duration < 0 { duration = 0 }

        // Give up only if the file was unreadable (no date, no duration, no size)
        guard captureDate != nil || duration > 0 || (width > 0 && height > 0) else { return nil }
        return Signature(captureDate: captureDate, pixelWidth: width, pixelHeight: height, duration: duration, mediaType: .video)
    }

    // Loads and searches a video's metadata (across container formats and key spaces) for a
    // creation date, since the common `creationDate` convenience is frequently absent.
    private static func creationDate(of asset: AVURLAsset) async -> Date? {
        let formats: [AVMetadataFormat] = [.quickTimeMetadata, .quickTimeUserData, .isoUserData, .iTunesMetadata]
        var items: [AVMetadataItem] = []
        for format in formats {
            if let loaded = try? await asset.loadMetadata(for: format) {
                items.append(contentsOf: loaded)
            }
        }
        let creationIDs: [AVMetadataIdentifier] = [
            .quickTimeMetadataCreationDate, .quickTimeUserDataCreationDate, .commonIdentifierCreationDate
        ]
        for identifier in creationIDs {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                if let date = date(from: item) { return date }
            }
        }
        // Fallback: any item flagged as a creation date via its common key
        for item in items where item.commonKey == .commonKeyCreationDate {
            if let date = date(from: item) { return date }
        }
        return nil
    }

    // Extracts a Date from a (loaded) metadata item, tolerating common QuickTime/ISO string forms.
    private static func date(from item: AVMetadataItem) -> Date? {
        if let date = item.dateValue { return date }
        guard let string = item.stringValue else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: string) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy:MM:dd HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }

    // Reads a matching signature: still image via ImageIO, else video via AVFoundation.
    private static func readSignature(forFileAt fileURL: URL, originalFileName: String) async -> Signature? {
        if let image = imageSignature(forFileAt: fileURL) { return image }
        return await videoSignature(forFileAt: fileURL, originalFileName: originalFileName)
    }

    private static func exifDate(from string: String?) -> Date? {
        guard let string = string else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: string)
    }
}
