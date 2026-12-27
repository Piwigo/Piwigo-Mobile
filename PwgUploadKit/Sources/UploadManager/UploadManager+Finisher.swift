//
//  UploadManager+Finisher.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 01/06/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import BackgroundTasks
import CoreData
import Photos
import PwgKit
import PwgAPIKit
import PwgCacheKit

@UploadManagerActor
extension UploadManager {
    
    // MARK: - Tasks Executed after Uploading
    /// Returns the IDs of the uploaded images which may be shown in their album,
    /// i.e. not those of a Community user which are pending moderation.
    /// These images are added to the cache when addingImagesToCache is true, which is required
    /// when the caller does not do it, i.e. when the requests are finished after a relaunch of
    /// the app or at the start of a background task instead of when their transfer completes.
    @discardableResult
    func finishTransferOfUpload(withIDs uploadIDs: [NSManagedObjectID],
                                inTaskType taskType: UploadTaskType,
                                addingImagesToCache: Bool = false) async -> Set<Int64> {
        
        // Retrieve upload request properties
        var uploadDataArray: [NSManagedObjectID : UploadProperties] = [:]
        for uploadID in uploadIDs {
            guard let uploadData = try? UploadProvider().getPropertiesOfUpload(withID: uploadID,
                                                                               inContext: self.uploadBckgContext)
            else {
                UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Could not retrieve upload request for finsihing!")
                continue
            }
            // Check upload status (should never happen)
            guard uploadData.requestState == .uploaded
            else { continue }
            uploadDataArray[uploadID] = uploadData
        }
        if uploadDataArray.isEmpty {
            // Should we process a next upload?
            if taskType.isForeground {
                await UploadManagerActor.shared.processNextUpload()
            }
            return []
        }
        
        // Update upload status
        uploadDataArray.forEach { (uploadID,_) in
            guard var uploadData = uploadDataArray[uploadID] else { return }
            uploadData.requestState = .finishing
            uploadData.requestError = ""
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • The transfer is now being finalised…")
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData,
                                               inContext: self.uploadBckgContext)
        }
        
        // Uploaded with pwg.images.uploadAsync -> Empty lounge
        let (visibleImageIDs, moderatedImageIDs) = await emptyLounge(for: Array(uploadDataArray.values))
        
