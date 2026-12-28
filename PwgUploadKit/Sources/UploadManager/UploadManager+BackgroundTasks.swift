//
//  UploadManager+BackgroundTasks.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 02/04/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import BackgroundTasks
import CoreData
import Foundation
import Photos
import PwgKit
import PwgCacheKit

/// Number of upload requests prepared concurrently by a background task.
/// The jobs interleave on the upload actor: while a video export waits on AVFoundation, the
/// following requests are prepared and their transfers launched in the meantime.
/// Only the BGContinuedProcessingTask, which iOS 26 runs on recent devices, prepares two
/// requests at a time — two 4K HDR exports at once remain well within its budget. The
/// BGProcessingTask also runs on older devices, whose background memory limit is tighter,
/// and therefore prepares the requests one by one.
private func maxNberOfConcurrentPreparations(inTaskType taskType: UploadTaskType) -> Int {
    return taskType == .bckgContinuedProcessingTask ? 2 : 1
}

@UploadManagerActor
extension UploadManager
{
    // MARK: - Resume in Background Task
    public func initialiseBckgTask() async -> ([NSManagedObjectID], [NSManagedObjectID], [NSManagedObjectID]) {
        // Wait until fix completed
        guard ServerVars.shared.fixUserIsAPIKeyV412 == false
        else { return ([],[],[]) }
        
        // Reset flags
        UploadVars.shared.isPaused = false
        
        // Get Upload URI strings of active transfers
        let activeUploadsURIstr = await getUploadURIsOfTransfers()
        
        // Clear upload requests which encountered an error
        let (_,_) = await clearFailedUploads(except: activeUploadsURIstr)
        await UploadManagerActor.shared.forgetAllRetries()
        
        // Update number of uploads to complete, badge and default album view button
        self.updateNberOfUploadsToComplete()
        
        // Get IDs of uploads to finish
        let toFinish = UploadProvider().getIDsOfPendingUploads(onlyInStates: [.uploaded], inContext: self.uploadBckgContext).0
        
        // Get IDs of uploads to transfer
        let toTransfer = UploadProvider().getIDsOfPendingUploads(onlyInStates: [.prepared], inContext: self.uploadBckgContext).0
        
        // Append auto-upload requests if requested
        if UploadVars.shared.isAutoUploadActive {
            await self.appendAutoUploadRequests(inBckgTask: true)
        } else {
            await self.disableAutoUpload(inBckgTask: true)
        }
        
        // Get IDs of uploads to prepare
        var toPrepare = UploadProvider().getIDsOfPendingUploads(onlyInStates: [.waiting], inContext: self.uploadBckgContext).0
        
        // Limit number of uploads to prepare to 100 transfers, i.e. a few hundreds URLSessionTasks
        let maxNberToPrepare = max(0, maxNberOfUploadsPerBckgTask - toTransfer.count)
        if toPrepare.count > maxNberToPrepare {
            toPrepare.removeLast(toPrepare.count - maxNberToPrepare)
        }
        
        // Logs stats
        UploadManager.logger.notice("Resuming uploads: \(toTransfer.count) file(s) to transfer, \(toPrepare.count) upload(s) to prepare")
        
        // Submit to the moderator the images of a previous series which could not be, if any
        await endSeriesOfUploadsIfNeeded()
        
        // Returns object IDs of upload requests to transfer and prepare
        return (toFinish, toTransfer, toPrepare)
    }
    
    
    // MARK: - Processing Task
    public func scheduleNextUpload() {
        // Schedule upload not earlier than 15 minute from now
        // Uploading requires network connectivity and external power
        let request = BGProcessingTaskRequest.init(identifier: pwgBackgroundUploadTask)
        request.earliestBeginDate = Date.init(timeIntervalSinceNow: 15 * 60)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true
        
        // Submit upload request
        do {
            try BGTaskScheduler.shared.submit(request)
            UploadManager.logger.notice("Background task '\(pwgBackgroundUploadTask)' submitted with success.")
        } catch {
            UploadManager.logger.notice("Failed to submit background task '\(pwgBackgroundUploadTask)': \(error.localizedDescription)")
        }
    }
    
