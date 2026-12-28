//
//  UploadManager+TransferInBackground.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 29/12/2025.
//  Copyright © 2025 Piwigo.org. All rights reserved.
//

import BackgroundTasks
import CoreData
import Foundation
import PwgKit
import PwgAPIKit
import PwgCacheKit

// MARK: Transfer in Background
// See https://tools.ietf.org/html/rfc7578
@UploadManagerActor
extension UploadManager {
    
    func transferInBackground(for uploadData: UploadProperties, withID uploadID: NSManagedObjectID,
                              inTaskType taskType: UploadTaskType) async throws(PwgKitError) {
        
        // Get URL of file to upload
        /// This file will be deleted once the transfer is completed successfully
        let fileURL = getUploadFileURL(for: uploadData)
        
        // Get content of file to upload
        /// https://developer.apple.com/forums/thread/115401
        var imageData = Data()
        do {
            try imageData = Data(contentsOf: fileURL, options: .alwaysMapped)
//            try imageData = NSData(contentsOf: fileURL, options: .alwaysMapped) as Data
        }
        catch let error as CocoaError { throw .fileOperationFailed(innerError: error) }
        catch { throw .otherError(innerError: error) }
        
        // Calculate number of chunks
        let fileChunks = FileChunks(fileSize: imageData.count,
                                    maxChunkSize: ServerVars.shared.customUploadChunkSize * 1000)
        let chunkSize = fileChunks.size
        let chunks = fileChunks.count
        let chunksStr = "\(chunks)"
        if chunks == 0 || uploadData.fileName.isEmpty ||
            uploadData.md5Sum.isEmpty || uploadData.category == 0 {
            throw .missingUploadParameter
        }
        
        // Prepare upload URL
        guard let uploadUrl = URL(string: ServerVars.shared.service + "/ws.php?format=json&method=\(pwgImagesUploadAsync)")
        else { preconditionFailure("!!! Invalid uploadAsync URL") }
        
        // Get credentials (not appropriate for several accounts)
        let username = ServerVars.shared.login
        let serverPath = ServerVars.shared.serverPath
        let password = KeychainUtilities.password(forService: serverPath, account: username)
        guard password.isEmpty == false
        else { throw .invalidCredentials }
        // Code below to be used when we will be able to determine if the user uses 2FA.
//        var username, password: String
//        do {
//            (username, password) = try UserProvider().getCredentialsOfUser(withID: uploadData.userURIstr, inContext: uploadBckgContext)
//        }
//        catch let error as PwgKitError { throw error }
//        catch { throw .otherError(innerError: error) }
        
        // Prepare boundary, chunk size, creation date as Piwigo string
        let boundary = MultipartFormData.boundary(from: uploadData.md5Sum)
        let creationDate = DateUtilities.string(from: uploadData.creationDate)

        // Stop preparing the transfer if called by a background task now expired
        if taskType.isBackgroundAndInactive { return }
        
        // Loop over all chunks
        /// The task of the last chunk is not resumed here, see resumeLastChunkOfUpload(): the server
        /// merges the chunks as soon as it finds them all in its buffer directory, so two
        /// requests arriving together both start merging the same series — and one of them
        /// then fails to open a chunk file which the other has already deleted.
        for chunk in 1...chunks {
            autoreleasepool {
                // Get HTTP request body
                let httpBody = getHttpBodyForChunk(chunk, ofSize: chunkSize, chunks: chunksStr,
                                                   ofData: imageData, withDate: creationDate, boundary: boundary,
                                                   for: username, password: password, uploadData: uploadData)
                
                // File name of chunk data stored into Piwigo/Uploads directory
                // This file will be deleted after a successful upload of the chunk
                let suffix = "." + chunkFormatter.string(from: NSNumber(value: chunk))!
                let fileURL = getUploadFileURL(for: uploadData, withSuffix: suffix, deleted: true)
                
                // Store chunk of image data into Piwigo/Uploads directory
                do {
                    try httpBody.write(to: fileURL, options: [.atomic])
                }
                catch let error {
                    // Disk full? —> to be managed…
                    #if DEBUG
                    debugPrint(error)
                    #endif
                    return
                }
                
                // Hold back the last chunk until the server acknowledged the others
                if chunks > 1, chunk == chunks { return }
                
                // Prepare URL Request Object
                let chunkStr = "\(chunk)"
                let request = getHttpRequestForChunk(chunkStr, ofChunks: chunksStr, with: boundary,
                                                     for: uploadUrl, uploadData: uploadData, withID: uploadID)
                
                // As soon as tasks are created, the timeout counter starts
                let task = UploadSessionManager.shared.bckgSession.uploadTask(with: request, fromFile: fileURL)
                task.taskDescription = pwgUploadBckgSessionID
                
                // Tell the system how many bytes are expected to be uploaded
                let bytesToSend = Int64(httpBody.count + (request.allHTTPHeaderFields ?? [:]).count)
                task.countOfBytesClientExpectsToSend = bytesToSend
                task.countOfBytesClientExpectsToReceive = 600
                
                // Remember the total number of bytes to upload
                if chunks == 1 {
                    // Only one chunk to upload
                    self.setCounter(withID: uploadID.uriRepresentation().lastPathComponent, chunks: chunks, totalBytes: bytesToSend)
                }
                else if chunk == 1 {
                    // Several chunks to upload
                    let totalBytes = Int64(imageData.count) + (bytesToSend - Int64(chunkSize)) * Int64(chunks)
                    self.setCounter(withID: uploadID.uriRepresentation().lastPathComponent, chunks: chunks, totalBytes: totalBytes)
                }
                
                // Resume task
                task.resume()
                self.removeChunk(chunk, fromCounterWithID: uploadID.uriRepresentation().lastPathComponent)
                UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Task \(task.taskIdentifier) resumed (\(chunk)/\(chunks))")
            }
            
            // Stop preparing the transfer if called by a background task now expired
            if taskType.isBackgroundAndInactive { break }
        }
        
        // Release memory
        imageData.removeAll()
    }
    
