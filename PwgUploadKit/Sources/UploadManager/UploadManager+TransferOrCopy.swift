//
//  UploadManager+TransferOrCopy.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 21/05/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import BackgroundTasks
import CoreData
import PwgKit
import PwgAPIKit
import PwgCacheKit

@UploadManagerActor
extension UploadManager {
    
    // MARK: - Transfer or Copy Image/Video
    public func transferOrCopyFileOfUpload(withID uploadID: NSManagedObjectID,
                                           inTaskType taskType: UploadTaskType) async {

        // A background task owns the requests it handles, see prepareUpload()
        if taskType.isBackground {
            await UploadManagerActor.shared.removeUploads(withIDs: [uploadID])
        }

        // Retrieve upload request properties
        guard var uploadData = try? UploadProvider().getPropertiesOfUpload(withID: uploadID, inContext: self.uploadBckgContext)
        else {
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Could not retrieve upload request for transfer/copy!")
            // Should we process a next upload?
            if taskType.isForeground {
                await UploadManagerActor.shared.processNextUpload()
            }
            return
        }
        
        // Check upload status (should never happen)
        guard uploadData.requestState == .prepared
        else {
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Upload in wrong state '\(uploadData.stateLabel)' before transfer/copy")
            // In foreground, process next upload if any
            if taskType.isForeground {
                if uploadData.requestState == .uploaded {
                    await UploadManagerActor.shared.addUploadsToFinish(withIDs: [uploadID])
                }
                await UploadManagerActor.shared.processNextUpload()
            }
            return
        }
        
        // Is this image already stored on the Piwigo server?
        do {
            // Check that the MD5 checksum and user are known
            guard uploadData.md5Sum.isEmpty == false
            else { throw PwgKitError.missingAsset }
            
            // Check session
            var userData = try UserProvider().getPropertiesOfUser(withURIstr: uploadData.userURIstr,
                                                                  inContext: self.uploadBckgContext)
            try await checkSession(ofUser: &userData)
            
            // Update state of upload request
            uploadData.requestState = .uploading
            uploadData.requestError = ""
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            
            // Check whether an image with that MD5 checksum exists on the server
            if let imageID = try await JSONManager.shared.getIDofImage(withMD5: uploadData.md5Sum) {
                // Already stored on the Piwigo server ► Copy to Album
                UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Start copying file…")
                try await copyImageWithID(imageID, for: uploadData, withID: uploadID)
                
                // Copy completed
                uploadData.imageId = imageID
                uploadData.requestState = .moderated
                uploadData.requestError = ""
                try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
                await UploadManagerActor.shared.forgetRetries(ofUploadWithID: uploadID)
                
                // Update number of uploads to complete, badge and default album view button
                self.updateNberOfUploadsToComplete()
            }
            else {
                // Upload new image to the Piwigo server
                UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • File transfer starting…")
                try await transferInBackground(for: uploadData, withID: uploadID, inTaskType: taskType)
            }
        }
        catch let error as PwgKitError {
            switch error {
            case .emptyUsername:
                uploadData.requestState = .uploadingError
                uploadData.requestError = error.localizedDescription
                
            case .authenticationFailed, .invalidCredentials,
                 .invalidStatusCode(statusCode: 401),
                 .invalidStatusCode(statusCode: 403):
                /// The server refused the session, which happens when it was closed on its side
                /// or invalidated by another login. Logging in again usually restores it, so the
                /// request is worth retrying instead of being failed for good.
                uploadData.requestState = .uploadingError
                uploadData.requestError = error.localizedDescription
                
            case .invalidStatusCode(let statusCode) where (500...599).contains(statusCode):
                /// The server failed to answer this request, e.g. a PHP error while a chunk was
                /// being stored. Such failures are transient: retryTransferOfUpload() transfers the
                /// request again, up to the cap of grantRetry(), and the requests which complete
                /// during the same run prove the server recovers.
                uploadData.requestState = .uploadingError
                uploadData.requestError = error.localizedDescription
                
            case .decodingFailed, .invalidJSONobject, .emptyJSONobject, .invalidResponse:
                /// The server answered with something which is not the expected JSON, e.g. a PHP
                /// warning or a fatal error page emitted before the payload. The request itself is
                /// sound — the very same one usually succeeds on the next attempt — so it is worth
                /// retrying instead of being failed for good. A server which answers badly for good
                /// exhausts the retries and the request is then presented to the user as failed.
                uploadData.requestState = .uploadingError
                uploadData.requestError = error.localizedDescription
                
            case _ where error.connectionFailed:
                /// The connection was lost before the server could answer. The file is ready and was
                /// not refused, so the request is retried and, should the network remain unavailable,
                /// left in a state which allows the user to resume it.
                uploadData.requestState = .uploadingError
                uploadData.requestError = error.localizedDescription
                
            case .missingAsset, .missingUploadData, .fileOperationFailed,
                 .missingUploadParameter, .wrongServerURL:
                fallthrough
            default:
                uploadData.requestState = .uploadingFail
                uploadData.requestError = error.localizedDescription
            }
            /// The state is logged by its name: 'Uploading… Error' labels both the state which
            /// is retried and the one which is not.
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Transfer/copy failed with \(String(describing: error)) —> state '\(String(describing: uploadData.requestState))'")
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            
            // Try again when the failure is worth retrying
            if uploadData.requestState == .uploadingError,
               await retryTransferOfUpload(withID: uploadID, inTaskType: taskType) {
                return
            }
        }
        catch {
            uploadData.requestState = .uploadingFail
            uploadData.requestError = PwgKitError.otherError(innerError: error).localizedDescription
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Transfer/copy failed with \(String(describing: error)) —> state '\(String(describing: uploadData.requestState))'")
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
        }
        
        // Moderate uploaded images if this request was the last one of the series,
        // i.e. if the image was copied or if the transfer failed
        await endSeriesOfUploadsIfNeeded()
        
        // In foreground, process next upload if any
        if taskType.isForeground {
            await UploadManagerActor.shared.processNextUpload()
        }
    }
    
