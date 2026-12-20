//
//  ShareImageActivityItemProvider.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 12/01/2019.
//  Copyright © 2019 Piwigo.org. All rights reserved.
//
//  Converted to Swift 5.2 by Eddy Lelièvre-Berna on 10/01/2021.
//

import LinkPresentation
import MobileCoreServices
import Photos
import UIKit
import UniformTypeIdentifiers
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUploadKit

@MainActor
@objc
protocol ShareImageActivityItemProviderDelegate: NSObjectProtocol {
    func imageActivityItemProviderPreprocessingDidBegin(_ imageActivityItemProvider: UIActivityItemProvider?,
                                                        withTitle title: String)
    func imageActivityItemProvider(_ imageActivityItemProvider: UIActivityItemProvider?,
                                   preprocessingProgressDidUpdate progress: Float)
    func imageActivityItemProviderPreprocessingDidEnd(_ imageActivityItemProvider: UIActivityItemProvider?,
                                                      withImageID imageID: Int64, contextually: Bool)
    func showError(withTitle title: String, andMessage message: String?)
}

// Warning: class must restate inherited '@unchecked Sendable' conformance
final class ShareImageActivityItemProvider: UIActivityItemProvider, @unchecked Sendable {
    
    // MARK: - Initialisation
    weak var delegate: (any ShareImageActivityItemProviderDelegate)?

    private var imageData: Image                        // Core Data image
    private var alertTitle: String?                     // Used if task cancels or fails
    private var alertMessage: String?
    private var pwgImageURL: URL                        // URL of image in Piwigo server
    private var cachedFileURL: URL?                     // URL of cached image file
    private var imageFileURL: URL                       // URL of shared image file
    private var isCancelledByUser = false               // Flag updated when pressing Cancel
    /// Released either by the download, or by the user cancelling it: a cancelled download
    /// reports nothing, so without this the operation would wait for ever and the HUD which
    /// it asked to present would never be dismissed.
    private let downloadSemaphore = DispatchSemaphore(value: 0)
    private var contextually = false
    private let options: ShareOptions                   // Options chosen by the user before sharing
    
    
    // MARK: - Progress Fraction
    private var _progressFraction: Float = 0.0
    private var progressFraction: Float {
        get {
            return _progressFraction
        }
        set(progress) {
            // Update the value
            _progressFraction = progress
            // Notify the delegate on the main thread to show how it makes progress.
            DispatchQueue.main.async {
                self.delegate?.imageActivityItemProvider(self, preprocessingProgressDidUpdate: self._progressFraction)
            }
        }
    }
    
    
    // MARK: - Placeholder Image
    init(imageData: Image, scale: CGFloat, options: ShareOptions, contextually: Bool) {
        // Store Piwigo image data for future use
        self.imageData = imageData

        // Store the options chosen by the user in the Options view
        self.options = options

        // Remember if this video is shared from a contextual menu
        self.contextually = contextually

        // We use the thumbnail image stored in cache
        let size = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
        guard let cacheURL = imageData.cacheURL(ofSize: size) else {
            imageFileURL = Bundle.main.url(forResource: "piwigo-url", withExtension: "png")!
            pwgImageURL = imageFileURL
            super.init(placeholderItem: UIImage(named: "piwigoLogo")!)
            return
        }
        
        // Store URL of image in cache
        imageFileURL = cacheURL
        pwgImageURL = imageFileURL
        
        // Retrieve image in cache
        if let cachedImage = UIImage(contentsOfFile: imageFileURL.path) {
            let resizedImage = cachedImage.resize(to: CGFloat(70.0), opaque: true, scale: scale)
            super.init(placeholderItem: resizedImage)
        } else {
            super.init(placeholderItem: UIImage(named: "piwigoLogo")!)
        }

        // Register image share methods to perform on completion
        NotificationCenter.default.addObserver(self, selector: #selector(didFinishSharingImage),
                                               name: Notification.Name.pwgDidShare, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(cancelDownloadImageTask),
                                               name: Notification.Name.pwgCancelDownload, object: nil)
    }

