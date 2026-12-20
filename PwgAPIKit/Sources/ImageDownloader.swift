//
//  ImageDownloader.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 24/12/2025.
//  Copyright © 2025 Piwigo.org. All rights reserved.
//

import os
import Foundation
import ImageIO
import PwgKit

/// What the server answered for a downloaded file, to check the file before it is stored
struct DownloadedFileInfo: Sendable {
    let statusCode: Int?
    let contentType: String?
    /// Length announced by the server, if any
    let expectedBytes: Int64
}

public actor ImageDownloader {
    
    // Logs networking activities
    /// sudo log collect --device --start '2023-04-07 15:00:00' --output piwigo.logarchive
    static let logger = PwgLogger(subsystem: "org.piwigo.apiKit", category: String(describing: ImageDownloader.self))
    
    // Singleton
    public static let shared = ImageDownloader()
    
    // Accepted image, video and PDF types
    let acceptedTypes: String = {
        // Image types
        var mimeTypes = acceptedImageTypes.compactMap {$0.tags[.mimeType]}.flatMap({$0})

        // Add movie and PDF types for full-resolution downloads
        mimeTypes += acceptedMovieTypes.compactMap {$0.tags[.mimeType]}.flatMap({$0})
        mimeTypes.append("application/pdf")

        // Add text types for handling Piwigo errors and redirects
        mimeTypes += ["text/plain", "text/html"]
        return mimeTypes.joined(separator: ", ")
    }()
    // Maximum number of simultaneous downloads
    let maxConcurrentDownloads = 4
    // Maximum number of times a download is launched again after a network failure
    let maxRetries = 2
    // Network failures after which a download is launched again
    let transientErrors: Set<URLError.Code> = [.timedOut, .networkConnectionLost, .notConnectedToInternet,
                                               .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed]
    // Enqueued and running downloads
    var downloads: [URL : ImageDownload] = [ : ]
    
    
    // MARK: - Create, Launch Downloads
    // Return image in cache or download it
    /// The requester identifies the view asking for the image: when it asks again for the same
    /// image while the download is still pending, its handlers replace the ones it provided
    /// before instead of being added to them, see ImageDownload.addHandlers().
    public func getImage(withID imageID: Int64?, ofSize imageSize: pwgImageSize, type: pwgImageType,
                         atURL imageURL: URL?, fromServer serverID: String?, fileSize: Int64 = NSURLSessionTransferSizeUnknown,
                         isPrefetch: Bool = false, requestedBy requester: ObjectIdentifier? = nil,
                         progress: ((Float) -> Void)? = nil,
                         completion: @escaping @Sendable (URL) -> Void,
                         failure: @escaping (PwgKitError) -> Void) {
        // Check arguments
        guard let imageID, imageID != 0,
              let imageURL, imageURL.isFileURL == false,
              let serverID, serverID.isEmpty == false
        else {
            failure(.failedToPrepareDownload)
            return
        }
        
//        #if DEBUG
//        ImageDownloader.logger.notice("Get image \(imageID) of size \(imageSize.name)")
//        #endif
        
        // Determine URL of image in cache
        let cacheDir = DataDirectories.cacheDirectory.appendingPathComponent(serverID)
        let fileURL = cacheDir.appendingPathComponent(imageSize.path)
            .appendingPathComponent(String(imageID))
        
        // Do we already have this image or video in cache?
        let cachedFileSize = fileURL.fileSize
        if cachedFileSize > 0 {
            // We do have an image in cache, but is this the image or expected video?
            var isExpectedFile = true
            if imageSize == .fullRes {
                let diff = abs((Double(cachedFileSize) - Double(fileSize)) / Double(fileSize))
//                debugPrint("••> Image \(fileURL.lastPathComponent): \((diff * 1000).rounded(.awayFromZero)/10)%) retrieved from cache.")
                isExpectedFile = diff < 0.1     // i.e. 10%
            }
            if isExpectedFile {
//                #if DEBUG
//                ImageDownloader.logger.notice("Return cached image \(fileURL.lastPathComponent) downloaded from \(imageURL)")
//                #endif
                // The file may have just been stored in cache by a download whose task
                // did not complete yet. Its handlers must then be called, not discarded.
                if let download = downloads[imageURL],
                   download.task?.state != .running, download.task?.state != .suspended {
                    if isPrefetch == false {
                        download.addHandlers(requestedBy: requester, progress: progress,
                                             completion: completion, failure: failure)
                    }
                    completeDownload(download, for: imageURL)
                }
                else if isPrefetch == false {
                    complete(with: completion, fileURL: fileURL)
                }
                return
            }
        }
        
        // Already existing download instance?
        let runningDownloads: Int = downloads.values.filter({ $0.task?.state == .running }).count
        if let download = downloads[imageURL]
        {
            // Add the handlers of this view so that it also gets the callbacks
            if isPrefetch == false {
                download.addHandlers(requestedBy: requester, progress: progress,
                                     completion: completion, failure: failure)
                #if DEBUG
                ImageDownloader.logger.notice("Add handlers to download of \(fileURL.lastPathComponent) (\(download.requesterCount) requester(s))")
                #endif
            }
            
            // Already existing task?
            if let task = download.task {
                switch task.state {
                case .running:
                    progress?(download.progress)
                    return

                case .suspended:
                    guard runningDownloads < maxConcurrentDownloads
                    else { return }
                    
                    #if DEBUG
                    ImageDownloader.logger.notice("Resume suspended download of \(fileURL.lastPathComponent) (\(runningDownloads)/\(self.maxConcurrentDownloads) running, \(self.downloads.count - runningDownloads) waiting)")
                    #endif
                    download.isCancelled = false
                    task.resume()
                    return
                
                case .completed:
                    // The task did complete but the file is not in cache yet (checked above)
                    // ► the delegate will store it and call the handlers of all views
                    #if DEBUG
                    ImageDownloader.logger.notice("Wait for the completion of the download of \(fileURL.lastPathComponent)")
                    #endif
                    return

                default:
                    guard runningDownloads < maxConcurrentDownloads
                    else { return }
                    
                    // Resume download task w/ data if possible
                    if let resumeData = download.resumeData {
                        #if DEBUG
                        ImageDownloader.logger.notice("Resume download of \(fileURL.lastPathComponent) (\(runningDownloads)/\(self.maxConcurrentDownloads) running, \(self.downloads.count - runningDownloads) waiting)")
                        #endif
                        download.isCancelled = false
                        download.task = dataSession.downloadTask(withResumeData: resumeData)
                        download.task?.resume()
                        return
                    }
                    
                    // Resume download w/o data if possible
                    download.isCancelled = false
                    if runningDownloads < maxConcurrentDownloads {
                        launchDownload(download)
                    }
                    return
                }
            }
            
            // No download task
            download.isCancelled = false
            if runningDownloads < maxConcurrentDownloads {
                launchDownload(download)
            }
            return
        }
        
        // Create a new download instance
        let download = ImageDownload(type: type, atURL: imageURL, fileSize: fileSize, toCacheAt: fileURL,
                                     requestedBy: requester,
                                     progress: progress, completion: completion, failure: failure)
        downloads[imageURL] = download
        
        // Launch image download if possible
        if runningDownloads < maxConcurrentDownloads {
            launchDownload(download)
        }
    }
    
    private func launchDownload(_ download: ImageDownload) {
        // Check provided image URL
        guard let imageURL = download.imageURL
        else { preconditionFailure("Image URL not provided before download")}
        
        // Create the download request
        var request = URLRequest(url: imageURL)
        request.addValue(acceptedTypes, forHTTPHeaderField: "Accept")
        request.addValue("utf-8", forHTTPHeaderField: "Accept-Charset")
        
        // Create and resume download task
        download.task = dataSession.downloadTask(with: request)
        download.task?.taskDescription = imageURL.absoluteString
        download.task?.countOfBytesClientExpectsToSend = Int64((request.allHTTPHeaderFields ?? [:]).count)
        download.task?.countOfBytesClientExpectsToReceive = download.fileSize
        download.task?.resume()
        
        // Keep download instance in memory
        #if DEBUG
        let runningDownloads: Int = downloads.values.filter({ $0.task?.state == .running }).count
        ImageDownloader.logger.notice("Task #\(download.task?.taskIdentifier ?? -1) created to download image #\(download.fileURL.lastPathComponent) (\(runningDownloads)/\(self.maxConcurrentDownloads) running, \(self.downloads.count - runningDownloads) waiting)")
        #endif
    }
    
    
    /// A download of this image is enqueued or running
    public func isDownloading(atURL imageURL: URL) -> Bool {
        return downloads[imageURL] != nil
    }
    
    
    // MARK: - Pause, Cancel Downloads
    public func pauseDownload(atURL imageURL: URL) {
        // Retrieve download instance
        guard let download = downloads[imageURL]
        else { return }
        
        // Cancel the download request
        guard let task = download.task
        else { return }
        switch task.state {
        case .running, .suspended:
            task.cancel { data in
                if let data {
                    #if DEBUG
                    ImageDownloader.logger.notice("Pause download of \(download.fileURL.lastPathComponent) with resume data")
                    #endif
                    download.resumeData = data
                    download.isCancelled = true
                } else {
                    #if DEBUG
                    ImageDownloader.logger.notice("Cancel download of \(download.fileURL.lastPathComponent) without resume data")
                    #endif
                    download.task?.cancel()
                    download.task = nil
                    download.isCancelled = true
                }
            }
        case .canceling:
            break
        case .completed:
            download.task = nil
        default:
            return
        }
    }
    
    public func cancelDownload(atURL imageURL: URL) {
        // Retrieve download instance
        guard let download = downloads[imageURL]
        else { return }
        
        // Cancel the download request
        #if DEBUG
        let runningDownloads: Int = downloads.values.filter({ $0.task?.state == .running }).count
        ImageDownloader.logger.notice("Cancel download of \(download.fileURL.lastPathComponent) (\(runningDownloads)/\(self.maxConcurrentDownloads) running, \(self.downloads.count - runningDownloads) waiting)")
        #endif
        download.isCancelled = true
        
        if let task = download.task {
            switch task.state {
            case .running, .suspended, .canceling:
                task.cancel()
                download.task = nil
            default:
                downloads.removeValue(forKey: imageURL)
            }
        } else {
            downloads.removeValue(forKey: imageURL)
       }
    }
    
    public func cancelAll() {
        // Cancel every active network task.
        downloads.values.forEach {
            $0.isCancelled = true
            $0.task?.cancel()
        }
        downloads.removeAll()
    }
    
    
    // MARK: - Accessors called from PwgSessionDelegate
    func download(for imageURL: URL) -> ImageDownload? {
        return downloads[imageURL]
    }
    
    func updateProgress(_ progress: Float, for imageURL: URL) {
        guard let download = downloads[imageURL]
        else { return }
        download.progress = progress
        download.progressHandlers.forEach { $0(progress) }
    }
    
    func storeAndComplete(tempFile: URL, for imageURL: URL, info: DownloadedFileInfo) {
        guard let download = downloads[imageURL],
              let fileURL = download.fileURL
        else {
            #if DEBUG
            ImageDownloader.logger.error("DOWNLOAD LOST: no download instance when storing the file of \(imageURL.absoluteString): temporary file deleted")
            #endif
            try? FileManager.default.removeItem(at: tempFile)
            return
        }
        // A truncated or invalid file must not replace the one in cache: it would be shown, or served again, as it is
        if let error = validationError(ofFile: tempFile, info: info, of: download) {
            try? FileManager.default.removeItem(at: tempFile)
            download.rejectionError = error
            if download.isTaskCompleted {
                failDownload(for: imageURL, error: error)
            }
            return
        }
        let isStored = storeDownloadedFile(from: tempFile, to: fileURL, forImageURL: imageURL)
        try? FileManager.default.removeItem(at: tempFile)
        guard isStored else { return }
        download.isStored = true
        #if DEBUG
        ImageDownloader.logger.notice("Downloaded file of \(fileURL.lastPathComponent) stored in cache (task completed: \(download.isTaskCompleted))")
        #endif

        // The end of the task may have been reported first
        if download.isTaskCompleted {
            completeDownload(download, for: imageURL)
        }
    }
    
    func completeDownloadIfReady(for imageURL: URL) {
        guard let download = downloads[imageURL]
        else {
            #if DEBUG
            ImageDownloader.logger.error("DOWNLOAD LOST: no download instance at the end of the task for \(imageURL.absoluteString)")
            #endif
            return
        }
        download.isTaskCompleted = true
        #if DEBUG
        ImageDownloader.logger.notice("Task of \(download.fileURL.lastPathComponent) completed (file stored: \(download.isStored))")
        #endif

        // The file was rejected when it was received
        if let error = download.rejectionError {
            failDownload(for: imageURL, error: error)
            return
        }

        // The handlers are called once the file is in cache, by storeAndComplete() if it is not yet
        guard download.isStored else { return }
        completeDownload(download, for: imageURL)
    }
    
    /// The file which was downloaded is not the expected one: nil if it looks complete and valid
    private func validationError(ofFile file: URL, info: DownloadedFileInfo, of download: ImageDownload) -> PwgKitError? {
        let name = download.fileURL.lastPathComponent
        let received = Int64(file.fileSize)

        // The server did not send the file
        if let status = info.statusCode, (200...299).contains(status) == false {
            ImageDownloader.logger.error("Rejected file of \(name): status code \(status), content type \(info.contentType ?? "unknown")")
            return .invalidStatusCode(statusCode: status)
        }

        // Fewer bytes than announced by the server
        if info.expectedBytes > 0, received != info.expectedBytes {
            ImageDownloader.logger.error("Rejected file of \(name): \(received) bytes received instead of \(info.expectedBytes) announced, content type \(info.contentType ?? "unknown")")
            return .unexpectedData
        }

        // Much smaller than the original file whose size is known (a margin covers its rounding to a kilobyte)
        let isOriginal = download.fileURL.deletingLastPathComponent().lastPathComponent == pwgImageSize.fullRes.path
        if isOriginal, download.fileSize > 0,
           Double(received) < Double(download.fileSize) * 0.9 - 2048 {
            ImageDownloader.logger.error("Rejected file of \(name): \(received) bytes received for a file of \(download.fileSize) bytes, content type \(info.contentType ?? "unknown")")
            return .unexpectedData
        }

        // An image whose header is cut cannot be opened, whatever the length announced
        let imageTypes = ["image/jpeg", "image/jpg", "image/png", "image/gif", "image/webp"]
        if let type = info.contentType?.lowercased(), imageTypes.contains(where: { type.hasPrefix($0) }) {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceThumbnailMaxPixelSize: 32,
                           kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  CGImageSourceCreateThumbnailAtIndex(source, 0, options) != nil
            else {
                ImageDownloader.logger.error("Rejected file of \(name): \(received) bytes received which do not make an image, content type \(type)")
                return .unexpectedData
            }
        }
        return nil
    }

    func failDownload(for imageURL: URL, error: PwgKitError) {
        guard let download = downloads[imageURL]
        else { return }

        // Launch the download again if the network failed
        /// The tasks which are running when the app is suspended fail with a timeout or a lost
        /// connection, and the views are told so when the app returns to the foreground. They
        /// request an image only when they are configured, so nothing would load it afterwards.
        /// A download failing while the app is still running in the background is launched again
        /// there and fails once more when the app resumes, hence the second attempt.
        if download.isCancelled == false, download.retryCount < maxRetries,
           case .requestFailed(let urlError) = error, transientErrors.contains(urlError.code) {
            download.retryCount += 1
            download.task = nil
            download.resumeData = nil
            download.progress = Float.zero
            ImageDownloader.logger.notice("Retry download of \(download.fileURL.lastPathComponent) (attempt \(download.retryCount)/\(self.maxRetries))")
            launchDownloadsIfAnyAndPossible()
            return
        }

        if !download.isCancelled {
            download.failureHandlers.forEach { $0(error) }
        }
        downloads.removeValue(forKey: imageURL)

        // Next download?
        launchDownloadsIfAnyAndPossible()
    }


    // MARK: - Private helpers
    // Returns the image in cache to every view which did request it
    private func completeDownload(_ download: ImageDownload, for imageURL: URL) {
        guard let fileURL = download.fileURL
        else { return }
        download.completionCount += 1
        #if DEBUG
        let handlersCount = download.completionHandlers.count
        if download.completionCount > 1 {
            ImageDownloader.logger.error("COMPLETION HANDLERS CALLED AGAIN (\(download.completionCount) times) for \(fileURL.lastPathComponent)")
        }
        ImageDownloader.logger.notice("Calling \(handlersCount) completion handler(s) for \(fileURL.lastPathComponent) (stored: \(download.isStored), task completed: \(download.isTaskCompleted), file size: \(fileURL.fileSize))")
        if fileURL.fileSize == 0 {
            ImageDownloader.logger.error("COMPLETION HANDLERS CALLED WITHOUT FILE for \(fileURL.lastPathComponent)")
        }
        #endif
        download.completionHandlers.forEach { complete(with: $0, fileURL: fileURL) }
        downloads.removeValue(forKey: imageURL)

        // Next downloads?
        launchDownloadsIfAnyAndPossible()
    }
    
    // Completion handlers may perform heavy work such as image decoding,
    // so they are called outside the actor to avoid serialising all cache checks,
    // downloads and completions behind each decode.
    /// They are dispatched on a GCD queue and not with Task.detached, which would run them
    /// on the cooperative pool feeding this actor's executor: enough concurrent decodes
    /// would then leave no thread for the actor, stalling every getImage() call.
    /// The number of simultaneous decodes is bounded: the map requests all its thumbnails at once,
    /// and dozens of decodes exhausted the system's decompression sessions which MapKit also needs
    /// to decode its tiles, freezing the main thread when MapKit waited for them.
    private static let decodingQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "org.piwigo.apiKit.imageDecoding"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = max(2, min(ProcessInfo.processInfo.activeProcessorCount, 4))
        return queue
    }()
    private nonisolated func complete(with completionHandler: (@Sendable (URL) -> Void)?, fileURL: URL) {
        guard let completionHandler else { return }
        ImageDownloader.decodingQueue.addOperation {
            completionHandler(fileURL)
        }
    }

    @discardableResult
    private func storeDownloadedFile(from location: URL, to fileURL: URL, forImageURL imageURL: URL) -> Bool {
        do {
            let fm = FileManager.default
            let dirURL = fileURL.deletingLastPathComponent()
            if fm.fileExists(atPath: dirURL.path) == false {
                try fm.createDirectory(at: dirURL, withIntermediateDirectories: true, attributes: nil)
            }
            try? fm.removeItem(at: fileURL)
            try fm.copyItem(at: location, to: fileURL)
            return true
        }
        catch {
            failDownload(for: imageURL, error: .otherError(innerError: error))
            return false
        }
    }
    
    private func launchDownloadsIfAnyAndPossible() {
        var runningDownloads: Int = downloads.values.filter({ $0.task?.state == .running }).count
        for (_, download) in downloads {
            // Max number of tasks reached?
            if runningDownloads >= maxConcurrentDownloads {
                #if DEBUG
                ImageDownloader.logger.notice("Max concurrent downloads reached: postpone download of \(download.fileURL.lastPathComponent) (\(runningDownloads)/\(self.maxConcurrentDownloads) running, \(self.downloads.count - runningDownloads) waiting)")
                #endif
                break
            }
            
            // Cancelled?
            guard download.isCancelled == false
            else { continue }
            
            // Already existing task?
            if let task = download.task {
                switch task.state {
                case .running:
                    download.progressHandlers.forEach { $0(download.progress) }
                    continue

                case .suspended:
                    #if DEBUG
                    ImageDownloader.logger.notice("Resume suspended download of \(download.fileURL.lastPathComponent) (\(runningDownloads)/\(self.maxConcurrentDownloads) running, \(self.downloads.count - runningDownloads) waiting)")
                    #endif
                    runningDownloads += 1
                    task.resume()
                    continue
                
                case .completed:
                    continue
                
                default:
                    // Resume download task w/ data if possible
                    if let resumeData = download.resumeData {
                        #if DEBUG
                        ImageDownloader.logger.notice("Resume download of \(download.fileURL.lastPathComponent) (\(runningDownloads)/\(self.maxConcurrentDownloads) running, \(self.downloads.count - runningDownloads) waiting)")
                        #endif
                        runningDownloads += 1
                        download.task = dataSession.downloadTask(withResumeData: resumeData)
                        download.task?.resume()
                        continue
                    }
                    
                    // Resume download w/o data if possible
                    if runningDownloads < maxConcurrentDownloads {
                        runningDownloads += 1
                        launchDownload(download)
                    }
                    continue
                }
            }
            
            // No download task
            runningDownloads += 1
            launchDownload(download)
        }
    }
}
