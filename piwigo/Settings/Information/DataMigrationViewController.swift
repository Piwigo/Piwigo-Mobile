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

final class DataMigrationViewController: UIViewController {
    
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
        stopEstimatedProgress()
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
                
                guard let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate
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
        guard let progress = notification.userInfo?["progress"] as? Float else { return }
        stopEstimatedProgress()
        progressView.progress = progress
        
        // A step reporting no progress begins: advance the bar according to the time it should take
        if let storeSize = notification.userInfo?["storeSize"] as? Int64, storeSize > 0 {
            startEstimatedProgress(lasting: Self.estimatedDuration(ofStepForStoreOfSize: storeSize))
        }
    }
    
    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    
    
    // MARK: - Estimated Progress
    /// Advances the progress bar during the migration steps which report no progress,
    /// i.e. those whose mapping model is inferred
    private var estimatedProgressTimer: Timer?
    
    /// The bar advances up to this value at the estimated end of the step, and jumps to 1 when the step completes
    private static let estimatedProgressMax: Float = 0.9
    
    /**
     Time taken by an inferred migration step, proportional to the size of the store and inversely proportional
     to the single-core score of the processor. The migration 0P → 0Q of a 411.9 MB store holding 40,000 images took:
     — 10.0 s for the step (12.1 s in all) on an iPad Pro 11-inch 2018 (A12X, score 1340), i.e. 13,400 score·s,
     — 4.3 s in all on an iPhone 16 Pro (A18 Pro, score 2890), i.e. about 3.6 s for the step and 10,400 score·s.
     The average, 11,900 score·s, gives 19 s for the step on an iPhone 6s with the same store.
     */
    private static func estimatedDuration(ofStepForStoreOfSize storeSize: Int64) -> TimeInterval {
        let referenceStoreSize = 411_900_000.0      // bytes
        let referenceScoreSeconds = 11_900.0        // single-core score × seconds for the reference store
        let score = Double(max(UIDevice.current.singleCoreScore, 1))
        return max(referenceScoreSeconds / score * Double(storeSize) / referenceStoreSize, 0.5)
    }
    
    @MainActor
    private func startEstimatedProgress(lasting duration: TimeInterval) {
        let startDate = Date()
        let startProgress = progressView.progress
        let span = max(Self.estimatedProgressMax - startProgress, 0)
        estimatedProgressTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                // Eases out, so that the bar slows down when approaching the end of the estimated duration
                let fraction = Float(min(Date().timeIntervalSince(startDate) / duration, 1))
                self.progressView.progress = startProgress + span * (1 - (1 - fraction) * (1 - fraction))
                if fraction >= 1 { self.stopEstimatedProgress() }
            }
        }
        RunLoop.main.add(estimatedProgressTimer!, forMode: .common)
    }
    
    @MainActor
    private func stopEstimatedProgress() {
        estimatedProgressTimer?.invalidate()
        estimatedProgressTimer = nil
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
            // Scheduled on the main run loop
            MainActor.assumeIsolated {
                let timeRemaining = UIApplication.shared.backgroundTimeRemaining
                let secondsRemaining = unsafe String(format: "%.1f s remaining", timeRemaining)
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