    public func handleNextUpload(task: BGProcessingTask) {
        // Will tell that this background task is active
        UploadVars.shared.isProcessingTaskActive = true
        
        // Schedule the next uploads if needed
        if UploadVars.shared.nberOfUploadsToComplete != 0 {
            UploadManager.logger.notice("Schedule next background task '\(pwgBackgroundUploadTask)'.")
            scheduleNextUpload()
        }
        
        // Launch upload task
        let uploadTask = Task(priority: .utility) { @UploadManagerActor in
            
            // Defer finishing code to managed unhandled error or crashes
            var success = false
            defer {
                // Task completed w/ or w/o success
                UploadVars.shared.isProcessingTaskActive = false
                
                // Perform last actions according to app state
                self.finishUploadProcessingTask()
                
                // Inform the background task scheduler that the task is complete.
                task.setTaskCompleted(success: success)
            }
            
            // Get IDs of a first batch of upload requests (limited to 25, i.e. a few hundreds URLSessionTasks)
            var (toFinish, toTransfer, toPrepare) = await UploadManager.shared.initialiseBckgTask()
            
            // Finish transfers
            if !toFinish.isEmpty && !shouldStopUploadTask() && !Task.isCancelled {
                await UploadManager.shared.finishTransferOfUpload(withIDs: toFinish, inTaskType: .bckgProcessingTask,
                                                                  addingImagesToCache: true)
                toFinish.removeAll()
            }
            
            // Launch transfers
            while !toTransfer.isEmpty {
                // Low-Power mode activated? No required Wi-Fi? Task cancelled?
                if shouldStopUploadTask() || Task.isCancelled { break }
                
                // Launch transfer
                let uploadID = toTransfer.removeFirst()
                await UploadManager.shared.transferOrCopyFileOfUpload(withID: uploadID, inTaskType: .bckgProcessingTask)
            }
            
            // Prepare uploads and launch transfers
            await UploadManager.shared.prepareUploads(withIDs: toPrepare, inTaskType: .bckgProcessingTask)
            
            // Task cancelled? Low-Power mode enabled? Wi-Fi required?
            if Task.isCancelled {
                // Inform that the task is stopped
                UploadManager.logger.notice("Background task '\(pwgBackgroundUploadTask)' cancelled by iOS.")
            }
            else if ProcessInfo.processInfo.isLowPowerModeEnabled {
                // Inform that the task is stopped
                UploadManager.logger.notice("Background task '\(pwgBackgroundUploadTask)' stopped: Low-Power mode is enabled.")
            }
            else if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) {
                // Inform that the task is stopped
                UploadManager.logger.notice("Background task '\(pwgBackgroundUploadTask)' stopped: Device in high thermal state.")
            }
            else if UploadVars.shared.wifiOnlyUploading && !ServerVars.shared.isConnectedToWiFi {
                // Inform that the task is stopped
                UploadManager.logger.notice("Background task '\(pwgBackgroundUploadTask)' stopped: Wi-Fi required, but not connected.")
            }
            else {
                // Inform that the task is completed with success
                success = true
                UploadManager.logger.notice("Background task '\(pwgBackgroundUploadTask)' completed with success.")
             }
        }