    // MARK: - Download & Prepare Image
    ///*************************************************
    /// The item method runs on a secondary thread using an NSOperationQueue
    /// (UIActivityItemProvider subclasses NSOperation).
    /// The implementation of this method loads an image from the Piwigo server.
    ///****************************************************
    override var item: Any {
        // First check if this operation is not cancelled
        if isCancelledByUser {
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled
            preprocessingDidEnd()
            return placeholderItem!
        }
        
        // Notify the delegate on the main thread that the processing is beginning.
        DispatchQueue.main.async { [self] in
            let title = String(localized: "downloadingImage", comment: "Downloading Photo")
            self.delegate?.imageActivityItemProviderPreprocessingDidBegin(self, withTitle: title)
        }

        // Get the maximum accepted image size (infinity for largest)
        let maxSize = options.maxSize(for: activityType)

        // Get the server ID and optimum available image size
        guard let serverID = imageData.server?.uuid,
              let (imageSize, imageURL) = ShareUtilities.getOptimumSizeAndURL(imageData, ofMaxSize: maxSize) else {
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled
            alertTitle = PwgKitError.failedToPrepareDownload.localizedDescription
            alertMessage = String.localizedStringWithFormat(String(localized: "downloadImageFail_message", comment: "Failed to download image!\n%@"), "")
            preprocessingDidEnd()
            return placeholderItem!
        }
        
        // Store URL of image in Piwigo server for being able to cancel the download
        pwgImageURL = imageURL

        // Download image synchronously if not in cache
        Task {
            await ImageDownloader.shared.getImage(withID: imageData.pwgID, ofSize: imageSize, type: .album, atURL: imageURL,
                                                  fromServer: serverID, fileSize: imageData.fileSize) { [weak self = self] fractionCompleted in
                // Notify the delegate on the main thread to show how it makes progress.
                self?.updateProgressView(with: Float((0.75 * fractionCompleted)))
            }
            completion: { [unowned self = self] fileURL in
                self.cachedFileURL = fileURL
                downloadSemaphore.signal()
            }
            failure: { [unowned self = self] error in
                // Will notify the delegate on the main thread that the processing is cancelled
                self.alertTitle = String(localized: "shareFailError_title", comment: "Share Fail")
                self.alertMessage = String.localizedStringWithFormat(String(localized: "downloadImageFail_message", comment: "Failed to download image!\n%@"), error.localizedDescription)
                downloadSemaphore.signal()
            }
        }
        _ = downloadSemaphore.wait(timeout: .distantFuture)
        
        // Did the user cancel the download? End quietly, without reporting a failure.
        if isCancelledByUser {
            cancel()
            preprocessingDidEnd()
            return placeholderItem!
        }

        // Cancel item task if image could not be retrieved
        if alertTitle != nil {
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled.
            preprocessingDidEnd()
            return placeholderItem!
        }
        
        // Check that we have the URL of the cached image
        guard let cachedFileURL = cachedFileURL else {
            // Will notify the delegate on the main thread that the processing is cancelled
            self.alertTitle = String(localized: "shareFailError_title", comment: "Share Fail")
            self.alertMessage = String.localizedStringWithFormat(String(localized: "downloadImageFail_message", comment: "Failed to download image!\n%@"), "")
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled.
            preprocessingDidEnd()
            return placeholderItem!
        }

        // Shared files are stored in the /tmp directory with an appropriate name and will be deleted:
        // - by the app if the user kills it
        // - by the system after a certain amount of time
        imageFileURL = ShareUtilities.getFileUrl(ofImage: imageData, withURL: imageURL)

        // Copy original file to /tmp directly with appropriate file name
        // and set creation date as the photo creation date
        let fileDate = imageData.dateCreated == DateUtilities.unknownDateInterval ? imageData.datePosted : imageData.dateCreated
        let creationDate = NSDate(timeIntervalSinceReferenceDate: fileDate)
        let attrs = [FileAttributeKey.creationDate     : creationDate,
                     FileAttributeKey.modificationDate : creationDate]
        do {
            try? FileManager.default.removeItem(at: imageFileURL)
            try  FileManager.default.copyItem(at: cachedFileURL, to: imageFileURL)
            try? FileManager.default.setAttributes(attrs, ofItemAtPath: imageFileURL.path)
        }
        catch {
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled.
            alertTitle = String(localized: "shareFailError_title", comment: "Share Fail")
            alertMessage = String.localizedStringWithFormat("%@ (%@)", PwgKitError.cannotStripPrivateMetadata.localizedDescription, error.localizedDescription)
            preprocessingDidEnd()
            return placeholderItem!
        }

        // Which private metadata should be removed, and must the file be converted?
        /// - Server-generated derivatives are always JPEG files, so only a full resolution
        ///   HEIC original has to be converted to be readable by any app.
        let toStrip = options.metadataToStrip
        let needsConversion = (options.format == .mostCompatible)
                           && (imageSize == .fullRes) && imageData.needsConversionToJPEG

        // Share the downloaded file as it is when it needs neither conversion nor cleaning
        if toStrip.isEmpty, needsConversion == false {
            // Notify the delegate on the main thread to show how it makes progress.
            progressFraction = 1.0
            // Notify the delegate on the main thread that the processing has finished.
            preprocessingDidEnd()
            // Nothing to remove, share the file immediately
            return imageFileURL
        }

        // We now need to remove private metadata…
        // Create new file from original one because one cannot modify metadata of existing file
        // Shared files are saved in the /tmp directory and will be deleted:
        // - by the app if the user kills it
        // - by the system after a certain amount of time
        let newSourceFileName = imageFileURL.lastPathComponent.dropLast(imageFileURL.pathExtension.count+1)
                                            .appending("-original." + imageFileURL.pathExtension)
        let tempDirectoryUrl = URL(fileURLWithPath: NSTemporaryDirectory())
        let newSourceURL = tempDirectoryUrl.appendingPathComponent(newSourceFileName)

        // Deletes temporary image file if it exists
        try? FileManager.default.removeItem(at: newSourceURL)

        // Rename temporary original image file
        do {
            try FileManager.default.moveItem(at: imageFileURL, to: newSourceURL)
        }
        catch let error {
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled.
            alertTitle = String(localized: "shareFailError_title", comment: "Share Fail")
            alertMessage = String.localizedStringWithFormat("%@ (%@)", PwgKitError.cannotStripPrivateMetadata.localizedDescription, error.localizedDescription)
            preprocessingDidEnd()
            return placeholderItem!
        }
        
        // The converted file is a JPEG one: adopt the matching file name.
        /// The original file has just been moved aside, so this name is free.
        if needsConversion {
            imageFileURL = imageFileURL.deletingPathExtension().appendingPathExtension("jpg")
        }

        // Notify the delegate on the main thread to show how it makes progress.
        progressFraction = 0.80

        // Create CGI reference from moved source file
        guard let sourceRef = CGImageSourceCreateWithURL(newSourceURL as CFURL, nil) else {
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled.
            alertTitle = String(localized: "shareFailError_title", comment: "Share Fail")
            alertMessage = PwgKitError.cannotStripPrivateMetadata.localizedDescription
            preprocessingDidEnd()
            return placeholderItem!
        }

        // Prepare destination file, of the same type unless it must be converted to JPEG
        guard let UTI = needsConversion ? (UTType.jpeg.identifier as CFString) : CGImageSourceGetType(sourceRef),
              let destinationRef = CGImageDestinationCreateWithURL(imageFileURL as CFURL, UTI, 1, nil) else {
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled.
            alertTitle = String(localized: "shareFailError_title", comment: "Share Fail")
            alertMessage = PwgKitError.cannotStripPrivateMetadata.localizedDescription
            preprocessingDidEnd()
            return placeholderItem!
        }

        // Copy source to destination without private data
        /// See https://developer.apple.com/library/archive/qa/qa1895/_index.html
        /// Try to copy source into destination w/o recompression
        /// One of kCGImageDestinationMetadata, kCGImageDestinationOrientation, or kCGImageDestinationDateTime is required.
        /// A file which must be converted cannot be copied: it has to be recompressed below.
        if needsConversion == false,
           var metadata = CGImageSourceCopyMetadataAtIndex(sourceRef, 0, nil) {
            // Strip the private metadata the user chose not to share
            metadata = metadata.stripPrivateMetadata(toStrip)

            // Set destination options
            let destOptions = [kCGImageDestinationMetadata      : metadata,
                               kCGImageMetadataShouldExcludeGPS : toStrip.contains(.location)
            ] as [CFString : Any] as CFDictionary

            // Copy image source w/o private metadata
            if CGImageDestinationCopyImageSource(destinationRef, sourceRef, destOptions, nil) {
                // Notify the delegate on the main thread to show how it makes progress.
                progressFraction = 1.0

                // Notify the delegate on the main thread that the processing has finished.
                preprocessingDidEnd()

                // Set creation date as the photo creation date
                try? FileManager.default.setAttributes(attrs, ofItemAtPath: imageFileURL.path)

                // Return image to share
                return imageFileURL
            }
        }
        
        // We could not copy source into destination, so we try by recompressing the image
        guard var imageProperties = CGImageSourceCopyPropertiesAtIndex(sourceRef, 0, nil) as? [CFString:Any] else {
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled.
            alertTitle = String(localized: "shareFailError_title", comment: "Share Fail")
            alertMessage = PwgKitError.cannotStripPrivateMetadata.localizedDescription
            preprocessingDidEnd()
            return placeholderItem!
        }

        // Strip the private properties the user chose not to share
        imageProperties = imageProperties.stripPrivateProperties(toStrip)

        // Copy source into destination with unavoidable recompression
        CGImageDestinationSetProperties(destinationRef, imageProperties as CFDictionary)
        let nberOfImages = CGImageSourceGetCount(sourceRef)
        for index in 0..<nberOfImages {
            // Add image at index
            CGImageDestinationAddImageFromSource(destinationRef, sourceRef, index, imageProperties as CFDictionary)
        }

        // Save destination
        guard CGImageDestinationFinalize(destinationRef) else {
            // Cancel task
            cancel()
            // Notify the delegate on the main thread that the processing is cancelled.
            alertTitle = String(localized: "shareFailError_title", comment: "Share Fail")
            alertMessage = PwgKitError.cannotStripPrivateMetadata.localizedDescription
            preprocessingDidEnd()
            return placeholderItem!
        }

        // Notify the delegate on the main thread to show how it makes progress.
        progressFraction = 1.0

        // Notify the delegate on the main thread that the processing has finished.
        preprocessingDidEnd()

        // Set creation date as the photo creation date
        try? FileManager.default.setAttributes(attrs, ofItemAtPath: imageFileURL.path)

        // Return image to share
        return imageFileURL
    }

