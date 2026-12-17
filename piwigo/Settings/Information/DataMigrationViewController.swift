//
//  DataMigrationViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 01/06/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

class DataMigrationViewController: UIViewController {
    
    @IBOutlet var piwigoLogo: UIImageView!
    @IBOutlet var migrationLabel: UILabel!
    @IBOutlet var pleaseWaitLabel: UILabel!
    @IBOutlet var piwigoUrlLabel: UILabel!
    @IBOutlet weak var progressView: UIProgressView!
    
    var migrator: DataMigrator?
    private var updateTimer: Timer?
    private var migrationBckgTask: UIBackgroundTaskIdentifier = .invalid

    // Background queue in which the migration is performed
    /// Each attempt gets its own queue because the migrator looks for a cancelled operation in it.
    private var queue: OperationQueue?
    
    // Whether the migration was interrupted and must be restarted when the app becomes active
    private var isMigrationInterrupted = false
    
    
    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        
        migrationLabel.text = String(localized: "CoreData_MigrationProgress", comment: "Migration in progress...")
        pleaseWaitLabel.text = String(localized: "Coredata_MigrationPleaseWait", comment: "We are currently migrating some of your data. Please wait until it is complete. Do not kill the application.")
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the view
        view.backgroundColor = PwgColor.background
        
        // Navigation bar
        navigationController?.navigationBar.configAppearance(withLargeTitles: false)

        // Change text colour according to palette colour
        piwigoLogo?.overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
        
