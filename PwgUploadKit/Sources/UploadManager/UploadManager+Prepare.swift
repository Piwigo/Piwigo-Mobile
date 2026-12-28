//
//  UploadManager+Prepare.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 23/02/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import BackgroundTasks
import CoreData
import Foundation
import Photos
import PwgKit
import PwgCacheKit

@UploadManagerActor
extension UploadManager
{
    // MARK: - Prepare Image/Video    
    public func prepareUpload(withID uploadID: NSManagedObjectID,
                              inTaskType taskType: UploadTaskType) async -> Void {

        // A background task owns the requests it handles, so they are dropped from the queues of
        // the UploadManagerActor which resumeUploads() filled with every pending request. Without
        // this, the actor later hands over requests already uploaded by the task.
        /// The request remains in the persistent store, which is the source of truth: an
        /// interrupted task leaves it 'waiting' and it is queued again on the next resume.
        if taskType.isBackground {
            await UploadManagerActor.shared.removeUploads(withIDs: [uploadID])
        }

        // Retrieve upload request properties
        guard var uploadData = try? UploadProvider().getPropertiesOfUpload(withID: uploadID, inContext: self.uploadBckgContext)
        else {
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Could not retrieve upload request for preparation!")
            // In foreground, process next upload if any
            if taskType.isForeground {
                await UploadManagerActor.shared.processNextUpload()
            }
            return
        }
        
        // Check upload status (should never happen)
        guard uploadData.requestState == .waiting
        else {
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Upload in wrong state '\(uploadData.stateLabel)' before preparation")
            // In foreground, process next upload if any
            if taskType.isForeground {
                if uploadData.requestState == .prepared {
                    await UploadManagerActor.shared.addUploadsToTransfer(withIDs: [uploadID])
                }
                else if uploadData.requestState == .uploaded {
                    await UploadManagerActor.shared.addUploadsToFinish(withIDs: [uploadID])
                }
                await UploadManagerActor.shared.processNextUpload()
            }
            return
        }
        
        // Update upload status
        uploadData.requestState = .preparing
        uploadData.requestError = ""
        UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Preparing the file…")
        try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
        
        // Add category ID to list of recently used albums
        let userInfo = ["categoryId": uploadData.category]
        NotificationCenter.default.post(name: .pwgAddRecentAlbum, object: nil, userInfo: userInfo)
        
        // Update progress bar
        let fileKey = uploadData.fileKey
        DispatchQueue.main.async {
            let uploadInfo: [String : Any] = ["fileKey" : fileKey,
                                              "progressFraction" : 0.0]
            NotificationCenter.default.post(name: .pwgUploadProgress, object: nil, userInfo: uploadInfo)
        }
        
        // Determine from where the file comes from:
        /// => Photo Library: use PHAsset local identifier
        /// => UIPasteborad: use identifier of type "pwgClipboard-yyyyMMdd-HHmmssSSSS-typ-#", see kClipboardPrefix
        /// => ShareExtension: use identifier of type "pwgShared-yyyyMMdd-HHmmssSSSS-typ-#", see kSharedPrefix
        /// => Intent: use identifier of type "pwgIntent-yyyyMMdd-HHmmssSSSS-typ-#", see kIntentPrefix
        /// where "typ" is the type of the file to upload (see kImageSuffix, kMovieSuffix )
        /// and "#" is the index of the file
        do {
            if uploadData.localIdentifier.hasPrefix(kIntentPrefix) {
                // Case of an image submitted by the shortcut
                try await prepareImageFromFile(withPrefix: kIntentPrefix, for: &uploadData)
            }
            else if uploadData.localIdentifier.hasPrefix(kClipboardPrefix) {
                // Case of an image retrieved from the pasteboard
                try await prepareImageFromFile(withPrefix: kClipboardPrefix, for: &uploadData)
            }
            else if uploadData.localIdentifier.hasPrefix(kSharedPrefix) {
                // Case of an image retrieved from the pasteboard
                try await prepareImageFromFile(withPrefix: kSharedPrefix, for: &uploadData)
            }
            else {
                // Case of an image from the local Photo Library
                try await prepareAssetInPhotoLibrary(for: &uploadData, withID: uploadID, inTaskType: taskType)
            }
            
            // Preparation completed
            uploadData.requestState = .prepared
            uploadData.requestError = ""
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            
            // Launch transfer if called by active background task
            if taskType.isBackgroundAndActive {
                await transferOrCopyFileOfUpload(withID: uploadID, inTaskType: taskType)
            }
            else { // Add upload to transfer queue
                await UploadManagerActor.shared.addUploadsToTransfer(withIDs: [uploadID])
            }
        }
        catch let error {
            switch error {
            case .unacceptedImageFormat, .unacceptedVideoFormat, .unacceptedAudioFormat, .unacceptedDataFormat:
                uploadData.requestState = .formatError
                uploadData.requestError = error.localizedDescription
            
            case .cannotStripPrivateMetadata, .videoEncodingError,
                 .photoError, .photoResourceError:
                /// Photos failures are transient (an iCloud download which did not complete,
                /// a resource temporarily unavailable), so the request is worth retrying.
                uploadData.requestState = .preparingError
                uploadData.requestError = error.localizedDescription
            
            case .otherError(let innerError) where innerError is CancellationError:
                /// The background task expired while the file was being prepared: retry later.
                uploadData.requestState = .preparingError
                uploadData.requestError = error.localizedDescription
            
            case .missingAsset, .otherError:
                fallthrough
            
            default:
                uploadData.requestState = .preparingFail
                uploadData.requestError = error.localizedDescription
            }
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Preparation failed with \(String(describing: error)) —> state '\(String(describing: uploadData.requestState))'")
            try? UploadProvider().updateUpload(withID: uploadID, properties: uploadData, inContext: self.uploadBckgContext)
            
            // Moderate uploaded images if this request was the last one of the series
            await endSeriesOfUploadsIfNeeded()
        }
        
        // In foreground, process next upload if any
        if taskType.isForeground {
            await UploadManagerActor.shared.processNextUpload()
        }
    }
    