    func didCompleteBckgUploadTask(_ task: URLSessionTask, withError error: PwgKitError?) async {
        // Prevents the continued background task from completing in the meantime
        nberOfOutcomesBeingHandled += 1
        defer { nberOfOutcomesBeingHandled -= 1 }
        
        // Retrieve task parameters
        guard let objectURIstr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID),
              let identifier = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPimageID),
              let chunkStr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunk),
              let chunk = Int(chunkStr)
        else { preconditionFailure("••> Could not extract HTTP header fields !!!!!!") }
        let objectIDstr = URL(string: objectURIstr)?.lastPathComponent ?? objectURIstr

        // Was this task replaced by another one sending the same chunk?
        /// The file of the chunk is needed by the new task, see restartStalledTransfers().
        if (task.taskDescription ?? "").contains(pwgHTTPRestarted) { return }
        dateOfLastTransferActivity = Date.now
        
        // Do not report the error if the task was cancelled by the app
        if (task.taskDescription ?? "").contains(pwgHTTPCancelled) {
            // Delete chunk file from Piwigo/Uploads directory
            UploadManager.logger.notice("\(objectIDstr) • Cancelled background upload task \(task.taskIdentifier), chunk \(chunk)")
            deleteChunk(chunk, ofImageWith: identifier)
            return
        }
        
        // Retrieve upload request properties
        guard let objectURI = URL(string: objectURIstr),
              let uploadID = uploadBckgContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: objectURI),
              var uploadData = try? UploadProvider().getPropertiesOfUpload(withID: uploadID, inContext: self.uploadBckgContext)
        else {
            UploadManager.logger.notice("\(objectIDstr) • Failed to retrieve Core Data object from task \(task.taskIdentifier)")
            deleteChunk(chunk, ofImageWith: identifier)
            return
        }
        
        // Communication error?
        if let error {
            // The server will always refuse a file whose format it does not accept
            if case .invalidStatusCode(statusCode: 415) = error {
                uploadData.requestState = .formatError
            } else {
                uploadData.requestState = .uploadingError
            }
            uploadData.requestError = error.localizedDescription
            UploadManager.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) failed with communication error: \(error.localizedDescription)")
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            await UploadSessionsDelegate.shared.cancelTasksOfUpload(withID: objectURIstr, exceptedTaskID: task.taskIdentifier)
            // Try again when the failure is worth retrying
            /// The background session reports the outcome of a chunk outside the loop which
            /// launched it, so this failure never reaches the catch of transferOrCopyFileOfUpload()
            /// and nothing else would retry the request before the user resumes it by hand.
            await retryTransferOfUpload(withID: uploadID, inTaskType: currentTaskType)
            return
        }
        
        // Valid response?
        guard let response = task.response as? HTTPURLResponse
        else {
            uploadData.requestState = .uploadingError
            uploadData.requestError = PwgKitError.invalidResponse.localizedDescription
            UploadManager.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) failed with HTTP response error: \(PwgKitError.invalidResponse.localizedDescription)")
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            await UploadSessionsDelegate.shared.cancelTasksOfUpload(withID: objectURIstr, exceptedTaskID: task.taskIdentifier)
            // Try again when the failure is worth retrying
            await retryTransferOfUpload(withID: uploadID, inTaskType: currentTaskType)
            return
        }
        
        // Absence of HTTP error?
        guard (200...299).contains(response.statusCode)
        else {
            uploadData.requestState = .uploadingError
            uploadData.requestError = PwgKitError.invalidStatusCode(statusCode: response.statusCode).localizedDescription
            UploadManager.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) failed with HTTP response error: \(PwgKitError.invalidStatusCode(statusCode: response.statusCode).localizedDescription)")
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            await UploadSessionsDelegate.shared.cancelTasksOfUpload(withID: objectURIstr, exceptedTaskID: task.taskIdentifier)
            // Try again when the failure is worth retrying
            await retryTransferOfUpload(withID: uploadID, inTaskType: currentTaskType)
            return
        }

        // Delete chunk file uploaded successfully from Piwigo/Uploads directory
        UploadManager.logger.notice("\(objectIDstr) • Delete chunk \(chunk)")
        deleteChunk(chunk, ofImageWith: identifier)
    }
    
    func didCompleteBckgUploadTask(_ task: URLSessionTask, withData data: Data) async {
        dateOfLastTransferActivity = Date.now
        
        // Prevents the continued background task from completing in the meantime
        nberOfOutcomesBeingHandled += 1
        defer { nberOfOutcomesBeingHandled -= 1 }
        
        // Retrieve task parameters
        guard let objectURIstr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID),
              let identifier = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPimageID)
        else { preconditionFailure("••> Could not extract HTTP header fields !!!!!!") }
        let objectIDstr = URL(string: objectURIstr)?.lastPathComponent ?? objectURIstr
        
        // Retrieve upload request properties
        guard let objectURI = URL(string: objectURIstr),
              let uploadID = uploadBckgContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: objectURI),
              var uploadData = try? UploadProvider().getPropertiesOfUpload(withID: uploadID, inContext: self.uploadBckgContext)
        else {
            UploadManager.logger.notice("\(objectIDstr) • Failed to retrieve Core Data object from task \(task.taskIdentifier)")
            return
        }
        
        // Don't escaladate the issue…
        if [.uploadingError, .uploadingFail, .formatError].contains(uploadData.requestState) {
            return
        }
        
        // Check returned data
        if data.isEmpty {
            // Update upload request status
            UploadManager.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) returned an Empty JSON object")
            uploadData.requestState = .uploadingError
            uploadData.requestError = PwgKitError.emptyJSONobject.localizedDescription
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            await UploadSessionsDelegate.shared.cancelTasksOfUpload(withID: objectURIstr, exceptedTaskID: task.taskIdentifier)
            // Try again when the failure is worth retrying
            await retryTransferOfUpload(withID: uploadID, inTaskType: currentTaskType)
            return
        }
        var jsonData = data
        guard jsonData.extractingBalancedBraces() else {
            // Update upload request status
            UploadManager.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) returned the invalid JSON object")
            uploadData.requestState = .uploadingError
            uploadData.requestError = PwgKitError.invalidJSONobject.localizedDescription
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            await UploadSessionsDelegate.shared.cancelTasksOfUpload(withID: objectURIstr, exceptedTaskID: task.taskIdentifier)
            // Try again when the failure is worth retrying
            await retryTransferOfUpload(withID: uploadID, inTaskType: currentTaskType)
            return
        }
        
        // Decode the JSON.
        do {
            // Decode the JSON into codable type ImagesUploadAsyncJSON.
            let uploadJSON = try JSONDecoder().decode(ImagesUploadAsyncJSON.self, from: jsonData)
            
            // Upload completed?
            if let chunkMsg = uploadJSON.chunks, let message = chunkMsg.message {
                // Upload not completed
                // ► Get list of uploaded chunks
                let uploadedChunks = Set(message.dropFirst(18).components(separatedBy: ",").compactMap({Int($0)}))
                UploadManager.logger.notice("\(objectIDstr) • \(uploadedChunks) i.e. \(uploadedChunks.count) chunk(s) uploaded")
                
                // Select running tasks of chunks already uploaded, if any
                let uploadTasks: [URLSessionTask] = await UploadSessionManager.shared.allTasks()
                var tasksToCancel = uploadTasks.filter({ $0.taskIdentifier != task.taskIdentifier})
                    .filter({ $0.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID) == objectURIstr })
                    .filter({ uploadedChunks.contains( Int($0.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunk) ?? "") ?? -1) })
                    .filter({ $0.state == .running })
                
                // Cancel tasks of chunks already uploaded, except one so that the upload can be completed normally
                if tasksToCancel.count > 1 {
                    tasksToCancel.removeLast()
                    tasksToCancel.forEach { task in
                        UploadSessionsDelegate.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) cancelled")
                        // Remember that this task was cancelled
                        task.taskDescription = "\(pwgUploadBckgSessionID) \(pwgHTTPCancelled)"
                        task.cancel()
                    }
                }
                
                // Was it the last chunk?
                /// It is only sent once the server holds all the others, so its response should have been
                /// the image. The server may have merged the chunks while replying to another request, e.g.
                /// one cancelled above. No other response will come: the retry searches for the image with
                /// its MD5 checksum, and transfers the file again only if the server does not have it.
                if let chunksStr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunks),
                   let chunks = Int(chunksStr), chunks > 1,
                   task.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunk) == chunksStr {
                    UploadManager.logger.notice("\(objectIDstr) • Last chunk sent but image not returned by the server")
                    // Give time to the server to finish creating the image
                    /// The file would be stored twice if it was transferred again in the meantime.
                    for pause in ImageSearchPolicy.pauses(uploadedChunks: uploadedChunks, chunks: chunks) {
                        try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
                        if Task.isCancelled { break }
                        if let imageID = try? await JSONManager.shared.getIDofImage(withMD5: uploadData.md5Sum) {
                            UploadManager.logger.notice("\(objectIDstr) • Image #\(imageID) found on the server")
                            break
                        }
                    }
                    
                    // Another response may have completed the upload in the meantime
                    guard var latestData = try? UploadProvider().getPropertiesOfUpload(withID: uploadID, inContext: self.uploadBckgContext),
                          latestData.requestState == .uploading
                    else { return }
                    latestData.requestState = .uploadingError
                    latestData.requestError = PwgKitError.unexpectedData.localizedDescription
                    try? UploadProvider().updateUpload(withID: uploadID, properties: latestData, inContext: self.uploadBckgContext)
                    await retryTransferOfUpload(withID: uploadID, inTaskType: currentTaskType)
                    return
                }
                
                // Send the last chunk now that the server holds all the others
                /// It completes the series, so it is the only request which will ask the server
                /// to merge the chunks, see transferInBackground().
                if let chunksStr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunks),
                   let chunks = Int(chunksStr), chunks > 1,
                   uploadedChunks.isSuperset(of: Set(1..<chunks)) {
                    let hasLastChunkTask = uploadTasks.contains(where: {
                        $0.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID) == objectURIstr &&
                        $0.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunk) == chunksStr
                    })
                    resumeLastChunkOfUpload(withID: uploadID, uploadData: uploadData, chunks: chunks,
                                            hasTask: hasLastChunkTask)
                }
                return
            }
            
            // Upload completed
            // Cancel other tasks related to this request if any
            await UploadSessionsDelegate.shared.cancelTasksOfUpload(withID: objectURIstr, exceptedTaskID: task.taskIdentifier)
            
            // Collect image data
            guard var getInfos = uploadJSON.data, let imageId = getInfos.id,
                  imageId != Int64.zero
            else { throw PwgKitError.unexpectedData }
            
            // Get data returned by the server
            uploadData.imageId     = imageId
            uploadData.imageTitle  = getInfos.title?.utf8mb4Encoded ?? ""
            uploadData.author      = getInfos.author?.utf8mb4Encoded ?? ""
            if let privacyLevel = getInfos.privacyLevel {
                uploadData.privacyLevel = pwgPrivacy(rawValue: privacyLevel.int16Value ?? pwgPrivacy.unknown.rawValue) ?? pwgPrivacy.unknown
            }
            uploadData.comment     = getInfos.comment?.utf8mb4Encoded ?? ""
            if let tags = getInfos.tags {
                let tagIDs: String = tags.compactMap({ $0.id }).map({ $0.stringValue + ","}).reduce("", +)
                uploadData.tagIds  = String(tagIDs.dropLast(1))
            } else {
                uploadData.tagIds = ""
            }
            
            // Update upload request status
            uploadData.requestState = .uploaded
            uploadData.requestError = ""
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            await UploadManagerActor.shared.forgetRetries(ofUploadWithID: uploadID)
            
            // Finish the upload whichever task launched the transfer
            let visibleImageIDs: Set<Int64>
            if UploadVars.shared.isProcessingTaskActive {
                visibleImageIDs = await finishTransferOfUpload(withIDs: [uploadID], inTaskType: .bckgProcessingTask)
            }
            else if UploadVars.shared.isContinuedProcessingTaskActive {
                visibleImageIDs = await finishTransferOfUpload(withIDs: [uploadID], inTaskType: .bckgContinuedProcessingTask)
            }
            else {
                visibleImageIDs = await finishTransferOfUpload(withIDs: [uploadID], inTaskType: .foreground)
            }
            
            // Add uploaded image to cache and update UI if needed
            // Retrieve complete image data from the server now that the lounge is emptied.
            // The pwg.images.uploadAsync response may carry derivatives whose files are not
            // yet generated (empty/invalid thumbnail URLs), which would make the album show
            // the placeholder image instead of the thumbnail (see foreground copy path).
            if visibleImageIDs.contains(imageId) == false {
                // Pending moderation ► Not shown in the album
                // An upload is an occasion to retrieve the ID of a Community user
                try? UserProvider().updateID(getInfos.addedBy?.int16Value ?? 0,
                                             ofUserWithURIstr: uploadData.userURIstr,
                                             inContext: uploadBckgContext)
            }
            else if var imageData = try? await JSONManager.shared.getInfos(forID: imageId) {
                imageData.fixingUnknowns()
                await ImageProvider().didUploadImage(imageData, inAlbumId: uploadData.category)

                // An upload is an occasion to retrieve the ID of a Community user
                try? UserProvider().updateID(imageData.addedBy?.int16Value ?? 0,
                                             ofUserWithURIstr: uploadData.userURIstr,
                                             inContext: uploadBckgContext)
            }
            else {
                // Fall back on the data returned by the upload request
                getInfos.fixingUnknowns()
                await ImageProvider().didUploadImage(getInfos, inAlbumId: uploadData.category)

                // An upload is an occasion to retrieve the ID of a Community user
                try? UserProvider().updateID(getInfos.addedBy?.int16Value ?? 0,
                                             ofUserWithURIstr: uploadData.userURIstr,
                                             inContext: uploadBckgContext)
            }
            
            // Delete remaining uploaded file
            /// The identifier is the file key of the request (see pwgHTTPimageID).
            var imageFile = ""
            if #available(iOS 16.0, *) {
                imageFile = identifier.replacing("/", with: "-")
            } else {
                // Fallback on earlier versions
                imageFile = identifier.replacingOccurrences(of: "/", with: "-")
            }
            /// The files of the video half of a Live Photo are named after those of the photo half
            /// plus a suffix, so the photo half must spare the files of its sibling.
            let siblingFiles = uploadData.assetPart == .original ? imageFile + kLivePhotoMovieSuffix : ""
            deleteFilesInUploadsDirectory(withPrefix: imageFile, excludingPrefix: siblingFiles)
            
            // Clear bytes and chunk counter
            removeCounter(withID: objectIDstr)
        }
        catch {
            // Error type?
            if let error = error as? PwgKitError {
                UploadManager.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) returned the error \(error.localizedDescription)")
                if error.failedAuthentication {
                    uploadData.requestState = .uploadingFail
                    uploadData.requestError = error.localizedDescription
                } else {
                    uploadData.requestState = .uploadingError
                    uploadData.requestError = error.localizedDescription
                }
            } else {
                // JSON object cannot be digested, image still ready for upload
                UploadManager.logger.notice("\(objectIDstr) • Task \(task.taskIdentifier) returned a wrong JSON object!")
                uploadData.requestState = .uploadingError
                uploadData.requestError = PwgKitError.wrongJSONobject.localizedDescription
            }
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            
            // Try again when the failure is worth retrying
            /// A request which failed authentication was marked '.uploadingFail' above and is
            /// left alone by the retry.
            await retryTransferOfUpload(withID: uploadID, inTaskType: currentTaskType)
        }
    }
    
    
    // MARK: - Utilities
    fileprivate nonisolated func getHttpBodyForChunk(_ chunk: Int, ofSize chunkSize: Int, chunks chunksStr: String, ofData imageData: Data,
                                                     withDate creationDate: String, boundary: String,
                                                     for username: String, password: String,
                                                     uploadData: UploadProperties) -> Data {
        // Current chunk
        let chunkStr = "\(chunk - 1)"
        
        // Prepare HTTP request body
        var httpBody = Data()
        
        // Append credentials if not using API keys
        if (NetworkVars.shared.usesAPIkeys && username.isValidPublicKey() &&
             !NetworkVars.shared.apiKeysProhibitedMethods.contains(pwgImagesUploadAsync)) == false {
            httpBody.append(MultipartFormData.field(named: "username", value: username, using: boundary))
            httpBody.append(MultipartFormData.field(named: "password", value: password, using: boundary))
        }

        // Append parameters requested by API method
        httpBody.append(MultipartFormData.field(named: "chunk", value: chunkStr, using: boundary))
        httpBody.append(MultipartFormData.field(named: "chunks", value: chunksStr, using: boundary))
        httpBody.append(MultipartFormData.field(named: "original_sum", value: uploadData.md5Sum, using: boundary))
        httpBody.append(MultipartFormData.field(named: "category", value: "\(uploadData.category)", using: boundary))
        httpBody.append(MultipartFormData.field(named: "filename", value: uploadData.fileName, using: boundary))
        httpBody.append(MultipartFormData.field(named: "name", value: uploadData.imageTitle.encodedForServer, using: boundary))
        httpBody.append(MultipartFormData.field(named: "author", value: uploadData.author.encodedForServer, using: boundary))
        httpBody.append(MultipartFormData.field(named: "comment", value: uploadData.comment.encodedForServer, using: boundary))
        httpBody.append(MultipartFormData.field(named: "date_creation", value: creationDate, using: boundary))
        httpBody.append(MultipartFormData.field(named: "level", value: "\(NSNumber(value: uploadData.privacyLevel.rawValue))", using: boundary))
        httpBody.append(MultipartFormData.field(named: "tag_ids", value: uploadData.tagIds, using: boundary))
        
        // Chunk of data
        let chunkOfData = imageData.subdata(in: (chunk - 1)*chunkSize..<min(chunk*chunkSize, imageData.count))
        let md5Checksum = chunkOfData.MD5checksum
        httpBody.append(MultipartFormData.field(named: "chunk_sum", value: md5Checksum, using: boundary))
        httpBody.append(MultipartFormData.file(fieldName: "file",
                                               fileName: uploadData.fileName,
                                               mimeType: uploadData.mimeType,
                                               fileData: chunkOfData,
                                               using: boundary))

        httpBody.append(MultipartFormData.closing(using: boundary))
        
        return httpBody
    }
    
    fileprivate func getHttpRequestForChunk(_ chunkStr: String, ofChunks chunksStr: String, with boundary: String,
                                            for uploadUrl: URL, uploadData: UploadProperties, withID uploadID: NSManagedObjectID) -> URLRequest {
        // Prepare URL Request Object
        var request = URLRequest(url: uploadUrl)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(uploadID.uriRepresentation().absoluteString, forHTTPHeaderField: pwgHTTPuploadID)
        request.setValue(uploadData.fileName, forHTTPHeaderField: "filename")
        request.setValue(uploadData.fileKey, forHTTPHeaderField: pwgHTTPimageID)
        request.setValue(chunkStr, forHTTPHeaderField: pwgHTTPchunk)
        request.setValue(chunksStr, forHTTPHeaderField: pwgHTTPchunks)
        request.setValue(uploadData.md5Sum, forHTTPHeaderField: pwgHTTPmd5sum)
        
        // Set HTTP header when API keys are used
        request.setAPIKeyHTTPHeader(for: pwgImagesUploadAsync)
        
        return request
    }
    
    /// Resumes the task of the last chunk, which transferInBackground() held back so that the
    /// server is never asked to merge the same series of chunks twice.
    /// - hasTask tells whether the background session already has a task for the last chunk.
    fileprivate func resumeLastChunkOfUpload(withID uploadID: NSManagedObjectID,
                                             uploadData: UploadProperties, chunks: Int, hasTask: Bool) {
        // Was it already sent?
        /// The counter is the list of the chunks which are still to be sent. It is updated
        /// below without suspension, so two responses cannot both resume the last chunk.
        /// The list is unknown when iOS relaunched the app to deliver the response of a chunk.
        /// The tasks of the session then tell whether the last chunk was already sent.
        let objectIDstr = uploadID.uriRepresentation().lastPathComponent
        let chunksToSend = transferCounters.first(where: { $0.uid == objectIDstr })?.chunksToSend
        guard chunksToSend?.contains(chunks) ?? (hasTask == false)
        else { return }
        if chunksToSend == nil {
            initIfNeededCounter(withID: objectIDstr)
        }
        
        // Resume task
        guard let file = getStoredChunk(chunks, of: uploadData)
        else {
            UploadManager.logger.notice("\(objectIDstr) • Could not retrieve the file of chunk \(chunks)/\(chunks)")
            return
        }
        resumeTask(sendingChunk: chunks, of: chunks, storedIn: file, uploadData: uploadData, withID: uploadID)
        self.removeChunk(chunks, fromCounterWithID: objectIDstr)
    }
    
    /// Sends again the chunks whose transfer is stalled. iOS would do it too, but only after minutes.
    /// The server stores a chunk received twice only once, and does not create a second image when it
    /// receives the last chunk again, see FileChunks.
    func restartStalledTransfers(ofTasks tasks: [URLSessionTask]) {
        var nberOfRestarts = 0
        for task in tasks where task.state == .running {
            // Retrieve upload request properties
            guard let objectURIstr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID),
                  let objectURI = URL(string: objectURIstr),
                  let chunkStr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunk), let chunk = Int(chunkStr),
                  let chunksStr = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPchunks), let chunks = Int(chunksStr),
                  let uploadID = uploadBckgContext.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: objectURI),
                  let uploadData = try? UploadProvider().getPropertiesOfUpload(withID: uploadID, inContext: self.uploadBckgContext),
                  uploadData.requestState == .uploading,
                  let file = getStoredChunk(chunk, of: uploadData)
            else { continue }
            
            // Replace the task
            self.removeBytes(task.countOfBytesSent, fromCounterWithID: objectURI.lastPathComponent)
            task.taskDescription = "\(pwgUploadBckgSessionID) \(pwgHTTPRestarted)"
            task.cancel()
            resumeTask(sendingChunk: chunk, of: chunks, storedIn: file, uploadData: uploadData, withID: uploadID)
            nberOfRestarts += 1
        }
        UploadManager.logger.notice("No transfer activity: \(nberOfRestarts) of \(tasks.count) task(s) restarted")
    }
    
    /// Returns the body stored in the Piwigo/Uploads directory by transferInBackground()
    fileprivate func getStoredChunk(_ chunk: Int, of uploadData: UploadProperties) -> (url: URL, size: Int64)? {
        let suffix = "." + chunkFormatter.string(from: NSNumber(value: chunk))!
        let fileURL = getUploadFileURL(for: uploadData, withSuffix: suffix)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value
        else { return nil }
        return (fileURL, size)
    }
    
    fileprivate func resumeTask(sendingChunk chunk: Int, of chunks: Int, storedIn file: (url: URL, size: Int64),
                                uploadData: UploadProperties, withID uploadID: NSManagedObjectID) {
        
        // Prepare URL Request Object
        /// The boundary is derived from the checksum, i.e. it is the one adopted for the body.
        guard let uploadUrl = URL(string: ServerVars.shared.service + "/ws.php?format=json&method=\(pwgImagesUploadAsync)")
        else { preconditionFailure("!!! Invalid uploadAsync URL") }
        let boundary = MultipartFormData.boundary(from: uploadData.md5Sum)
        let request = getHttpRequestForChunk("\(chunk)", ofChunks: "\(chunks)", with: boundary,
                                             for: uploadUrl, uploadData: uploadData, withID: uploadID)
        
        // Resume task
        let task = UploadSessionManager.shared.bckgSession.uploadTask(with: request, fromFile: file.url)
        task.taskDescription = pwgUploadBckgSessionID
        task.countOfBytesClientExpectsToSend = file.size
        task.countOfBytesClientExpectsToReceive = 600
        task.resume()
        UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Task \(task.taskIdentifier) resumed (\(chunk)/\(chunks))")
    }
    
    fileprivate func deleteChunk(_ chunk: Int, ofImageWith identifier: String) {
        // For producing the chunk filename
        let numberFormatter = NumberFormatter()
        numberFormatter.numberStyle = .none
        numberFormatter.minimumIntegerDigits = 5
        
        // Delete chunk file uploaded successfully from Piwigo/Uploads directory
        var imageFile = ""
        if #available(iOS 16.0, *) {
            imageFile = identifier.replacing("/", with: "-")
        } else {
            // Fallback on earlier versions
            imageFile = identifier.replacingOccurrences(of: "/", with: "-")
        }
        let chunkFileName = imageFile + "." + numberFormatter.string(from: NSNumber(value: chunk))!
        deleteFilesInUploadsDirectory(withPrefix: chunkFileName)
    }
}
