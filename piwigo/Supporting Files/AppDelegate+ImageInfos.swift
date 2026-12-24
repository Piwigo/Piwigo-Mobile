//
//  AppDelegate+ImageInfos.swift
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

/// Identifier of the background task fetching the details of the images in cache
let pwgBackgroundImageInfosTask = "\(Bundle.main.bundleIdentifier!).imageInfos"

/// Age of the image details refreshed by the background task (about 6 months)
let pwgImageInfosMaxAge: TimeInterval = 183 * 24 * 3600

/// Pause between two pwg.images.getInfo or pwg.images.getList requests so that the server is not overloaded
let pwgImageInfosDelay: UInt64 = 250_000_000     // 0.25 s in nanoseconds

/// Maximum number of images processed by a run before Piwigo 17: those which can be fetched in 10 minutes,
/// longer than iOS grants to a background task, so that the list remains small
let pwgImageInfosMaxPerRun = Int(10 * 60 * 1e9 / Double(pwgImageInfosDelay))

/// Maximum number of images processed by a run since Piwigo 17, which returns the details of several images per request
let pwgImageListInfosMaxPerRun = 10_000

/// Number of images imported between two checks of the expiration of the task
let pwgImageInfosImportSize = 25

extension AppDelegate
{
    // MARK: - Background Task | Image Details
    /* Fetches the details of the images in cache with pwg.images.getList, several images per
       request (since Piwigo 17), or with pwg.images.getInfo, one image after the other, so that
       the map and the image details are complete without the user displaying each image.
       The images of the recently visited albums come first, then those of their parent albums,
       then the other images, and finally the images whose details are older than about 6 months.
       Runs when the device is charging and not on networks marked as expensive by iOS
       or in Low Data Mode.

       With pwg.images.getList, only the properties not returned by pwg.categories.getImages are
       requested for the images whose details are unknown. All properties are requested for refreshing
       old details (see pwgImagesGetListContent). The number of images per request does not exceed
       the limit applied by the server when listing images. If the server nevertheless refuses a request
       for being too large, the limit given in its error message is adopted. The limit is only kept
       in memory: the administrator may change it and the user may switch to another server.
       Without usable limit, the details are fetched with pwg.images.getInfo.

       The task is rescheduled until no image is left without details. It is then scheduled
       again only after images were added to the cache by the background task listing images,
       which schedules it directly, or were uploaded by the app, see ImageProvider.didAddImages().

       For testing the background task:
       - Build and run the app on a device, then background it to schedule the task.
       - Bring the app to the foreground again. Then in Xcode, hit the pause button in the debugger, type one of the commands:
         e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"net.lelievre-berna.piwigo.imageInfos"]
         e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateExpirationForTaskWithIdentifier:@"net.lelievre-berna.piwigo.imageInfos"]
       - and continue the execution.
     */
    func registerImageInfosTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: pwgBackgroundImageInfosTask, using: .main) { bgTask in
            // Check task creation
            guard let task = bgTask as? BGProcessingTask else { return }

            // Don't fetch image details now if a migration is planned
            if CacheVars.shared.isMigrationRunning {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundImageInfosTask)' rescheduled because a migration is ongoing.")
                task.setTaskCompleted(success: false)
                return
            }

            // iOS may launch the task when the app is active (since iOS 18)
            // Image details are then fetched while the user browses images
            /// Comment below lines to debug BGProcessingTask
            if UploadVars.shared.isApplicationActive {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundImageInfosTask)' halted because the app is active.")
                task.setTaskCompleted(success: false)
                return
            }
            
            // Leave the network and the server to the uploads
            if UploadVars.shared.isUploadTaskActive {
                AppDelegate.logger.notice("Background task '\(pwgBackgroundImageInfosTask)' halted because images are being uploaded.")
                self.scheduleImageInfos()
                task.setTaskCompleted(success: false)
                return
            }

            // Fetch the details of the images
            self.handleImageInfos(task: task)
        }

        // Schedule the task when images are uploaded while the app is in the background
        /// Posted from background contexts (upload imports), hence delivered on the main queue.
        NotificationCenter.default.addObserver(forName: .pwgShouldFetchImageDetails,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleImageInfosInBackground()
            }
        }
    }

    private func scheduleImageInfosInBackground() {
        // Performed in the main queue, i.e. not while the app is entering the background
        DispatchQueue.main.async {
            // The task is scheduled when the app enters the background
            if UploadVars.shared.isApplicationActive { return }
            self.scheduleImageInfos()
        }
    }

    nonisolated func scheduleImageInfos() {
        // NOP until the user establishes a connection to a Piwigo server
        guard ServerVars.shared.serverPath.isEmpty == false,
              ServerVars.shared.login.isEmpty == false
        else { return }

        // NOP if no image is left without details
        guard CacheVars.shared.shouldFetchImageDetails
        else {
            AppDelegate.logger.notice("Background task '\(pwgBackgroundImageInfosTask)' not scheduled: no image missing details.")
            return
        }

        // Fetching requires network connectivity and external power
        let request = BGProcessingTaskRequest(identifier: pwgBackgroundImageInfosTask)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true

        // Submit image details request
        do {
            try BGTaskScheduler.shared.submit(request)
            AppDelegate.logger.notice("Background task '\(pwgBackgroundImageInfosTask)' submitted with success.")
        } catch {
            AppDelegate.logger.notice("Failed to submit background task '\(pwgBackgroundImageInfosTask)': \(error.localizedDescription)")
        }
    }

    nonisolated private func handleImageInfos(task: BGProcessingTask) {
        let shared = SharedBackgroundTask(task: task)

        // Launch image details task
        let infosTask = Task(priority: .utility) {

            // Remember when the task started to log its duration
            let startTime = Date.timeIntervalSinceReferenceDate
            var nberOfImages = 0, nberOfSkippedImages = 0, nberOfPendingImages = 0
            var nberOfRequests = 0, requestsDuration = TimeInterval.zero
            var isPausedForUploads = false
            /// IDs of the images whose details were requested, nil until the images are selected
            var requestedIDs: Set<Int64>?

            // Defer finishing code to manage unhandled errors or crashes
            var success = false
            defer {
                // Any image left without details?
                /// The images refused by the server are not requested again until images are added.
                /// The flag is reset before checking the cache so that images added meanwhile are not missed.
                if let requestedIDs {
                    CacheVars.shared.shouldFetchImageDetails = false
                    if ImageProvider().hasImagesMissingDetails(ignoring: requestedIDs,
                                                               inContext: DataController.shared.newTaskContext()) {
                        CacheVars.shared.shouldFetchImageDetails = true
                    }
                }

                // Schedule the next run if images remain
                self.scheduleImageInfos()

                // Inform the background task scheduler that the task is complete.
                shared.task.setTaskCompleted(success: success)
            }

            do {
                // Retrieve the current user account data
                let bckgContext = DataController.shared.newTaskContext()
                guard var userData = try? UserProvider().getPropertiesOfCurrentUser(inContext: bckgContext)
                else {
                    AppDelegate.logger.notice("Background task '\(pwgBackgroundImageInfosTask)' stopped: no user account.")
                    return
                }

                // Images whose details are unknown or old, in order of priority
                /// "17.0.0RC1" is ordered after "17.0.0".
                let usesGetList = ServerVars.shared.pwgVersion.compare("17.0.0", options: .numeric) != .orderedAscending
                let imageIDs = ImageProvider().getIDsOfImagesMissingDetails(refreshingDetailsOlderThan: pwgImageInfosMaxAge,
                                                                            limit: usesGetList ? pwgImageListInfosMaxPerRun : pwgImageInfosMaxPerRun,
                                                                            inContext: bckgContext)
                nberOfPendingImages = imageIDs.unknown.count + imageIDs.outdated.count
                requestedIDs = []
                if nberOfPendingImages == 0 {
                    success = true
                    AppDelegate.logger.notice("Background task '\(pwgBackgroundImageInfosTask)' completed: no image missing details.")
                    return
                }

                // Re-login if the session was closed
                try await UploadManager.shared.checkSession(ofUser: &userData)
                if Task.isCancelled { return }

                // Number of images requested at once with pwg.images.getList, nil when using pwg.images.getInfo
                var nberPerRequest = usesGetList
                    ? min(pwgImagesGetListContent.maxNberOfImages, ServerVars.shared.maxNberOfImagesPerRequest) : nil

                // Fetch the details of the images, one request after the other
                let imageProvider = ImageProvider()
                var unknownIDs = imageIDs.unknown[...], outdatedIDs = imageIDs.outdated[...]
                var isFirstRequest = true
                while unknownIDs.isEmpty == false || outdatedIDs.isEmpty == false {
                    // Pause between two requests
                    if isFirstRequest == false {
                        try? await Task.sleep(nanoseconds: pwgImageInfosDelay)
                    }
                    isFirstRequest = false
                    if Task.isCancelled { break }
                    // Pause while images are being uploaded, the next run resumes with the remaining images
                    if UploadVars.shared.isUploadTaskActive {
                        isPausedForUploads = true
                        break
                    }
                    // Next images whose details are unknown, then those whose details are old
                    let content: pwgImagesGetListContent = unknownIDs.isEmpty ? .all : .details
                    let nextIDs = Array((unknownIDs.isEmpty ? outdatedIDs : unknownIDs).prefix(nberPerRequest ?? 1))
                    let requestStart = Date.timeIntervalSinceReferenceDate
                    if nberPerRequest != nil {
                        let imagesData: [ImageGetInfo]
                        do throws(PwgKitError) {
                            imagesData = try await JSONManager.shared.getInfos(forIDs: nextIDs, content: content,
                                                                               allowsCostlyNetworkAccess: false)
                        }
                        catch {
                            // Too many images requested? ► Adopt the limit of the server
                            /// Any other error concerns the request and not one of the images ► Stop
                            guard case .pwgError(code: 1003, let message) = error else { throw error }
                            nberPerRequest = pwgImagesGetListContent.maxNberOfImages(fromErrorMessage: message,
                                                                                     afterRefusalOf: nextIDs.count)
                            if let nberPerRequest {
                                ServerVars.shared.maxNberOfImagesPerRequest = nberPerRequest
                            }
                            AppDelegate.logger.notice("Background task '\(pwgBackgroundImageInfosTask)': \(nextIDs.count) images per request refused by the server, continues with \(nberPerRequest.map({ "\($0)" }) ?? "pwg.images.getInfo").")
                            continue
                        }
                        nberOfRequests += 1
                        requestsDuration += Date.timeIntervalSinceReferenceDate - requestStart
                        if Task.isCancelled { break }
                        switch content {
                        case .details:
                            try await imageProvider.importDetails(imagesData)
                        case .all:
                            /// Imported in small groups so that the task stops soon after its expiration:
                            /// importing 500 images takes about 7 s on an iPad.
                            for start in stride(from: 0, to: imagesData.count, by: pwgImageInfosImportSize) {
                                if Task.isCancelled { break }
                                let end = min(start + pwgImageInfosImportSize, imagesData.count)
                                try await imageProvider.importImagesOfSeveralAlbums(Array(imagesData[start..<end]))
                            }
                        }
                        // The import may have been interrupted
                        if Task.isCancelled { break }
                        nberOfImages += imagesData.count
                        /// The server leaves out the images which it would refuse (e.g. deleted since).
                        nberOfSkippedImages += max(0, nextIDs.count - imagesData.count)
                        requestedIDs?.formUnion(nextIDs)
                        if unknownIDs.isEmpty {
                            outdatedIDs.removeFirst(nextIDs.count)
                        } else {
                            unknownIDs.removeFirst(nextIDs.count)
                        }
                        continue
                    }
                    guard let imageID = unknownIDs.popFirst() ?? outdatedIDs.popFirst() else { break }
                    do throws(PwgKitError) {
                        let imageData = try await JSONManager.shared.getInfos(forID: imageID, allowsCostlyNetworkAccess: false)
                        nberOfRequests += 1
                        requestsDuration += Date.timeIntervalSinceReferenceDate - requestStart
                        if Task.isCancelled { break }
                        try await imageProvider.importImagesOfSeveralAlbums([imageData])
                        nberOfImages += 1
                        requestedIDs?.insert(imageID)
                    }
                    catch {
                        // Skip images refused by the server (e.g. deleted since), stop on other errors
                        if case .pwgError = error, error.requiresLogout == false {
                            nberOfSkippedImages += 1
                            requestedIDs?.insert(imageID)
                            continue
                        }
                        throw error
                    }
                }

                // Inform that the task is completed with success
                success = Task.isCancelled == false && isPausedForUploads == false
                let duration = Date.timeIntervalSinceReferenceDate - startTime
                let outcome = success ? "completed with success" : isPausedForUploads ? "paused because images are being uploaded" : "interrupted"
                AppDelegate.logger.notice(unsafe "Background task '\(pwgBackgroundImageInfosTask)' \(outcome) (\(nberOfImages) of \(nberOfPendingImages) images, \(nberOfSkippedImages) skipped, in \(String(format: "%.1f", duration)) s, \(nberOfRequests) requests answered in \(String(format: "%.1f", requestsDuration)) s).")
            }
            catch {
                let duration = Date.timeIntervalSinceReferenceDate - startTime
                AppDelegate.logger.notice(unsafe "Background task '\(pwgBackgroundImageInfosTask)' failed after \(nberOfImages) of \(nberOfPendingImages) images, \(nberOfSkippedImages) skipped, in \(String(format: "%.1f", duration)) s: \(error.localizedDescription)")
            }
        }

        // Task expiration management
        /// Called by BackgroundTasks on an arbitrary thread, hence @Sendable (nonisolated).
        task.expirationHandler = { @Sendable in
            // Flags the task as cancelled.
            infosTask.cancel()
            AppDelegate.logger.notice("Background task '\(pwgBackgroundImageInfosTask)' expiration handler fired.")
        }
    }
}