    fileprivate func prepareImageFromFile(withPrefix prefix: String, for uploadData: inout UploadProperties) async throws(PwgKitError)
    {
        // Get prefixed files in the Uploads directory
        var files = [URL]()
        do {
            files = try FileManager.default.contentsOfDirectory(at: DataDirectories.appUploadsDirectory,
                                                                includingPropertiesForKeys: nil,
                                                                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
            files.removeAll(where: { $0.lastPathComponent.hasPrefix(prefix) == false })
        }
        catch {
            throw .missingAsset
        }
        
        // Get file URL from identifier
        // NB: Media files are stored under their exact identifier + "-original" suffix (no extension), so match the name exactly.
        guard let fileURL = files.first(where: { $0.lastPathComponent == uploadData.localIdentifier + kOriginalSuffix })
        else {
            // File not available… deleted?
            throw .missingAsset
        }
        
        // Get file extension from file name already stored in upload data
        let fileExt = URL(fileURLWithPath: uploadData.fileName).pathExtension.lowercased()
        
        // Launch preparation job if file format accepted by Piwigo server
        if uploadData.localIdentifier.contains(kImageSuffix) {
            // Set file type
            uploadData.fileType = pwgImageFileType.image.rawValue
            
            // Adopt the extension matching the content of the file
            uploadData.fileName = ImageFileExtension.correctedName(uploadData.fileName, forFileAt: fileURL)
            let fileExt = URL(fileURLWithPath: uploadData.fileName).pathExtension.lowercased()
            
            // Chek that the image format is accepted by the Piwigo server
            if ServerVars.shared.serverFileTypes.contains(fileExt) {
                // Launch preparation job
                try await prepareImage(atURL: fileURL, for: &uploadData)
                return
            }
            
            // Try to convert image if JPEG format is accepted by Piwigo server
            if ServerVars.shared.serverFileTypes.contains("jpg"),
               acceptedImageExtensions.contains(fileExt) {
                // Try conversion to JPEG
                try await convertImage(atURL: fileURL, for: &uploadData)
                return
            }
            
            // Image file format cannot be accepted by the Piwigo server
            throw .unacceptedImageFormat
        }
        else if uploadData.localIdentifier.contains(kMovieSuffix) {
            // Set file type
            uploadData.fileType = pwgImageFileType.video.rawValue
            
            // Chek that the video format is accepted by the Piwigo server
            if ServerVars.shared.serverFileTypes.contains(fileExt) {
                // Launch preparation job
                try await prepareVideo(atURL: fileURL, for: &uploadData)
                return
            }
            
            // Convert video if MP4 format is accepted by Piwigo server
            if ServerVars.shared.serverFileTypes.contains("mp4"),
               acceptedMovieExtensions.contains(fileExt) {
                // Try conversion to MP4
                try await convertVideo(atURL: fileURL, for: &uploadData)
                return
            }
            
            // Video file format cannot be accepted by the Piwigo server
            throw .unacceptedVideoFormat
        }
        else if uploadData.localIdentifier.contains(kPdfSuffix) {
            // Set file type
            uploadData.fileType = pwgImageFileType.pdf.rawValue

            // Check that the PDF format is accepted by the Piwigo server
            if ServerVars.shared.serverFileTypes.contains("pdf") {
                // Upload the PDF file as is (image modifications do not apply)
                uploadData.creationDate = (fileURL.creationDate ?? DateUtilities.unknownDate).timeIntervalSinceReferenceDate

                // Rename file according to user's demand from date/time/counter/etc.
                renamedFile(for: &uploadData)

                // Get MD5 checksum and MIME type, update counter
                try setMD5sumAndMIMEtype(using: &uploadData, forFileAtURL: fileURL)
                return
            }

            // PDF file format cannot be accepted by the Piwigo server
            throw .unacceptedDataFormat
        }
        else if uploadData.localIdentifier.contains(kEpsSuffix) {
            // Set file type
            uploadData.fileType = pwgImageFileType.image.rawValue
            
            // Check that the EPS format is accepted by the Piwigo server
            if ServerVars.shared.serverFileTypes.contains("eps") {
                // Upload the EPS file as is (image modifications do not apply)
                uploadData.creationDate = (fileURL.creationDate ?? DateUtilities.unknownDate).timeIntervalSinceReferenceDate

                // Rename file according to user's demand from date/time/counter/etc.
                renamedFile(for: &uploadData)

                // Get MD5 checksum and MIME type, update counter
                try setMD5sumAndMIMEtype(using: &uploadData, forFileAtURL: fileURL)
                return
            }
            
            // EPS file format cannot be accepted by the Piwigo server
            throw .unacceptedDataFormat
        }
        else if uploadData.localIdentifier.contains(kGifSuffix) {
            // Set file type
            uploadData.fileType = pwgImageFileType.image.rawValue
            
            // Check that the GIF format is accepted by the Piwigo server
            if ServerVars.shared.serverFileTypes.contains("gif") {
                // Upload the GIF file as is: only the full resolution file carries the
                // animation (see Image.isGIF), which any re-encoding would flatten,
                // so image modifications do not apply.
                uploadData.creationDate = (fileURL.creationDate ?? DateUtilities.unknownDate).timeIntervalSinceReferenceDate

                // Rename file according to user's demand from date/time/counter/etc.
                renamedFile(for: &uploadData)

                // Get MD5 checksum and MIME type, update counter
                try setMD5sumAndMIMEtype(using: &uploadData, forFileAtURL: fileURL)
                return
            }
            
            // Try to convert image if JPEG format is accepted by Piwigo server
            /// The animation is lost, but the first frame is better than nothing.
            if ServerVars.shared.serverFileTypes.contains("jpg") {
                // Try conversion to JPEG
                try await convertImage(atURL: fileURL, for: &uploadData)
                return
            }
            
            // GIF file format cannot be accepted by the Piwigo server
            throw .unacceptedImageFormat
        }
        else {
            // Unknown type
            throw .unacceptedDataFormat
        }
    }
    
    /// NB: Photos still hands over the AVAsset of a video through a completion handler as of
    /// iOS 26.2, which retrieveVideo(from:with:) bridges into an awaited job.
    fileprivate func prepareAssetInPhotoLibrary(for uploadData: inout UploadProperties,
                                                withID uploadID: NSManagedObjectID,
                                                inTaskType taskType: UploadTaskType) async throws(PwgKitError)
    {
        // Retrieve image asset
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [uploadData.localIdentifier], options: nil)
        guard assets.count > 0, let originalAsset = assets.firstObject
        else { throw .missingAsset }
        
        // Get URL of image file to be stored into Piwigo/Uploads directory
        // and deletes temporary image file if exists (incomplete previous attempt?)
        let fileURL = getUploadFileURL(for: uploadData, withSuffix: kOriginalSuffix, deleted: true)
        
        // Case of the video half of a Live Photo
        /// A Live Photo is an image asset, so this is decided before the media type is considered.
        if uploadData.assetPart == .pairedVideo {
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Preparing the video half of a Live Photo")

            // Create file from the paired video resource and get filename
            let filename = try await writePairedVideoFromAsset(originalAsset, toFile: fileURL)

            // Update upload request
            uploadData.fileType = pwgImageFileType.video.rawValue
            uploadData.fileName = filename

            // Launch preparation job according to file format
            let fileExt = (URL(fileURLWithPath: filename).pathExtension).lowercased()

            // Check that the video format is accepted by the Piwigo server
            /// NB: The paired video is a QuickTime movie, which most servers do not accept,
            /// so it is usually converted to MP4 below.
            if ServerVars.shared.serverFileTypes.contains(fileExt) {
                // Launch preparation job
                try await prepareVideo(atURL: fileURL, for: &uploadData)
                return
            }

            // Convert video if MP4 format is accepted by Piwigo server
            if ServerVars.shared.serverFileTypes.contains("mp4"),
               acceptedMovieExtensions.contains(fileExt) {
                // Try conversion to MP4
                try await convertVideo(atURL: fileURL, for: &uploadData)
                return
            }

            // Video file format cannot be accepted by the Piwigo server
            UploadManager.logger.notice("\(uploadID.uriRepresentation().lastPathComponent) • Video format '\(fileExt)' not accepted by the server")
            throw PwgKitError.unacceptedVideoFormat
        }

        // Preparation method depends on media type
        switch originalAsset.mediaType {
        case .image:
            // Create file from asset and get filename
            /// Photos may store an edited photo in another format while keeping the name of the original file.
            var filename = try await writePhotoFromAsset(originalAsset, toFile: fileURL)
            filename = ImageFileExtension.correctedName(filename, forFileAt: fileURL)
            
            // Update upload request
            uploadData.fileType = pwgImageFileType.image.rawValue
            uploadData.fileName = filename
            
            // Launch preparation job according to file format
            let fileExt = (URL(fileURLWithPath: filename).pathExtension).lowercased()
            
            // Chek that the image format is accepted by the Piwigo server
            if ServerVars.shared.serverFileTypes.contains(fileExt) {
                // Launch preparation job
                try await prepareImage(atURL: fileURL, for: &uploadData)
                return
            }
            
            // Convert image if JPEG format is accepted by Piwigo server
            if ServerVars.shared.serverFileTypes.contains("jpg"),
               acceptedImageExtensions.contains(fileExt) {
                // Try conversion to JPEG
                try await convertImage(atURL: fileURL, for: &uploadData)
                return
            }
            
            // Image file format cannot be accepted by the Piwigo server
            throw PwgKitError.unacceptedImageFormat
            
        case .video:
            // Get filename from asset
            let filename = getVideoFileName(from: originalAsset)
            
            // Update upload request
            uploadData.fileType = pwgImageFileType.video.rawValue
            uploadData.fileName = filename
            
            // Launch preparation job according to file format
            let fileExt = (URL(fileURLWithPath: filename).pathExtension).lowercased()
            
            // File name of final video data to be stored into Piwigo/Uploads directory
            let outputURL = getUploadFileURL(for: uploadData)
            
            // Chek that the video format is accepted by the Piwigo server
            /// Both jobs below are awaited, so that a background task remains alive until the
            /// video is prepared, and report their outcome like any other preparation job.
            if ServerVars.shared.serverFileTypes.contains(fileExt) {
                // Launch preparation job
                try await prepareVideo(ofAsset: originalAsset, atURL: outputURL, for: &uploadData, withID: uploadID, inTaskType: taskType)
                return
            }
            
            // Convert video if MP4 format is accepted by Piwigo server
            if ServerVars.shared.serverFileTypes.contains("mp4"),
               acceptedMovieExtensions.contains(fileExt) {
                // Try conversion to MP4
                try await convertVideo(ofAsset: originalAsset, atURL: outputURL, for: &uploadData, withID: uploadID, inTaskType: taskType)
                return
            }
            
            // Video file format cannot be accepted by the Piwigo server
            throw PwgKitError.unacceptedVideoFormat
            
        case .audio:
            // Update state of upload: Not managed by Piwigo iOS yet…
            throw .unacceptedAudioFormat
            
        case .unknown:
            fallthrough
        default:
            throw .unacceptedDataFormat
        }
    }
    
    
    // MARK: - Utilities
    // Returns the original filename or a name based on a date
    func getFilename(fromName originalFilename: String, ofAsset originalAsset: PHAsset) -> String {
        // Piwigo supports the standard UTF-8 (4 bytes) since version 17, only the 3-byte UTF-8 before
        var filename = originalFilename.encodedForServer
        
        // Snapchat creates filenames containning ":" characters,
        // which prevents the app from storing the converted file
        if #available(iOS 16.0, *) {
            filename = filename.replacing(":", with: "")
        } else {
            // Fallback on earlier versions
            filename = filename.replacingOccurrences(of: ":", with: "")
        }
        