    /// Re-attempts the transfer of a request which failed in a way worth retrying — a 5xx, a
    /// session refused, an answer which is not the expected JSON.
    ///
    /// The queue is driven differently in the foreground and inside a background task, and
    /// neither re-queues a request which failed: it waits for the next launch of the app or of
    /// a background task, or for the user to resume it by hand. The retry is therefore performed
    /// here, where the failure is known, after a pause which grows with the number of attempts
    /// so that a server under pressure is given time to recover.
    ///
    /// Returns false when the request exhausted its retries, leaving it in its error state for
    /// the user to resume, and true when the transfer was attempted again.
    ///
    /// Requests which are not in the '.uploadingError' state are left alone, so that the callers
    /// which report a failure without knowing whether it is worth retrying — the background
    /// session delegate — may call this unconditionally.
    @discardableResult
    func retryTransferOfUpload(withID uploadID: NSManagedObjectID,
                               inTaskType taskType: UploadTaskType) async -> Bool {
        // Did the request exhaust its retries?
        /// The series is not over while a request is waiting for its retry.
        nberOfTransfersAwaitingRetry += 1
        guard let nberOfRetries = await UploadManagerActor.shared.grantRetry(toUploadWithID: uploadID)
        else {
            nberOfTransfersAwaitingRetry -= 1
            await endSeriesOfUploadsIfNeeded()
            return false
        }
        
        // Let the server recover before trying again
        try? await Task.sleep(nanoseconds: UInt64(nberOfRetries) * 2_000_000_000)
        nberOfTransfersAwaitingRetry -= 1
        guard Task.isCancelled == false
        else {
            await endSeriesOfUploadsIfNeeded()
            return false
        }
        
        // Re-arm the request, unless something else changed its state in the meantime
        guard var uploadData = try? UploadProvider().getPropertiesOfUpload(withID: uploadID,
                                                                           inContext: self.uploadBckgContext),
              uploadData.requestState == .uploadingError
        else {
            await endSeriesOfUploadsIfNeeded()
            return false
        }
        uploadData.requestState = .prepared
        uploadData.requestError = ""
        try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
        UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Retrying the transfer (attempt \(nberOfRetries + 1))")
        
        // Transfer it again the way the current task does
        if taskType.isBackgroundAndActive {
            await transferOrCopyFileOfUpload(withID: uploadID, inTaskType: taskType)
        }
        else {
            await UploadManagerActor.shared.addUploadsToTransfer(withIDs: [uploadID])
            await UploadManagerActor.shared.processNextUpload()
        }
        return true
    }
    
    /// The type of task which drives the queue at this moment.
    /// The background session reports the outcome of its chunks outside the loops which launched
    /// them, so its delegate has no task type at hand and derives it from the tasks in progress.
    var currentTaskType: UploadTaskType {
        if UploadVars.shared.isContinuedProcessingTaskActive { return .bckgContinuedProcessingTask }
        if UploadVars.shared.isProcessingTaskActive { return .bckgProcessingTask }
        return .foreground
    }
    
