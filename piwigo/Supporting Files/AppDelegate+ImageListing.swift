//
//  AppDelegate+ImageListing.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 06/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import BackgroundTasks
import Foundation
import UIKit

import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUploadKit

/// Identifier of the background task listing the images of the albums not displayed yet
let pwgBackgroundImageListingTask = "\(Bundle.main.bundleIdentifier!).imageListing"

extension AppDelegate
{
    // MARK: - Background Task | Image Listing
    /* Lists the images of the albums whose images were never fetched, so that the map
       and the image details can be completed without the user opening each album.
       Runs when the device is charging and not on networks marked as expensive by iOS
       or in Low Data Mode. Images and album links are only added, never removed:
       the album view keeps removing the images deleted from the server.
       Scheduled when the app enters the background and after each album data refresh,
       and rescheduled by itself only when albums remain to be listed.

       For testing the background task:
       - Build and run the app on a device, then background it to schedule the task.
       - Bring the app to the foreground again. Then in Xcode, hit the pause button in the debugger, type one of the commands:
         e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"net.lelievre-berna.piwigo.imageListing"]
         e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateExpirationForTaskWithIdentifier:@"net.lelievre-berna.piwigo.imageListing"]
       - and continue the execution.
     */
    func registerImageListingTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: pwgBackgroundImageListingTask, using: .main) { bgTask in
            // Check task creation
            guard let task = bgTask as? BGProcessingTask else { return }

            // Don't list images now if a migration is planned
            if CacheVars.shared.isMigrationRunning {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundImageListingTask)' rescheduled because a migration is ongoing.")
                task.setTaskCompleted(success: false)
                return
            }

            // iOS may launch the task when the app is active (since iOS 18)
            // Images are then fetched while the user browses albums
            /// Comment below lines to debug BGProcessingTask
            if UploadVars.shared.isApplicationActive {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundImageListingTask)' halted because the app is active.")
                task.setTaskCompleted(success: false)
                return
            }
            
            // Leave the network and the server to the uploads
            if UploadVars.shared.isUploadTaskActive {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundImageListingTask)' halted because images are being uploaded.")
                self.scheduleImageListing()
                task.setTaskCompleted(success: false)
                return
            }

            // List the images of the albums missing images
            self.handleImageListing(task: task)
        }
    }

    nonisolated func scheduleImageListing() {
        // NOP until the user establishes a connection to a Piwigo server
        guard ServerVars.shared.serverPath.isEmpty == false,
              ServerVars.shared.login.isEmpty == false
        else { return }

        // Listing requires network connectivity and external power
        let request = BGProcessingTaskRequest(identifier: pwgBackgroundImageListingTask)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true

        // Submit image listing request
        do {
            try BGTaskScheduler.shared.submit(request)
            AppDelegate.logger.notice("Background task '\(pwgBackgroundImageListingTask)' submitted with success.")
        } catch {
            AppDelegate.logger.notice("Failed to submit background task '\(pwgBackgroundImageListingTask)': \(error.localizedDescription)")
        }
    }

    /// Lists the images of the albums whose images were never fetched and adds them to the cache.
    /// Called by the background task, and by the app before producing screenshots (see AppDelegate+Screenshots).
    /// - Returns: true if the work was completed with success.
    nonisolated func listImagesOfAlbumsMissingImages() async -> Bool {
        // Remember when the task started to log its duration
        let startTime = Date.timeIntervalSinceReferenceDate
        var nberOfAlbums = 0, nberOfImages = 0, nberOfNewImages = 0
        /// An import which fails may have added images beforehand, whose number is then unknown
        var isImporting = false
        /// Albums left to an album view, whose images might not all be fetched
        var hasSkippedAlbums = false

        // Defer finishing code to manage unhandled errors or crashes
        var success = false
        defer {
            // Schedule the next listing only if albums might remain
            /// Otherwise scheduled after the next album data refresh or when the app enters the background
            if success == false || hasSkippedAlbums {
                #if !targetEnvironment(simulator)
                self.scheduleImageListing()
                #endif
            }

            // Request the details of the images added to the cache, even if the listing was interrupted
            if nberOfNewImages > 0 || isImporting {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundImageListingTask)' added \(nberOfNewImages)\(isImporting ? " or more" : "") images to the cache.")
                /// Scheduled directly, i.e. even if the app is active or if the details were already requested
                CacheVars.shared.shouldFetchImageDetails = true
                #if !targetEnvironment(simulator)
                self.scheduleImageInfos()
                #endif
            }
        }

        do {
            // Retrieve the current user account data
            let bckgContext = DataController.shared.newTaskContext()
            guard var userData = try? UserProvider().getPropertiesOfCurrentUser(inContext: bckgContext)
            else {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundImageListingTask)' stopped: no user account.")
                return success
            }

            // Albums whose images are not all in cache, grouped so that each group fills a page
            /// The server caps the number of images per page (500 by default).
            let perPage = 500
            let albums = AlbumProvider().getAlbumsMissingImages(inContext: bckgContext)
            let batches = AlbumProvider.batches(of: albums, maxImages: Int64(perPage))
            if batches.isEmpty {
                success = true
                AppDelegate.logger.notice("Background task '\(pwgBackgroundImageListingTask)' completed: no album missing images.")
                return success
            }

            // Re-login if the session was closed
            try await UploadManager.shared.checkSession(ofUser: &userData)
            if Task.isCancelled { return success }

            // List the images of each group of albums
            let imageProvider = ImageProvider()
            for batch in batches {
                // Leave the albums being fetched by an album view
                let albumIDs = batch.filter({ AlbumVars.shared.isFetchingAlbumData.contains($0) == false })
                if albumIDs.count < batch.count { hasSkippedAlbums = true }
                if albumIDs.isEmpty { continue }

                // Fetch and import all pages of images
                var page = 0
                while true {
                    if Task.isCancelled { return success }
                    // Pause while images are being uploaded, the next run resumes the listing
                    if UploadVars.shared.isUploadTaskActive {
                        AppDelegate.logger.notice("Background task '\(pwgBackgroundImageListingTask)' paused because images are being uploaded (\(nberOfImages) images of \(nberOfAlbums) albums listed).")
                        return success
                    }
                    let (paging, images) = try await JSONManager.shared.getImages(ofAlbumsWithIDs: albumIDs,
                                                                                  fromPage: page, perPage: perPage)
                    if Task.isCancelled { return success }
                    isImporting = true
                    nberOfNewImages += try await imageProvider.importImagesOfSeveralAlbums(images)
                    isImporting = false
                    nberOfImages += images.count

                    // Last page? The server returns the number of images per page it applied.
                    if images.isEmpty || images.count < Int(paging.perPage) { break }
                    page += 1
                }
                nberOfAlbums += albumIDs.count
            }

            // Inform that the task is completed with success
            success = true
            let duration = Date.timeIntervalSinceReferenceDate - startTime
            AppDelegate.logger.notice(unsafe "Background task '\(pwgBackgroundImageListingTask)' completed with success (\(nberOfImages) images of \(nberOfAlbums) albums in \(String(format: "%.1f", duration)) s).")
        }
        catch {
            let duration = Date.timeIntervalSinceReferenceDate - startTime
            AppDelegate.logger.notice(unsafe "Background task '\(pwgBackgroundImageListingTask)' failed after listing \(nberOfImages) images of \(nberOfAlbums) albums in \(String(format: "%.1f", duration)) s: \(error.localizedDescription)")
        }
        return success
    }

    nonisolated private func handleImageListing(task: BGProcessingTask) {
        let shared = SharedBackgroundTask(task: task)

        // Launch image listing task
        let listingTask = Task(priority: .utility) {
            let success = await self.listImagesOfAlbumsMissingImages()

            // Inform the background task scheduler that the task is complete.
            shared.task.setTaskCompleted(success: success)
        }

        // Task expiration management
        /// Called by BackgroundTasks on an arbitrary thread, hence @Sendable (nonisolated).
        task.expirationHandler = { @Sendable in
            // Flags the task as cancelled.
            listingTask.cancel()
            AppDelegate.logger.notice("Background task '\(pwgBackgroundImageListingTask)' expiration handler fired.")
        }
    }
}