        // Task expiration management
        /// Called by BackgroundTasks on an arbitrary thread, hence @Sendable (nonisolated).
        task.expirationHandler = { @Sendable in
            // Flags the task as cancelled.
            uploadTask.cancel()
            UploadManager.logger.notice("Background task '\(pwgBackgroundUploadTask)' expiration handler fired.")
        }
    }
    
    /// Prepares the queued upload requests, keeping as many jobs in flight as the task type
    /// allows, and appends the requests submitted while the task runs.
    /// Every job is a child of the task group, so none of them outlives this method: a background
    /// task cannot complete — and the app be suspended — while a video is still being exported.
    /// Should iOS expire the task, cancellation propagates to the jobs in flight, which report
    /// their request as retryable.
    private func prepareUploads(withIDs uploadIDs: [NSManagedObjectID],
                                inTaskType taskType: UploadTaskType) async
    {
        var toPrepare = uploadIDs
        let maxNberOfJobs = maxNberOfConcurrentPreparations(inTaskType: taskType)
        await withTaskGroup(of: Void.self) { group in
            var nberOfJobsInFlight = 0
            while true {
                // Low-Power mode activated? No required Wi-Fi? Task cancelled? Device in high thermal state?
                if shouldStopUploadTask() || Task.isCancelled { break }
                
                // Launch jobs until the maximum number of concurrent preparations is reached
                while nberOfJobsInFlight < maxNberOfJobs, toPrepare.isEmpty == false {
                    let uploadID = toPrepare.removeFirst()
                    group.addTask {
                        await UploadManager.shared.prepareUpload(withID: uploadID, inTaskType: taskType)
                    }
                    nberOfJobsInFlight += 1
                }
                
                // Nothing left to prepare?
                if nberOfJobsInFlight == 0 { break }
                
                // Wait for the next job to complete
                _ = await group.next()
                nberOfJobsInFlight -= 1
                
                // Get IDs of uploads waiting for preparation
                let waitingIDs = UploadProvider().getIDsOfPendingUploads(onlyInStates: [.waiting], inContext: self.uploadBckgContext).0
                
                // Remove IDs of uploads already in the queue
                /// The requests being prepared and those already prepared are not in the .waiting
                /// state, so they are never fetched twice.
                let alreadyQueuedIDs = Set(waitingIDs).intersection(Set(toPrepare))
                var uploadIDsToAdd = waitingIDs
                uploadIDsToAdd.removeAll(where: { alreadyQueuedIDs.contains($0) })
                
                // Limit the number of uploads to prepare, i.e. a few hundreds URLSessionTasks
                let maxNberToPrepare = max(0, maxNberOfUploadsPerBckgTask - toPrepare.count)
                if uploadIDsToAdd.count > maxNberToPrepare {
                    uploadIDsToAdd.removeLast(uploadIDsToAdd.count - maxNberToPrepare)
                }
                
                // Did the user submit additional upload requests?
                if uploadIDsToAdd.isEmpty == false {
                    toPrepare.append(contentsOf: uploadIDsToAdd)
                    UploadManager.logger.notice("Added \(uploadIDsToAdd.count) upload requests to '\(taskType.rawValue)'.")
                }
            }
            
            // Await the jobs still in flight before returning
            await group.waitForAll()
        }
    }
    
    private func shouldStopUploadTask() -> Bool {
        // Low-Power mode enabled? Wi-Fi required? Device in high thermal state?
        return ProcessInfo.processInfo.isLowPowerModeEnabled ||
                [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) ||
                (UploadVars.shared.wifiOnlyUploading && !ServerVars.shared.isConnectedToWiFi)
    }
    
    private func finishUploadProcessingTask() {
        // Explicitly abort pending CoreData work
        self.uploadBckgContext.rollback()
        
        // Is the app in the foreground?
        if UploadVars.shared.isApplicationActive {
            // Resume upload activities in the foreground
            Task(priority: .utility) { @UploadManagerActor in
                UploadVars.shared.didResumeUploads = false
                await UploadManager.shared.resumeInForeground()
            }
        } else {
            // Stop network monitoring
            NotificationCenter.default.post(name: .pwgStopNetworkMonitoring, object: nil)
        }
    }
    
    
    // MARK: - Continued Processing Task
    #if os(iOS) && !targetEnvironment(macCatalyst)
    @available(iOS 26.0, *)
    public func runContinuedUploadTask() {
        // Is there something to upload?
        let states = UploadProvider().getStatesOfPendingUploads(inContext: self.uploadBckgContext)
        let hasUploads = UploadSeriesProgress<NSManagedObjectID>.hasUploadsToProcess(amongStates: states)
        
        // Should we postpone uploads?
        if (hasUploads == false && !UploadVars.shared.isAutoUploadActive) ||
            UploadVars.shared.isContinuedProcessingTaskActive ||
            UploadVars.shared.isPaused ||
            ProcessInfo.processInfo.isLowPowerModeEnabled ||
            [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) ||
            (UploadVars.shared.wifiOnlyUploading && !ServerVars.shared.isConnectedToWiFi) {

            // Propose to delete uploaded images of the photo Library once a day
            // or immediately if there is no pending upload request, if any
            suggestToDeleteUploadedImages(withPendingUploads: UploadVars.shared.nberOfUploadsToComplete)
            
            // Submit to the moderator the images of a previous series which could not be, if any
            Task(priority: .utility) { @UploadManagerActor in
                await self.endSeriesOfUploadsIfNeeded()
            }
            return
        }
        
        // Schedule continued upload now
        // Continued uploading requires network connectivity but not external power
        let title = "Piwigo"
        let subtitle = String(localized: "backgroundTask_preparing", bundle: .pwgUploadKit,
                              comment: "Preparing uploads…")
        let request = BGContinuedProcessingTaskRequest(identifier: pwgBackgroundContinuedUploadTask,
                                                       title: title, subtitle: subtitle)
        request.strategy = .queue   // Queues the task to begin as soon as possible
        
        // Submit upload request
        do {
            try BGTaskScheduler.shared.submit(request)
            UploadManager.logger.notice("Background task '\(pwgBackgroundContinuedUploadTask)' submitted with success.")
        } catch {
            UploadManager.logger.notice("Failed to submit background task '\(pwgBackgroundContinuedUploadTask)': \(error.localizedDescription)")
        }
    }
    
    @available(iOS 26.0, *)
    public func handleContinuedUpload(task: BGContinuedProcessingTask) {
        // Will tell that this background task is active
        UploadVars.shared.isContinuedProcessingTaskActive = true
        
        // Launch upload task
        let uploadTask = Task(priority: .utility) { @UploadManagerActor in
            // Uploads which fail will be retried at the end
            self.willRetryFailedUploads = true
            
            // Defer finishing code to managed unhandled error or crashes
            var success = false
            defer {
                // Task completed w/ or w/o success
                UploadVars.shared.isContinuedProcessingTaskActive = false
                self.willRetryFailedUploads = false
                
                // Perform last actions according to app state
                self.finishUploadContinuedProcessingTask()
                
                // Inform the background task scheduler that the task is complete.
                task.setTaskCompleted(success: success)
            }
            
            // Get IDs of a first batch of upload requests (limited to 25, i.e. a few hundreds URLSessionTasks)
            var (toFinish, toTransfer, toPrepare) = await UploadManager.shared.initialiseBckgTask()
            
            // Report the progress until the task completes
            /// The transfers are performed by iOS and progress while other files are being prepared.
            var progress = UploadSeriesProgress<NSManagedObjectID>()
            self.updateProgress(&progress, of: task)
            let progressTask = Task(priority: .utility) { @UploadManagerActor in
                while true {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if Task.isCancelled { return }
                    self.updateProgress(&progress, of: task)
                }
            }
            defer { progressTask.cancel() }
            
            // Finish transfers
            if !toFinish.isEmpty && !shouldStopUploadTask() && !Task.isCancelled {
                await UploadManager.shared.finishTransferOfUpload(withIDs: toFinish, inTaskType: .bckgContinuedProcessingTask,
                                                                  addingImagesToCache: true)
                toFinish.removeAll()
            }
            
            // Launch transfers
            while !toTransfer.isEmpty {
                // Low-Power mode activated? No required Wi-Fi? Task cancelled?
                if shouldStopUploadTask() || Task.isCancelled { break }
                
                // Launch transfer
                let uploadID = toTransfer.removeFirst()
                await UploadManager.shared.transferOrCopyFileOfUpload(withID: uploadID, inTaskType: .bckgContinuedProcessingTask)
            }
            
            // Prepare uploads and launch transfers
            await UploadManager.shared.prepareUploads(withIDs: toPrepare, inTaskType: .bckgContinuedProcessingTask)
            
            // Wait for the end of the transfers launched above
            /// No suspension point below, so that a request submitted by the user is either
            /// handled by this task or by the next one.
            let isCompleted = await self.waitForEndOfTransfers()
            self.willRetryFailedUploads = false
            self.updateProgress(&progress, of: task)
            
            // Completed? Task cancelled? Low-Power mode enabled? Wi-Fi required? Device in high thermal state?
            if isCompleted, progress.nberOfFailedUploads > 0 {
                // Inform that some uploads failed
                /// They are listed in the upload queue. Those worth retrying will be resumed at the next launch
                /// of the app or of a background task.
                UploadManager.logger.notice("Background task '\(pwgBackgroundContinuedUploadTask)' stopped: \(progress.nberOfCompletedUploads) upload(s) completed, \(progress.nberOfFailedUploads) failed.")
                let subtitle = String(localized: "backgroundTask_failed \(progress.nberOfFailedUploads)", bundle: .pwgUploadKit,
                                      comment: "%lld uploads failed")
                task.updateTitle(task.title, subtitle: subtitle)
            }
            else if isCompleted {
                // Inform that the task is completed with success
                success = true
                UploadManager.logger.notice("Background task '\(pwgBackgroundContinuedUploadTask)' completed with success.")
                let subtitle = String(localized: "backgroundTask_completed \(progress.nberOfCompletedUploads)", bundle: .pwgUploadKit,
                                      comment: "%lld uploads completed")
                task.updateTitle(task.title, subtitle: subtitle)
            }
            else if Task.isCancelled {
                // Inform that the task is stopped
                UploadManager.logger.notice("Background task '\(pwgBackgroundContinuedUploadTask)' cancelled by iOS.")
                let subtitle = String(localized: "backgroundTask_cancelled", bundle: .pwgUploadKit,
                                      comment: "Uploads interrupted. Please restart the app.")
                task.updateTitle(task.title, subtitle: subtitle)
            }
            else if ProcessInfo.processInfo.isLowPowerModeEnabled {
                // Inform that the task is stopped
                UploadManager.logger.notice("Background task '\(pwgBackgroundContinuedUploadTask)' stopped: Low-Power mode is enabled.")
                let subtitle = String(localized: "backgroundTask_lowPowerMode", bundle: .pwgUploadKit,
                                      comment: "Low power mode enabled. Please turn it off.")
                task.updateTitle(task.title, subtitle: subtitle)
            }
            else if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) {
                // Inform that the task is stopped
                UploadManager.logger.notice("Background task '\(pwgBackgroundUploadTask)' stopped: Device in high thermal state.")
                let subtitle = String(localized: "backgroundTask_highThermalState", bundle: .pwgUploadKit,
                                      comment: "The device needs to cool down.")
                task.updateTitle(task.title, subtitle: subtitle)
            }
            else if UploadVars.shared.wifiOnlyUploading && !ServerVars.shared.isConnectedToWiFi {
                // Inform that the task is stopped
                UploadManager.logger.notice("Background task '\(pwgBackgroundContinuedUploadTask)' stopped: Wi-Fi required, but not connected.")
                let subtitle = String(localized: "backgroundTask_noWifi", bundle: .pwgUploadKit,
                                      comment: "Wi-Fi only uploading. Please connect to Wi-Fi.")
                task.updateTitle(task.title, subtitle: subtitle)
            }
            else {
                // Inform that the task is stopped
                /// The remaining requests will be resumed at the next launch or activation of the app.
                UploadManager.logger.notice("Background task '\(pwgBackgroundContinuedUploadTask)' stopped: \(progress.nberOfRemainingUploads) upload(s) not progressing anymore.")
                let subtitle = String(localized: "backgroundTask_cancelled", bundle: .pwgUploadKit,
                                      comment: "Uploads interrupted. Please restart the app.")
                task.updateTitle(task.title, subtitle: subtitle)
            }
        }

        // Task expiration management
        /// Called by BackgroundTasks on an arbitrary thread, hence @Sendable (nonisolated).
        task.expirationHandler = { @Sendable in
            // Flags the task as cancelled.
            uploadTask.cancel()
            UploadManager.logger.notice("Background task '\(pwgBackgroundContinuedUploadTask)' expiration handler fired.")
        }
    }
    
    /// Updates the progress bar and the number of uploads remaining shown in the Dynamic Island.
    @available(iOS 26.0, *)
    private func updateProgress(_ progress: inout UploadSeriesProgress<NSManagedObjectID>,
                                of task: BGContinuedProcessingTask) {
        // Update progress
        let states = UploadProvider().getStatesOfPendingUploads(inContext: self.uploadBckgContext)
        let transfers = Dictionary(transferCounters.map({ ($0.uid, $0.progress) }), uniquingKeysWith: { first, _ in first })
        let nberOfRetries = willRetryFailedUploads
            ? states.values.count(where: { UploadSeriesProgress<NSManagedObjectID>.statesToRetry.contains($0) })
            : nberOfTransfersAwaitingRetry
        progress.update(withStates: states, nberOfRetries: nberOfRetries) { uploadID in
            transfers[uploadID.uriRepresentation().lastPathComponent] ?? 0
        }
        task.progress.totalUnitCount = progress.totalUnitCount
        task.progress.completedUnitCount = progress.completedUnitCount
        
        // Update subtitle if needed
        if progress.nberOfRemainingUploads == 0 { return }
        let subtitle = String(localized: "backgroundTask_remaining \(progress.nberOfRemainingUploads)", bundle: .pwgUploadKit,
                              comment: "%lld uploads remaining")
        if task.subtitle != subtitle {
            task.updateTitle(task.title, subtitle: subtitle)
        }
    }
    
    /// Waits until all files are transferred and the responses of the server handled, and processes
    /// the requests that the user submitted or retried in the meantime.
    /// Retries the uploads which failed while the slow transfers continue, and then a few times
    /// if needed once the others are completed.
    /// Returns true when there is nothing left to do, even if some uploads failed, and false if the task should stop before, or if the remaining requests do not progress anymore.
    private func waitForEndOfTransfers() async -> Bool {
        // No upload was launched if the fix is not completed, see initialiseBckgTask()
        if ServerVars.shared.fixUserIsAPIKeyV412 { return true }
        
        let maxIdleTime: TimeInterval = 60
        var lastStates: [NSManagedObjectID : pwgUploadState] = [:]
        var dateOfLastActivity = Date.now
        var retryPolicy = FinalRetryPolicy()
        var earlyRetryPolicy = EarlyRetryPolicy()
        var stalledTransferPolicy = StalledTransferPolicy()
        while true {
            // Transfer or finish the uploads retried by the user
            if UploadVars.shared.isPaused == false {
                for uploadID in await UploadManagerActor.shared.dequeueUploadsToTransfer() {
                    if shouldStopUploadTask() || Task.isCancelled { break }
                    if getState(ofUploadWithID: uploadID) == .uploaded {
                        await finishTransferOfUpload(withIDs: [uploadID], inTaskType: .bckgContinuedProcessingTask,
                                                     addingImagesToCache: true)
                    } else {
                        await transferOrCopyFileOfUpload(withID: uploadID, inTaskType: .bckgContinuedProcessingTask)
                    }
                }
            }
            
            // Get IDs of the uploads being transferred by iOS
            let transferTasks = await UploadSessionManager.shared.allTasks()
            let transferredURIstrs = transferTasks
                .filter({ $0.state == .running })
                .compactMap({ $0.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID) })
            
            // Completed?
            /// No suspension point between this check and the end of the method
            let allStates = UploadProvider().getStatesOfPendingUploads(inContext: self.uploadBckgContext)
            let states = allStates
                .filter({ UploadSeriesProgress<NSManagedObjectID>.statesInProgress.contains($0.value) })
            let isHandlingOutcomes = nberOfOutcomesBeingHandled > 0 || nberOfTransfersAwaitingRetry > 0
            let nberOfFailures = getIDsOfUploadsToRetry(amongStates: allStates).count
            if states.isEmpty, isHandlingOutcomes == false, nberOfFailures == 0 { return true }
            
            // Low-Power mode activated? No required Wi-Fi? Task cancelled? Device in high thermal state?
            if shouldStopUploadTask() || Task.isCancelled { return false }
            
            // Retry the uploads which failed now that the others are completed
            if states.isEmpty, isHandlingOutcomes == false {
                guard UploadVars.shared.isPaused == false,
                      let pause = retryPolicy.pauseBeforeRetrying(nberOfFailures: nberOfFailures)
                else { return true }
                try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                if shouldStopUploadTask() || Task.isCancelled { return false }
                /// The user may have deleted or resumed some of them during the pause
                let latestStates = UploadProvider().getStatesOfPendingUploads(inContext: self.uploadBckgContext)
                await retryFailedUploads(withIDs: getIDsOfUploadsToRetry(amongStates: latestStates))
                dateOfLastActivity = Date.now
                continue
            }
            
            // Restart the transfers if none of them progresses
            if transferredURIstrs.isEmpty == false,
               stalledTransferPolicy.shouldRestart(dateOfLastActivity: dateOfLastTransferActivity, at: Date.now) {
                restartStalledTransfers(ofTasks: transferTasks)
            }
            
            // Retry the uploads which failed without waiting for the end of slow transfers
            /// Those which still have tasks, e.g. chunks being cancelled, are left for a next round, and no
            /// round starts while immediate retries are pending, so that a file is never transferred twice at once.
            if isHandlingOutcomes == false, UploadVars.shared.isPaused == false {
                let busyURIstrs = Set(transferTasks
                    .filter({ $0.state != .completed })
                    .compactMap({ $0.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID) }))
                let toRetry = getIDsOfUploadsToRetry(amongStates: allStates)
                    .filter({ busyURIstrs.contains($0.uriRepresentation().absoluteString) == false })
                if earlyRetryPolicy.shouldRetry(nberOfFailures: toRetry.count, at: Date.now) {
                    await retryFailedUploads(withIDs: toRetry)
                    dateOfLastActivity = Date.now
                    continue
                }
            }
            
            // Prepare the uploads submitted by the user in the meantime
            if states.values.contains(.waiting), UploadVars.shared.isPaused == false {
                let toPrepare = UploadProvider().getIDsOfPendingUploads(onlyInStates: [.waiting], inContext: self.uploadBckgContext).0
                await prepareUploads(withIDs: Array(toPrepare.prefix(maxNberOfUploadsPerBckgTask)),
                                     inTaskType: .bckgContinuedProcessingTask)
            }
            
            // Are the remaining uploads still progressing?
            /// A request may be left in the 'uploading' state without URLSession task, e.g. when
            /// the disk is full. It should not keep the task running for ever.
            let uploadURIstrs = Set(states.keys.map({ $0.uriRepresentation().absoluteString }))
            if isHandlingOutcomes || states != lastStates || uploadURIstrs.isDisjoint(with: transferredURIstrs) == false {
                dateOfLastActivity = Date.now
            }
            else if Date.now.timeIntervalSince(dateOfLastActivity) > maxIdleTime {
                return false
            }
            lastStates = states
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }
    
    private func getIDsOfUploadsToRetry(amongStates states: [NSManagedObjectID : pwgUploadState]) -> [NSManagedObjectID] {
        return states.filter({ UploadSeriesProgress<NSManagedObjectID>.statesToRetry.contains($0.value) }).map({ $0.key })
    }
    
    /// Re-arms the uploads which failed in a way worth retrying. They are then processed by waitForEndOfTransfers().
    /// The requests which exhausted their immediate retries are attempted once only, so that a round
    /// remains short when the server is down.
    private func retryFailedUploads(withIDs uploadIDs: [NSManagedObjectID]) async {
        if uploadIDs.isEmpty { return }
        UploadManager.logger.notice("Retrying \(uploadIDs.count) failed upload(s) before the end of '\(pwgBackgroundContinuedUploadTask)'.")
        let cleared = UploadProvider().clearFailedUploads(uploadIDs, inContext: self.uploadBckgContext)
        await UploadManagerActor.shared.addUploadsToTransfer(withIDs: cleared.toTransfer)
    }
    
    private func getState(ofUploadWithID uploadID: NSManagedObjectID) -> pwgUploadState? {
        return try? UploadProvider().getPropertiesOfUpload(withID: uploadID, inContext: self.uploadBckgContext)?.requestState
    }
    
    @available(iOS 26.0, *)
    private func finishUploadContinuedProcessingTask() {
        // Explicitly abort pending CoreData work
        self.uploadBckgContext.rollback()
        
        // Stop network monitoring
        NotificationCenter.default.post(name: .pwgStopNetworkMonitoring, object: nil)
    }
    #endif
}