        // Text color depdending on background color
        migrationLabel.textColor = PwgColor.text
        pleaseWaitLabel.textColor = PwgColor.text
        piwigoUrlLabel.textColor = PwgColor.text
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Set colors, fonts, etc.
        applyColorPalette()
        
        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        // Register progress
        NotificationCenter.default.addObserver(self, selector: #selector(updateProgress),
                                               name: Notification.Name.pwgMigrationProgressUpdated, object: nil)
    }
    
    override func viewDidAppear(_ animated: Bool) {
        // Should this view launch the migration?
        guard let migrator = self.migrator, queue == nil
        else {
            #if DEBUG
            debugPrint("Migration already running. Display view only...")
            #endif
            return
        }

        // Register application state changes when this view controller launches the migration
        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)

        // Launch the migration
        launchMigration(with: migrator)
    }
    
    
    // MARK: - Migration
    @MainActor
    private func launchMigration(with migrator: DataMigrator) {
        // Prevent the device from locking itself, and iOS from suspending the app, during the migration
        UIApplication.shared.isIdleTimerDisabled = true
        isMigrationInterrupted = false
        progressView.progress = 0
        
        // Perform migration in background task to prevent triggering watchdog after 10 s
        let migrateOperation = BlockOperation {
            do {
                // Launch the migration of the database
                try migrator.migrateStore()

                // Migration completed
                CacheVars.shared.isMigrationRunning = false
            }
            catch DataMigrationError.timeout {
                // The store still needs to be migrated: do not present views which would open it
                DispatchQueue.main.async {
                    self.migrationWasInterrupted(migrator)
                }
                return
            }
            catch {
                // Report error
                DispatchQueue.main.async {
                    // Prepare messages
                    let title = String(localized: "CoreData_MigrationError_title", comment: "Migration Failed")
                    let message = String(localized: "CoreData_MigrationError_generic", comment: "An unexpected error occurred during the migration.")
                    let errorMsg = error.localizedDescription
                    
                    let activeScenes = UIApplication.shared.connectedScenes
                        .filter({ $0.activationState == .foregroundActive })
                        .filter({ $0.session.role == .windowApplication})
                    if let scene = activeScenes.first as? UIWindowScene {
                        scene.topMostViewController()?.dismissPiwigoError(withTitle: title, message: message, errorMessage: errorMsg) {
                            return
                        }
                    }
                }
            }
            
            // Present login and/or album views
            DispatchQueue.main.async {
                // Migration completed or failed
                UIApplication.shared.isIdleTimerDisabled = false
                defer { self.endBackgroundTaskIfActive() }
                
                guard let appDelegate = UIApplication.shared.delegate as? AppDelegate
                else { return }
                
                // Get all scenes
                let connectedScenes = UIApplication.shared.connectedScenes
                
                // Restore scenes if possible
                var restoredScenes = Set<UIScene>()
                var hasProtectedActiveScene: Bool = false
                connectedScenes.forEach { scene in
                    if let sceneDelegate = (scene.delegate as? SceneDelegate),
                       let window = sceneDelegate.window {
                        if let userActivity =  scene.userActivity ?? scene.session.stateRestorationActivity,
                           sceneDelegate.configure(window: window, session: scene.session, with: userActivity) {
                            #if DEBUG
                            debugPrint("••> \(scene.session.persistentIdentifier): Restore scene after migration")
                            #endif
                            // Collect restored scenes
                            restoredScenes.insert(scene)
                            // Remember this activity for later when this app quits or suspends.
                            scene.userActivity = userActivity
                            // Set the title for this scene to allow the system to differentiate multiple scenes for the user.
                            scene.title = userActivity.title
                            // Blur views if the App Lock is enabled
                            if scene.activationState == .foregroundActive, hasProtectedActiveScene == false {
                                sceneDelegate.addPrivacyProtection(toFirstScene: true)
                                hasProtectedActiveScene = true
                            } else {
                                sceneDelegate.addPrivacyProtection(toFirstScene: false)
                            }
                            // Manages privacy protection and resume uploads
                            sceneDelegate.sceneDidBecomeActive(scene)
                        }
                    }
                }
                
                // Load login album view controller
                let otherScenes = connectedScenes.subtracting(restoredScenes)
                if otherScenes.count == connectedScenes.count {
                    otherScenes.forEach { scene in
                        if let sceneDelegate = (scene.delegate as? SceneDelegate),
                           let window = sceneDelegate.window {
                            #if DEBUG
                            debugPrint("••> \(scene.session.persistentIdentifier): Present Login view after migration")
                            #endif
                            if scene.activationState == .foregroundActive, hasProtectedActiveScene == false {
                                // Replace migration with login view controller
                                appDelegate.loadLoginView(in: window)
                                // Blur views if the App Lock is enabled
                                sceneDelegate.addPrivacyProtection(toFirstScene: true)
                                hasProtectedActiveScene = true
                                // Manages privacy protection and resume uploads
                                sceneDelegate.sceneDidBecomeActive(scene)
                            } else {
                                sceneDelegate.window?.rootViewController = nil
                                UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
                            }
                        }
                    }
                } else {
                    // Some scenes was created during the migration ► Present Album navigator
                    otherScenes.forEach { scene in
                        if let sceneDelegate = (scene.delegate as? SceneDelegate),
                           let window = sceneDelegate.window {
                            #if DEBUG
                            debugPrint("••> \(scene.session.persistentIdentifier): Present Album view after migration")
                            #endif
                            // Replace migration with login view controller
                            appDelegate.loadNavigation(in: window)
                            // Blur views if the App Lock is enabled
                            if scene.activationState == .foregroundActive, hasProtectedActiveScene == false {
                                sceneDelegate.addPrivacyProtection(toFirstScene: true)
                                hasProtectedActiveScene = true
                            } else {
                                sceneDelegate.addPrivacyProtection(toFirstScene: false)
                            }
                            // Manages privacy protection and resume uploads
                            sceneDelegate.sceneDidBecomeActive(scene)
                        }
                    }
                }
            }
        }
        
        // Remember that a migration is running
        CacheVars.shared.isMigrationRunning = true

        // Perform migration in background to prevent triggering watchdog after 10 s
        let queue = OperationQueue()
        self.queue = queue
        queue.name = "org.piwigo.dataMigrationQueue"
        queue.maxConcurrentOperationCount = .max
        queue.qualityOfService = .userInteractive
        queue.addOperations([migrateOperation], waitUntilFinished: false)
    }
    
    /// The app was about to be suspended: restart the migration now if it is active again, or when it will be.
    @MainActor
    private func migrationWasInterrupted(_ migrator: DataMigrator) {
        endBackgroundTaskIfActive()
        if UIApplication.shared.applicationState == .active {
            launchMigration(with: migrator)
        } else {
            isMigrationInterrupted = true
        }
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        
        coordinator.animate(alongsideTransition: { _ in
        }, completion: nil)
    }
    
    @objc func updateProgress(_ notification: Notification) {
        guard let progressString = notification.userInfo?["progress"] as? Float else { return }
        progressView.progress = Float(progressString)
    }
    
    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    
    
    // MARK: - Background Task
    private func registerBackgroundTask() {
        // Tell iOS to provide additional background execution
        // This time will be used to complete or cancel the migration.
        migrationBckgTask = UIApplication.shared.beginBackgroundTask(withName: "Data Migration Background Task", expirationHandler: { [weak self] in
            #if DEBUG
            debugPrint("Data Migration: iOS has signaled time has expired.")
            #endif
            // Function to call when iOS is going to stop the migration
            self?.endBackgroundTaskIfActive()
        })

        // Count down and halt the migration if needed
        updateTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [self] _ in
            let timeRemaining = UIApplication.shared.backgroundTimeRemaining
            let secondsRemaining = String(format: "%.1f s remaining", timeRemaining)
            #if DEBUG
            debugPrint("Data Migration: App is backgrounded - \(secondsRemaining)")
            #endif
            if timeRemaining < 5 {
                // Stop the migration
                /// The background task ends when the migration has stopped, or when its time has expired,
                /// so that iOS does not suspend the app while the migrator cleans up.
                #if DEBUG
                debugPrint("Data Migration: Migration halted due to low background time remaining.")
                #endif
                self.queue?.cancelAllOperations()
                self.updateTimer?.invalidate()
                self.updateTimer = nil
            }
        }
    }

    private func endBackgroundTaskIfActive() {
        // Called right before iOS stops the migration
        let isBackgroundTaskActive = migrationBckgTask != .invalid
        if isBackgroundTaskActive {
            #if DEBUG
            debugPrint("Data Migration: Background task ended.")
            #endif
            UIApplication.shared.endBackgroundTask(migrationBckgTask)
            migrationBckgTask = .invalid
        }
        
        // Stop the timer
        updateTimer?.invalidate()
        updateTimer = nil
    }
    
    @objc func appWillResignActive() {
        // No migration is running when it waits for the app to become active
        if isMigrationInterrupted { return }
        
        #if DEBUG
        debugPrint("Data Migration: App is going to background.")
        #endif
        let isBackgroundTaskActive = migrationBckgTask == .invalid
        if isBackgroundTaskActive {
            // Request additional background execution
            registerBackgroundTask()
        }
    }
    
    @objc func appDidBecomeActive() {
        #if DEBUG
        debugPrint( "Data Migration: App is back in foreground.")
        #endif
        endBackgroundTaskIfActive()
        
        // Restart the migration if it was interrupted
        if isMigrationInterrupted, let migrator {
            launchMigration(with: migrator)
        }
    }
}
