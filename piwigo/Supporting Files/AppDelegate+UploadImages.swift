//
//  AppDelegate+UploadImages.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 19/07/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import BackgroundTasks
import Foundation
import UIKit

import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUploadKit

extension AppDelegate
{
    // MARK: - Background Task | Uploads
    /* For testing the background task:
     - Build and run the app, then background it to schedule the task.
     - Bring the app to the foreground again. Then in Xcode, hit the pause button in the debugger, type one of the commands:
     e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"net.lelievre-berna.piwigo.uploadManager"]
     e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateExpirationForTaskWithIdentifier:@"net.lelievre-berna.piwigo.uploadManager"]
     - and continue the execution.
     */
    func registerBgUploadImagesTask() {
        // Register background upload task
        BGTaskScheduler.shared.register(forTaskWithIdentifier: pwgBackgroundUploadTask, using: .main) { bgTask in
            // Check task creation
            guard let task = bgTask as? BGProcessingTask else { return }
                        
            // Don't upload images now if a migration is planned
            if CacheVars.shared.isMigrationRunning {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundUploadTask)' rescheduled because a migration is ongoing.")
                task.setTaskCompleted(success: false)
                return
            }
            
            // iOS may launch the task when the app is active (since iOS 18)
            /// Comment below lines to debug BGProcessingTask
            if UploadVars.shared.isApplicationActive {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundUploadTask)' halted because the app is active.")
                task.setTaskCompleted(success: false)
                return
            }
            
            // Already uploading? ► Try again later in case the continued task is interrupted
            /// Both tasks must not run together: this one would reset the requests being processed by the other.
            if UploadVars.shared.isContinuedProcessingTaskActive {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundUploadTask)' rescheduled because images are being uploaded.")
                Task(priority: .utility) { @UploadManagerActor in
                    UploadManager.shared.scheduleNextUpload()
                }
                task.setTaskCompleted(success: false)
                return
            }
            
            // Are conditions appropriate?
            if ProcessInfo.processInfo.isLowPowerModeEnabled ||
                [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) ||
                (UploadVars.shared.wifiOnlyUploading && !ServerVars.shared.isConnectedToWiFi) {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundUploadTask)' halted because in Low-Power mode, Wi-Fi unavailable, or device in high thermal state.")
                task.setTaskCompleted(success: false)
                return
            }
            
            // Start network monitoring
            Task { @NetworkMonitoring in
                await self.networkMonitor?.startMonitoring()
            }
            
            // Handle next upload
            /// BGTask isn't Sendable, but its expiration handler and completion may be set and called from any thread.
            nonisolated(unsafe) let uncheckedTask = task
            Task(priority: .utility) { @UploadManagerActor in
                unsafe UploadManager.shared.handleNextUpload(task: uncheckedTask)
            }
        }
    }
    
    @available(iOS 26.0, *)
    func registerBgContinuedUploadImagesTask() {
        // Register continued background upload task
        BGTaskScheduler.shared.register(forTaskWithIdentifier: pwgBackgroundContinuedUploadTask, using: .main) { bgTask in
            // Check task creation
            guard let task = bgTask as? BGContinuedProcessingTask else { return }
            
            // Don't upload images now if a migration is planned
            if CacheVars.shared.isMigrationRunning {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundContinuedUploadTask)' rescheduled because a migration is ongoing.")
                task.setTaskCompleted(success: true)
                return
            }
            
            // Handle next uploads
            /// BGTask isn't Sendable, but its expiration handler and completion may be set and called from any thread.
            nonisolated(unsafe) let uncheckedTask = task
            Task(priority: .utility) { @UploadManagerActor in
                unsafe UploadManager.shared.handleContinuedUpload(task: uncheckedTask)
            }
        }
    }
}


// MARK: - Background Time
/// Background time requested to iOS, given back once only: either when the work is done
/// or when iOS announces that this time expires, because it would terminate the app otherwise.
final class BackgroundTimeTask: @unchecked Sendable {
    
    private let application: UIApplication
    private let lock = NSLock()
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var isEnded = false
    
    private init(application: UIApplication) {
        self.application = application
    }
    
    /// Returns the function giving the time back, or nil if iOS refuses it.
    static func request(to application: UIApplication) -> (@Sendable () -> Void)? {
        let task = BackgroundTimeTask(application: application)
        let identifier = application.beginBackgroundTask(withName: "Piwigo cache") { task.end() }
        guard identifier != .invalid else { return nil }
        task.didBegin(with: identifier)
        return { task.end() }
    }
    
    private func didBegin(with newIdentifier: UIBackgroundTaskIdentifier) {
        // Did the time expire before its identifier was known?
        let hasExpired = lock.withLock {
            identifier = newIdentifier
            return isEnded
        }
        if hasExpired { application.endBackgroundTask(newIdentifier) }
    }
    
    private func end() {
        let identifierToEnd = lock.withLock { () -> UIBackgroundTaskIdentifier in
            if isEnded { return .invalid }
            isEnded = true
            return identifier
        }
        if identifierToEnd != .invalid { application.endBackgroundTask(identifierToEnd) }
    }
}