    /// Associates an image stored on the server to the destination album of an upload request.
    fileprivate func associateImage(withID imageID: Int64, for properties: UploadProperties) async throws(PwgKitError)
    {
        let userData = try UserProvider().getPropertiesOfUser(withURIstr: properties.userURIstr,
                                                              inContext: DataController.shared.newTaskContext())
        if userData.canSetCategory {
            // Associate image on behalf of an administrator (since Piwigo 14)
            try await JSONManager.shared.setCategory(properties.category, forImageIDs: [imageID], withAction: .associate)
        }
        else {
            // Associate image before Piwigo 14 or on behalf of a Community user
            try await JSONManager.shared.associateImage(withID: imageID, toAlbumWithID: properties.category)
        }
    }
    
    /// Associates to the destination album an image which is stored on the server but not visible
    /// to the user, because it is pending moderation or because of its privacy level.
    /// The server returns the ID of such an image when searching for its MD5 checksum, but answers
    /// that it does not exist when its data are requested. The albums to which it belongs are
    /// therefore unknown, but associating it again to the same album is harmless.
    /// The image is neither added to the cache nor counted because it is not shown in the album.
    fileprivate func associateHiddenImage(withID imageID: Int64, for properties: UploadProperties,
                                          withID uploadID: NSManagedObjectID) async throws(PwgKitError)
    {
        UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Image #\(imageID) already on the server but not visible to the user")
        do {
            try await associateImage(withID: imageID, for: properties)
        }
        catch {
            /// Community users may only edit the images which they uploaded, and generic users those
            /// uploaded during the current session. Retrying or logging in again would not help.
            throw error.accessDenied ? .imageNotAccessible : error
        }
        
        // Update UploadQueue cell and button shown in root album (or default album)
        await MainActor.run {
            let uploadInfo: [String : Any] = ["fileKey" : properties.fileKey,
                                              "progressFraction" : 1.0]
            NotificationCenter.default.post(name: .pwgUploadProgress, object: nil, userInfo: uploadInfo)
        }
    }
    
    func copyImageWithID(_ imageID: Int64, for properties: UploadProperties,
                         withID uploadID: NSManagedObjectID) async throws(PwgKitError)
    {
        // Update UploadQueue cell and button shown in root album (or default album)
        await MainActor.run {
            let uploadInfo: [String : Any] = ["fileKey" : properties.fileKey,
                                              "progressFraction" : 0.33]
            NotificationCenter.default.post(name: .pwgUploadProgress, object: nil, userInfo: uploadInfo)
        }
        
        // Retrieve complete image data from server
        var imageData: ImageGetInfo
        do {
            imageData = try await JSONManager.shared.getInfos(forID: imageID)
        }
        catch {
            // The image exists but is hidden, e.g. because it is pending moderation?
            guard error.objectNotFound else { throw error }
            try await associateHiddenImage(withID: imageID, for: properties, withID: uploadID)
            return
        }
        
        // Should we associate the image to the album?
        let categoryIds = Set( (imageData.categories ?? []).compactMap({ $0.id }) )
        let shouldAssociate = categoryIds.contains(properties.category) == false
        
        // Update UploadQueue cell and button shown in root album (or default album)
        await MainActor.run {
            let uploadInfo: [String : Any] = ["fileKey" : properties.fileKey,
                                              "progressFraction" : 0.67]
            NotificationCenter.default.post(name: .pwgUploadProgress, object: nil, userInfo: uploadInfo)
        }
        
        // Associate the image to the album if needed
        if shouldAssociate {
            try await associateImage(withID: imageID, for: properties)
            
            // Retrieve image data from server and update cache
            let pwgData = try await JSONManager.shared.getInfos(forID: imageID)
            
            // Update image data in cache
            // The provided sort option will not change the rankManual/rankRandom values.
            try? await ImageProvider().importImages([pwgData], inAlbum: properties.category, sort: .albumDefault)
            ImageProvider.didAddImages()
            
            // Update displayed albums which are concerned
            try? AlbumProvider().updateAlbums(addingImages: 1, toAlbumWithID: properties.category,
                                              belongingToUser: properties.userURIstr,
                                              inContext: self.uploadBckgContext)
        }
        else {
            // Already in the album, e.g. because the server stored the file but its response was lost
            /// The image may not be in cache yet. It would then not be shown in the album, and would be
            /// forgotten when selecting all images. Importing it again is harmless.
            imageData.fixingUnknowns()
            await ImageProvider().didUploadImage(imageData, inAlbumId: properties.category)
        }
        
        // Update UploadQueue cell and button shown in root album (or default album)
        await MainActor.run {
            let uploadInfo: [String : Any] = ["fileKey" : properties.fileKey,
                                              "progressFraction" : 1.0]
            NotificationCenter.default.post(name: .pwgUploadProgress, object: nil, userInfo: uploadInfo)
        }
    }
}