        // Update upload status
        /// Images of a Community user still to be submitted to the moderator remain in the finished state,
        /// as well as those whose lounge will be emptied at the end of the series. Those validated at
        /// once are submitted too, so that the administrators are informed of all uploaded images.
        uploadDataArray.forEach { (uploadID,_) in
            guard var uploadData = uploadDataArray[uploadID] else { return }
            uploadData.requestState = moderatedImageIDs.contains(uploadData.imageId) ? .moderated : .finished
            uploadData.requestError = ""
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData,
                                               inContext: self.uploadBckgContext)
        }
        
        // Update number of uploads to complete, badge and default album view button
        self.updateNberOfUploadsToComplete()
        
        // Show the uploaded images in their album if needed
        /// Performed before processing the next upload, which may take a while.
        if addingImagesToCache {
            await addImagesToCache(of: uploadDataArray.values.filter({ visibleImageIDs.contains($0.imageId) }))
        }
        
        // Moderate uploaded images if this upload was the last one of the series
        await endSeriesOfUploadsIfNeeded()
        
        // No more image to transfer?
        if UploadVars.shared.nberOfUploadsToComplete == 0 {
            // Suggest to delete uploaded images if needed
            if UploadVars.shared.isApplicationActive {
                suggestToDeleteUploadedImages(withPendingUploads: 0)
            }
        }
        
        // In foreground, process next upload if any
        if taskType.isForeground {
            await UploadManagerActor.shared.processNextUpload()
        }
        
        return visibleImageIDs
    }
    
    
    // MARK: - Add Uploaded Images to Cache
    /// Adds to the cache the images whose upload was finished without the data returned by
    /// pwg.images.uploadAsync, so that they are shown in their album without refreshing it.
    fileprivate func addImagesToCache(of uploadDataArray: [UploadProperties]) async {
        for uploadData in uploadDataArray {
            do {
                // Retrieve complete image data from the server now that the lounge is emptied
                var imageData = try await JSONManager.shared.getInfos(forID: uploadData.imageId)
                imageData.fixingUnknowns()
                await ImageProvider().didUploadImage(imageData, inAlbumId: uploadData.category)
                
                // An upload is an occasion to retrieve the ID of a Community user
                try? UserProvider().updateID(imageData.addedBy?.int16Value ?? 0,
                                             ofUserWithURIstr: uploadData.userURIstr,
                                             inContext: self.uploadBckgContext)
            }
            catch {
                // The image will be shown once the album is refreshed
                UploadManager.logger.notice("Image #\(uploadData.imageId) • Could not be added to the cache: \(error.localizedDescription)")
            }
        }
    }
    
    
    // MARK: - Empty Lounge
    /**
     Since Piwigo server 12.0, uploaded images are gathered in a lounge
     and one must trigger manually their addition to the database.
     If not, they will be visible after some delay (12 minutes).
     
     The images uploaded by an admin are shown at once. Those uploaded by a Community user are
     only shown once the state returned by the moderation of the first image of the series
     uploaded to the album shows that the user has high trust in that album. When it shows that
     the images are pending moderation, the lounge of the remaining images is emptied and the
     moderator informed at the end of the series, see endSeriesOfUploadsIfNeeded().
     
     Returns the IDs of the images which may be shown in their album,
     and of those which were submitted to the moderator.
     */
    fileprivate func emptyLounge(for uploadDataArray: [UploadProperties]) async
        -> (visible: Set<Int64>, moderated: Set<Int64>)
    {
        var visibleImageIDs = Set<Int64>(), moderatedImageIDs = Set<Int64>()
        
        // Loop over albums
        let albumIds = Set(uploadDataArray.map({ $0.category }))
        for albumId in albumIds {
            
            // Get uploads concerning that album
            let uploadDataArrayForAlbum = uploadDataArray.filter({ $0.category == albumId })
            guard let userURIstr = uploadDataArrayForAlbum.first?.userURIstr,
                  var userData = try? UserProvider().getPropertiesOfUser(withURIstr: userURIstr,
                                                                         inContext: self.uploadBckgContext)
            else { continue }
            let imageIds = uploadDataArrayForAlbum.map({ $0.imageId })
            
            // Images uploaded by a Community user are moderated
            let isCommunityUser = userData.isCommunityUser
            let album = AlbumOfUser(userURIstr: userURIstr, albumId: albumId)
            
            // Images pending moderation?
            /// The lounge will be emptied and the moderator informed at the end of the series,
            /// which saves a request per uploaded image.
            if isCommunityUser, moderationOfAlbums[album] == .pending {
                continue
            }
            
            // Empty lounge
            let nbImages: Int64?
            do {
                try await checkSession(ofUser: &userData)
                nbImages = try await JSONManager.shared.processImages(withIds: imageIds, inCategory: albumId)
            }
            catch {
                // The server will add the images to the album after some delay
                UploadManager.logger.notice("Album #\(albumId) • Could not empty the lounge: \(error.localizedDescription)")
                if isCommunityUser == false {
                    visibleImageIDs.formUnion(imageIds)
                }
                continue
            }
            
            // Are the images validated at once?
            if isCommunityUser == false {
                // Images uploaded by an admin are shown at once
                visibleImageIDs.formUnion(imageIds)
            }
            else if await trustIsKnown(inAlbum: album), moderationOfAlbums[album] == .pending {
                // Low trust learned while the lounge was being emptied
                // ► The images will be submitted at the end of the series
                continue
            }
            else if moderationOfAlbums[album] == .validated {
                // High trust ► Shown at once, the administrators will be informed at the end of the series
                visibleImageIDs.formUnion(imageIds)
                shownImagesToSubmit[album, default: []].formUnion(imageIds)
            }
            else {
                // Submit the images to the moderator to learn the trust of the user in that album
                guard let pendingIDs = await submitImagesToLearnTrust(withIDs: imageIds, inAlbum: album)
                else {
                    // The next image uploaded to that album will be submitted
                    UploadManager.logger.notice("Album #\(albumId) • Could not submit uploaded images to the moderator")
                    continue
                }
                /// The images validated at once are not listed by the server.
                moderatedImageIDs.formUnion(imageIds)
                visibleImageIDs.formUnion(Set(imageIds).subtracting(pendingIDs))
                
                // The images are counted only if they were all validated
                if pendingIDs.isDisjoint(with: imageIds) == false { continue }
            }
            
            // Update the number of images of the album
            /// The images are not counted one by one while they are uploaded, because the server
            /// gathers them in a lounge and only adds them to the album now. Its own count is
            /// therefore adopted as a whole, and a server which does not return one leaves the
            /// uploaded images to be counted.
            /// That count includes the images pending moderation, whoever uploaded them, which are not
            /// shown in the album. So the images of a Community user are counted, and the number of
            /// images visible to that user is retrieved at the end of the series.
            updateNberOfImages(isCommunityUser ? nil : nbImages, orAdding: imageIds.count, inAlbum: album)
        }
        return (visibleImageIDs, moderatedImageIDs)
    }
    
    /// Waits for the reply of the submission in progress, if any, and returns true
    /// when the trust of the user in that album is known.
    fileprivate func trustIsKnown(inAlbum album: AlbumOfUser) async -> Bool {
        while moderationOfAlbums[album] == nil, let submission = submissionsLearningTrust[album] {
            _ = await submission.value
        }
        return moderationOfAlbums[album] != nil
    }
    
    /// Submits images to the moderator and learns the trust of the user in that album.
    /// Returns the IDs of the images pending moderation, or nil if the submission failed.
    /// The trust is stored by the task itself, i.e. before the uploads awaiting it are resumed.
    fileprivate func submitImagesToLearnTrust(withIDs imageIds: [Int64], inAlbum album: AlbumOfUser) async -> Set<Int64>? {
        let imageIDs = imageIds.map({ String($0) }).joined(separator: ",")
        let submission = Task { @UploadManagerActor () -> Set<Int64>? in
            defer { self.submissionsLearningTrust[album] = nil }
            guard let pendingIDs = try? await JSONManager.shared.moderateImages(withIds: imageIDs,
                                                                                inCategory: album.albumId)
            else { return nil }
            
            // High trust ► The next images uploaded to that album will be shown at once
            // Low trust ► The next images uploaded to that album will be moderated
            self.moderationOfAlbums[album] = pendingIDs.isDisjoint(with: imageIds) ? .validated : .pending
            return pendingIDs
        }
        submissionsLearningTrust[album] = submission
        return await submission.value
    }
    
    /// Adopts the number of images returned by the server,
    /// or counts the uploaded images when the server did not return it.
    fileprivate func updateNberOfImages(_ nbImages: Int64?, orAdding nberOfUploads: Int, inAlbum album: AlbumOfUser) {
        if let nbImages {
            try? AlbumProvider().updateAlbums(withNberOfImages: nbImages, ofAlbumWithID: album.albumId,
                                              belongingToUser: album.userURIstr,
                                              inContext: self.uploadBckgContext)
        } else {
            try? AlbumProvider().updateAlbums(addingImages: Int64(nberOfUploads), toAlbumWithID: album.albumId,
                                              belongingToUser: album.userURIstr,
                                              inContext: self.uploadBckgContext)
        }
    }
    
    
    // MARK: - End of Series
    /// Submits the images uploaded by a Community user to the moderator once the series is over.
    /// To be called whenever a request may have been the last one of the series, i.e. when it is
    /// completed, copied, failed or deleted, and when uploads are resumed so that the images which
    /// could not be submitted earlier are not forgotten.
    func endSeriesOfUploadsIfNeeded() async {
        // Wait until fix completed
        guard ServerVars.shared.fixUserIsAPIKeyV412 == false else { return }
        
        // Is the series over?
        guard isSeriesOfUploadsCompleted else { return }
        
        // Already submitting images?
        /// Images uploaded in the meantime will be submitted afterwards.
        if isEndingSeries {
            shouldEndSeriesAgain = true
            return
        }
        isEndingSeries = true
        defer { isEndingSeries = false }
        
        // Moderate uploaded images if needed
        repeat {
            shouldEndSeriesAgain = false
            do {
                try await moderateUploadedImagesIfNeeded()
            }
            catch {
                // The images will be submitted at the end of the next series or when resuming uploads
                UploadManager.logger.notice("Could not submit uploaded images to the moderator: \(error.localizedDescription)")
            }
        } while shouldEndSeriesAgain && isSeriesOfUploadsCompleted
        
        // The moderation of the next series will be learned again
        /// unless it already started while the images were being submitted.
        if isSeriesOfUploadsCompleted {
            moderationOfAlbums.removeAll()
        }
    }
    
    
    // MARK: - Moderate Images Uploaded by Community User
    fileprivate func moderateUploadedImagesIfNeeded() async throws(PwgKitError) -> Void
    {
        // Are there uploaded images to moderate?
        // Considers only uploads to the server to which the user is logged in
        let (finishedID, _) = UploadProvider().getIDsOfCompletedUploads(onlyInStates: [.finished],
                                                                        inContext: self.uploadBckgContext)
        if finishedID.isEmpty { return }
        
        // Get user properties
        guard let firstUploadID = finishedID.first,
              let firstUploadData = try? UploadProvider().getPropertiesOfUpload(withID: firstUploadID,
                                                                                inContext: self.uploadBckgContext)
        else {
            // Should never happen
            // ► The moderator will be informed later
            return
        }
        
        // Community user?
        var userData = try UserProvider().getPropertiesOfUser(withURIstr: firstUploadData.userURIstr,
                                                              inContext: self.uploadBckgContext)
        if userData.isCommunityUser == false { return }
        
        // Check session
        try await checkSession(ofUser: &userData)
        
        // Get properties of upload requests
        var allUploadData: [(NSManagedObjectID, UploadProperties)] = []
        finishedID.forEach { uploadID in
            if let uploadData = try? UploadProvider().getPropertiesOfUpload(withID: uploadID,
                                                                            inContext: self.uploadBckgContext) {
                allUploadData.append((uploadID, uploadData))
            }
        }
        if allUploadData.isEmpty { return }
        
        // Determine list of categories
        let categories: Set<Int32> = Set(allUploadData.compactMap { $1.category })
        if categories.isEmpty { return }
        
        // Moderate images by category
        for categoryId in categories {
            // Extract list of images to moderate in that category
            let categoryUploadData = allUploadData.filter({$1.category == categoryId})
            let imageIDs = String(categoryUploadData.map({ "\($1.imageId)," }).reduce("", +).dropLast())
            
            // Were some of these images already shown in the album?
            let album = AlbumOfUser(userURIstr: userData.URIstr, albumId: categoryId)
            let shownImageIDs = shownImagesToSubmit[album] ?? []
            let hiddenUploadData = categoryUploadData.map({ $1 }).filter({ shownImageIDs.contains($0.imageId) == false })
            
            // Empty the lounge of the images uploaded to albums in which the user has low trust
            /// The lounge of the images already shown was emptied when they were uploaded.
            /// Images already added to the album are ignored by the server.
            if hiddenUploadData.isEmpty == false {
                do {
                    try await JSONManager.shared.processImages(withIds: hiddenUploadData.map({ $0.imageId }),
                                                               inCategory: categoryId)
                }
                catch {
                    // The server will add the images to the album after some delay
                    UploadManager.logger.notice("Album #\(categoryId) • Could not empty the lounge: \(error.localizedDescription)")
                }
            }
            
            // Moderate updated images
            /// The images validated at once are not listed by the server.
            let pendingIDs: Set<Int64>
            do {
                pendingIDs = try await JSONManager.shared.moderateImages(withIds: imageIDs, inCategory: categoryId)
            }
            catch {
                // The images uploaded to the other albums should be submitted nevertheless
                UploadManager.logger.notice("Album #\(categoryId) • Could not submit uploaded images to the moderator: \(error.localizedDescription)")
                continue
            }
            
            // Update upload requests
            categoryUploadData.forEach { (uploadID, uploadData) in
                var newUploadData = uploadData
                newUploadData.requestState = .moderated
                newUploadData.requestError = ""
                try? UploadProvider().updateUpload(withID: uploadID, properties: newUploadData,
                                                   inContext: self.uploadBckgContext)
            }
            
            // The images already shown are now submitted
            /// Other images may have been uploaded to that album in the meantime.
            shownImagesToSubmit[album]?.subtract(categoryUploadData.map({ $1.imageId }))
            if shownImagesToSubmit[album]?.isEmpty == true {
                shownImagesToSubmit[album] = nil
            }
            
            // Show the images validated at once in their album, if not already done
            /// These images were kept hidden until now because the trust of the user in that album
            /// was unknown, e.g. because the lounge could not be emptied or because the submission
            /// of the first image failed.
            let validatedUploadData = hiddenUploadData.filter({ pendingIDs.contains($0.imageId) == false })
            await addImagesToCache(of: validatedUploadData)
            
            // Update the number of images of the album if some of them are shown
            if pendingIDs.isSuperset(of: categoryUploadData.map({ $1.imageId })) { continue }
            /// The number of images returned when emptying the lounge includes those pending
            /// moderation, whereas this one only includes the images visible to the user.
            let paging = try? await JSONManager.shared.getImages(ofAlbumWithId: categoryId, withQuery: "",
                                                                 sort: .idAscending, fromPage: 0, perPage: 1).0
            updateNberOfImages(paging?.totalCount?.int64Value, orAdding: validatedUploadData.count, inAlbum: album)
        }
    }
}


// MARK: - Moderation of Albums
/// Album of a user to which images were uploaded during the current series
struct AlbumOfUser: Hashable {
    let userURIstr: String
    let albumId: Int32
}

/// Moderation applied to the images uploaded by a Community user to an album
enum CommunityModeration {
    case validated      /* High trust: the images are validated at once */
    case pending        /* Low trust: the images are pending moderation */
}