    private func updateProgressView(with fractionCompleted: Float) {
        DispatchQueue.main.async { [self] in
            // Show download progress
            self.progressFraction = fractionCompleted
        }
    }
    
    private func preprocessingDidEnd() {
        // Notify the delegate on the main thread that the processing is cancelled.
        DispatchQueue.main.async { [self] in
            self.delegate?.imageActivityItemProviderPreprocessingDidEnd(self, withImageID: self.imageData.pwgID, contextually: self.contextually)
        }
    }
    
    @objc func cancelDownloadImageTask() {
        // Will cancel share when operation starts
        isCancelledByUser = true
        // Release the operation if it is waiting for the image being downloaded: a cancelled
        // download calls neither its completion nor its failure handler.
        downloadSemaphore.signal()
        // Cancel image file download
        Task { await ImageDownloader.shared.cancelDownload(atURL: pwgImageURL) }
    }

    @MainActor @objc func didFinishSharingImage() {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)

        // Inform user in case of error after dismissing activity view controller
        if let alertTitle = alertTitle {
            if delegate?.responds(to: #selector((any ShareImageActivityItemProviderDelegate).showError(withTitle:andMessage:))) ?? false {
                delegate?.showError(withTitle: alertTitle, andMessage: alertMessage)
            }
        }

        // Release memory
        alertTitle = nil
        alertMessage = nil
    }

    
    // MARK: - UIActivityItemSource Methods
    override func activityViewController(_ activityViewController: UIActivityViewController, subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        // Use the filename of the image as subject
        return self.imageData.fileName
    }
    
    override func activityViewController(_ activityViewController: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String {
        return UTType.image.identifier
    }
    
    override func activityViewControllerLinkMetadata(_: UIActivityViewController) -> LPLinkMetadata? {
        // Initialisation
        let linkMetaData = LPLinkMetadata()

        // We use the thumbnail in cache
        let size = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
        if let cachedImage = imageData.cachedThumbnail(ofSize: size) {
            linkMetaData.imageProvider = NSItemProvider(object: cachedImage)
        } else {
            linkMetaData.imageProvider = NSItemProvider(object: UIImage(named: "piwigoLogo")!)
        }
        
        // Title
        linkMetaData.title = imageData.fileName
                
        return linkMetaData
    }
}
