//
//  UploadManager.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 22/05/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//
// See https://academy.realm.io/posts/gwendolyn-weston-ios-background-networking/

import os
import Foundation
import CoreData
import PwgKit
import PwgCacheKit

@UploadManagerActor
public final class UploadManager {
    
    // Logs networking activities
    /// sudo log collect --device --start '2025-01-11 15:00:00' --output piwigo.logarchive
    nonisolated static let logger = PwgLogger(subsystem: "org.piwigo.uploadKit", category: String(describing: UploadManager.self))
    
    // Singleton
    public static let shared = UploadManager()
        
    // Extensions of image files which can be converted
    let acceptedImageExtensions: [String] = {
        return acceptedImageTypes.flatMap({$0.tags[.filenameExtension] ?? []})
    }()
    
    // Extensions of movie files which can be converted
    let acceptedMovieExtensions: [String] = {
        return acceptedMovieTypes.flatMap({$0.tags[.filenameExtension] ?? []})
    }()
    
    // Upload counters kept in memory during upload
    // for updating progress bars and managing tasks
    var transferCounters = [TransferCounter]()

    // Guards against presenting the system Photo Library deletion prompt more than
    // once at a time: the deletion flow is asynchronous and waits for the user to
    // confirm, while the upload requests marking the assets as deletable are only
    // removed once it completes (see deleteAssets(associatedToUploads:_:)).
    var isDeletingAssets = false
    
    // Moderation applied to the images uploaded by a Community user to an album during the
    // current series of uploads. The trust of the user may differ from album to album and is
    // only known once an image is uploaded: community.images.uploadCompleted then returns the
    // images pending moderation (low trust), and does not list those validated at once (high
    // trust). It is called for the first image uploaded to the album (see emptyLounge(for:)).
    var moderationOfAlbums = [AlbumOfUser : CommunityModeration]()
    
    // Submissions in progress whose reply will tell the trust of the user in the album.
    // Several images are uploaded at once: the others wait for that reply instead of being submitted
    // too, which would send one email per image to the administrators (see emptyLounge(for:)).
    var submissionsLearningTrust = [AlbumOfUser : Task<Set<Int64>?, Never>]()
    
    // Images uploaded by a Community user with high trust which are already shown in their album
    // but not yet submitted. They are submitted at the end of the series so that the administrators
    // are informed of all uploaded images, see endSeriesOfUploadsIfNeeded().
    var shownImagesToSubmit = [AlbumOfUser : Set<Int64>]()
    
    // Number of failed transfers which are about to be retried automatically.
    // The current series of uploads is not over while there are some.
    var nberOfTransfersAwaitingRetry = 0
    
    // Number of outcomes of URLSession tasks being handled, e.g. a completed transfer whose image
    // is being added to the cache. The continued background task waits for them before completing.
    var nberOfOutcomesBeingHandled = 0
    
    // Date at which bytes were sent or a response received for the last time, whatever the upload.
    // The continued background task restarts the transfers when none of them progresses.
    var dateOfLastTransferActivity = Date.distantPast
    
    /// Tells that the uploads which failed will be retried before the end of the continued background task,
    /// i.e. that they remain to be completed
    var willRetryFailedUploads = false
    
    // Prevents the images uploaded during a series from being submitted twice to the moderator:
    // several requests may complete or fail while the submission is in progress.
    var isEndingSeries = false
    var shouldEndSeriesAgain = false
    
    private init() {
        // Disable auto-upload option
        NotificationCenter.default.addObserver(forName: Notification.Name.pwgDisableAutoUpload, object: nil, queue: nil) { [weak self] _ in
            Task(priority: .utility) { @UploadManagerActor in
                await self?.disableAutoUpload(inBckgTask: false)
            }
        }
        
        // Delete the upload requests of albums deleted on the Piwigo server, e.g. from the web UI
        /// The album IDs are extracted here so that the Notification does not cross the actor boundary.
        NotificationCenter.default.addObserver(forName: Notification.Name.pwgAlbumsDeletedOnServer, object: nil, queue: nil) { [weak self] notification in
            guard let albumIDs = notification.userInfo?["albumIds"] as? [Int32]
            else { return }
            Task(priority: .utility) { @UploadManagerActor in
                await self?.deleteUploads(ofAlbumsDeletedOnServerWithIDs: albumIDs)
            }
        }
    }
    
    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    
    
    // MARK: - CoreData Context
    public lazy var uploadBckgContext: NSManagedObjectContext = {
        return DataController.shared.newTaskContext()
    }()
    
    
    // MARK: - CoreData Utilities
    public func importUploads(from uploadRequest: [UploadProperties]) async throws -> [NSManagedObjectID] {
        // Create upload requests
        let uploadIDs = try await UploadProvider().importUploads(from: uploadRequest, inContext: uploadBckgContext)
        
        // Store number, update badge and default album view button (even in Low Power mode)
        self.updateNberOfUploadsToComplete()
        
        return uploadIDs
    }
    
    // Number of upload requests prepared to being prepared
    var nberOfUploadsInPreparation: Int {
        let states: [pwgUploadState] = [.prepared, .preparing]
        let (inPreparation, _) = UploadProvider().getIDsOfPendingUploads(onlyInStates: states, inContext: self.uploadBckgContext)
        return inPreparation.count
    }
    
    // Number of uploads in transfer
    var nberOfUploadsInTransfer: Int {
        let states: [pwgUploadState] = [.uploading, .uploaded]
        let (inTransfer, _) = UploadProvider().getIDsOfPendingUploads(onlyInStates: states, inContext: self.uploadBckgContext)
        return inTransfer.count
    }
    
    /// Is there no upload request left which will progress without the intervention of the user?
    /// The requests which failed remain pending until the user retries or deletes them, and
    /// should therefore not prevent the current series of uploads from ending.
    var isSeriesOfUploadsCompleted: Bool {
        if nberOfTransfersAwaitingRetry > 0 { return false }
        let states: [pwgUploadState] = [.waiting, .preparing, .prepared, .uploading, .uploaded, .finishing]
        let (inProgress, _) = UploadProvider().getIDsOfPendingUploads(onlyInStates: states, inContext: self.uploadBckgContext)
        return inProgress.isEmpty
    }
    
    /// Number of pending upload requests
    public func updateNberOfUploadsToComplete() {
        // Get number of uploads to complete
        UploadVars.shared.nberOfUploadsToComplete = UploadProvider().getCountOfPendingUploads(inContext: self.uploadBckgContext)
        
        // Store number, update badge and default album view button
        DispatchQueue.main.async {
            // Update app badge and button of root album (or default album)
            let uploadInfo: [String : Any] = ["nberOfUploadsToComplete" : UploadVars.shared.nberOfUploadsToComplete]
            NotificationCenter.default.post(name: .pwgUpdateNberOfUploadsToComplete, object: nil, userInfo: uploadInfo)
        }
    }
}