        // If filename is empty, create one from the current date
        if filename.isEmpty {
            // No filename => Build filename from creation date
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyyMMdd-HHmmssSSSS"
            if let creation = originalAsset.creationDate {
                filename = dateFormatter.string(from: creation)
            } else {
                filename = dateFormatter.string(from: Date())
            }
            
            // Filename extension required by Piwigo so that it knows how to deal with it
            if originalAsset.mediaType == .image {
                // Adopt JPEG photo format by default, will be rechecked
                filename = URL(fileURLWithPath: filename).appendingPathExtension("jpg").lastPathComponent
            } else if originalAsset.mediaType == .video {
                // Videos are exported in MP4 format
                filename = URL(fileURLWithPath: filename).appendingPathExtension("mp4").lastPathComponent
            } else if originalAsset.mediaType == .audio {
                // Arbitrary extension, not managed yet
                filename = URL(fileURLWithPath: filename).appendingPathExtension("m4a").lastPathComponent
            }
        }
        
        return filename
    }
    
    // Rename file according to user's demand from date/time/counter/etc.
    func renamedFile(for uploadData: inout UploadProperties) {
        // Anything to do?
        var fileName = uploadData.fileName
        if uploadData.fileNamePrefixEncodedActions.isEmpty,
           uploadData.fileNameReplaceEncodedActions.isEmpty,
           uploadData.fileNameSuffixEncodedActions.isEmpty,
           FileExtCase(rawValue: uploadData.fileNameExtensionCase) == .keep {
            // Piwigo supports the standard UTF-8 (4 bytes) since version 17, only the 3-byte UTF-8 before
            uploadData.fileName = fileName.encodedForServer
            return
        }
        
        // Get album current counter value
        var currentCounter = UploadVars.shared.categoryCounterInit
        if var albumData = AlbumProvider().getProperties(ofAlbumWithID: uploadData.category,
                                                         ofUserWithURI: uploadData.userURIstr,
                                                         inContext: uploadBckgContext) {
            currentCounter = albumData.currentCounter
            
            // Increment album counter
            albumData.currentCounter += 1
            
            // Update album in cache
            try? AlbumProvider().updateAlbum(withProperties: albumData, inContext: uploadBckgContext)
        }
        
        // Rename the file
        let prefixActions = uploadData.fileNamePrefixEncodedActions.actions
        let replaceActions = uploadData.fileNameReplaceEncodedActions.actions
        let suffixActions = uploadData.fileNameSuffixEncodedActions.actions
        let caseOfExtension = FileExtCase(rawValue: uploadData.fileNameExtensionCase) ?? .keep
        let creationDate = Date(timeIntervalSinceReferenceDate: uploadData.creationDate)
        fileName.renameFile(prefixActions: prefixActions,
                            replaceActions: replaceActions,
                            suffixActions: suffixActions,
                            caseOfExtension: caseOfExtension,
                            albumID: uploadData.category,
                            date: creationDate,
                            counter: currentCounter)
        
        // Piwigo supports the standard UTF-8 (4 bytes) since version 17, only the 3-byte UTF-8 before
        uploadData.fileName = fileName.encodedForServer
    }
    
    /// - Rename Upload file if needed
    /// - Get MD5 checksum and MIME type
    /// - Correct the extension of the file name if it does not match the content of an image file
    /// -> return updated upload properties w/ or w/o error
    func setMD5sumAndMIMEtype(using uploadData: inout UploadProperties,
                              forFileAtURL originalFileURL: URL) throws(PwgKitError)
    {
        // File name of image data to be stored into Piwigo/Uploads directory
        let fileURL = getUploadFileURL(for: uploadData)
        
        // Should we rename the file to adopt the Upload Manager convention?
        if originalFileURL != fileURL {
            // Deletes temporary Upload file if it exists (incomplete previous attempt?)
            try? FileManager.default.removeItem(at: fileURL)

            // Adopts Upload filename convention (e.g. removes "-original" suffix or copies original file)
            do {
                if originalFileURL.deletingLastPathComponent() == DataDirectories.appUploadsDirectory {
                    try FileManager.default.moveItem(at: originalFileURL, to: fileURL)
                } else {
                    try FileManager.default.copyItem(at: originalFileURL, to: fileURL)
                }
            }
            catch let error as CocoaError {
                // Update upload request state
                throw .fileOperationFailed(innerError: error)
            }
            catch {
                throw .otherError(innerError: error)
            }
        }
        
        // Set file creation date as the photo creation date
        let creationDate = NSDate(timeIntervalSinceReferenceDate: uploadData.creationDate)
        let attrs = [FileAttributeKey.creationDate     : creationDate,
                     FileAttributeKey.modificationDate : creationDate]
        try? FileManager.default.setAttributes(attrs, ofItemAtPath: fileURL.path)
        
        // Determine MD5 checksum of image file to upload
        uploadData.md5Sum = try fileURL.MD5checksum()
        
        // Adopt the extension matching the content of the file
        /// The MIME type is deduced from the extension, so it cannot be used to check it.
        let fileName = ImageFileExtension.correctedName(uploadData.fileName, forFileAt: fileURL)
        if fileName != uploadData.fileName {
            UploadManager.logger.notice("File \(uploadData.fileName) renamed \(fileName) to match its content")
            uploadData.fileName = fileName
        }
        
        // Get MIME type from file extension
        let fileExt = (URL(fileURLWithPath: uploadData.fileName).pathExtension).lowercased()
        if let mimeType = UTType(filenameExtension: fileExt)?.preferredMIMEType {
            uploadData.mimeType = mimeType
        }
        else if ["eps", "epsf", "epsi"].contains(fileExt) {
            // iOS does not reliably expose a preferred MIME type for EPS —> use the PostScript one
            uploadData.mimeType = "application/postscript"
        }
        else {
            throw .missingAsset
        }

        UploadManager.logger.notice("Upload file ready: \(uploadData.fileName) — \(fileURL.fileSize) bytes, MIME \(uploadData.mimeType)")
    }
}
