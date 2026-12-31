//
//  Image+CoreDataClass.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 10/09/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//
//

import os
import CoreData
import Foundation
import UIKit
import UniformTypeIdentifiers
import PwgKit

/* Image instances represent photos and videos of a Piwigo server.
    - Each instance belongs to a Server.
    - Image files are stored in cache, in a folder belonging to the appropriate server.
    - Image files are automatically deleted from the cache when deleting an instance.
 */
@objc(Image)
public final nonisolated class Image: NSManagedObject, Identifiable {
    
    // Logs Image updates
    /// sudo log collect --device --start '2023-04-07 15:00:00' --output piwigo.logarchive
    static let logger = PwgLogger(subsystem: "org.piwigo.cacheKit", category: String(describing: Image.self))
    
    /**
     Updates an Image instance with the values from a ImageGetInfo struct.
     NB: The methods returning the images of an album, of a tag, etc. provide neither the raw description
     nor all the tags, e.g. pwg.tags.getImages only returns the requested tags. Those in cache are then kept.
     */
    public func update(with imageData: ImageGetInfo, sort: pwgImageSort, rank: Int64,
                       user: User, albums: Set<Album>) throws {
        
        // Update the image only if the Id has a value.
        guard let newPwgID = imageData.id else {
            throw PwgKitError.missingImageData
        }
        // Identity derived from the server and the image ID
        /// Two contexts importing the same new image at the same time then collide on the
        /// uniqueness constraint of uuid, and the merge policy keeps a single image instead
        /// of creating a duplicate. See ImageConstraintConflictTests and ImageIdentityMigration.
        if let serverUUID = (server ?? user.server)?.uuid, serverUUID.isEmpty == false {
            let newUUID = Image.uuid(forImageWithID: newPwgID, ofServerWithUUID: serverUUID)
            if uuid != newUUID {
                uuid = newUUID
            }
        }
        else if uuid.isEmpty {
            uuid = UUID().uuidString
        }
        if pwgID != newPwgID {
            pwgID = newPwgID
        }
        
        // Image title (required)
        let newTitleStr = imageData.title?.utf8mb4Encoded ?? ""
        if titleStr != newTitleStr {
            titleStr = newTitleStr
        }
        let newTitle = newTitleStr.attributedPlain
        if newTitle != title {
            title = newTitle
        }
        
        // Image description (required)
        let newCommentStr = imageData.comment?.utf8mb4Encoded ?? ""
        if commentStr != newCommentStr {
            commentStr = newCommentStr
            // The HTML version is created on the main thread when needed (see HTMLDescriptionConverter)
            commentHTML = NSAttributedString()
        }
        else if value(forKey: "commentHTML") == nil {
            // Required, not set yet when the object was just inserted
            commentHTML = NSAttributedString()
        }
        let newComment = newCommentStr.attributedPlain
        if comment != newComment {
            comment = newComment
        }
        
        // Image page URL not nil and modified?
        /// - Store relative URLs to save space and because the URL might changed in future
        let newPageUrl = ImageGetInfo.encodedImageURL(imageData.pageUrl ?? "")
        if newPageUrl != nil, pageUrl != newPageUrl {
            pageUrl = newPageUrl
        }
        
        // Image visits (returned by pwg.category.getImages)
        let newVisits = imageData.visits ?? Int32.zero
        if visits != newVisits {
            visits = newVisits
        }
        
        // Raw description, rating score, file size, MD5 checksum, owner, author, privacy level, location and tags
        /// Only pwg.images.getInfo and pwg.images.getList return the file size.
        updateProperties(with: imageData, isDetailed: (imageData.fileSize ?? 0) != 0, user: user)
        
        // Image file name
        let newFile = imageData.fileName?.utf8mb4Encoded ?? ""
        if newFile.isEmpty == false {
            if fileName != newFile {
                fileName = newFile
            }
            let fileExt = URL(fileURLWithPath: newFile).pathExtension.lowercased()
            if fileExt.isEmpty == false {
                if let uti = UTType(filenameExtension: fileExt) {
                    if uti.conforms(to: .movie) {
                        if fileType != pwgImageFileType.video.rawValue {
                            fileType = pwgImageFileType.video.rawValue
                        }
                    } else if uti.conforms(to: .pdf) {
                        if fileType != pwgImageFileType.pdf.rawValue {
                            fileType = pwgImageFileType.pdf.rawValue
                        }
                    } else {
                        if fileType != pwgImageFileType.image.rawValue {
                            fileType = pwgImageFileType.image.rawValue
                        }
                    }
                } else if fileType != pwgImageFileType.image.rawValue {
                    fileType = pwgImageFileType.image.rawValue
                }
            }
        }
        
        // Update date only if new date is after 00:00:00 UTC on 8 January 1900
        if let newPostedInterval = DateUtilities.timeInterval(from: imageData.datePosted) {
            if newPostedInterval != datePosted {
                datePosted = newPostedInterval
            }
        } else {
            datePosted = DateUtilities.unknownDateInterval
            Image.logger.notice("Could not update datePosted attribute of Image \(newPwgID) from '\(imageData.datePosted ?? "nil")'")
        }
        if let newCreatedInterval = DateUtilities.timeInterval(from: imageData.dateCreated) {
            if newCreatedInterval != dateCreated {
                dateCreated = newCreatedInterval
            }
        } else {
            dateCreated = DateUtilities.unknownDateInterval
            Image.logger.notice("Could not update dateCreated attribute of Image \(newPwgID) from '\(imageData.dateCreated ?? "nil")'")
        }
        
        // Full resolution image
        let fullResUrl = ImageGetInfo.encodedImageURL(imageData.fullResPath ?? "")
        let newFull = Resolution(imageWidth: imageData.fullResWidth ?? 1,
                                 imageHeight: imageData.fullResHeight ?? 1,
                                 imageURL: NSURL(string: fullResUrl?.absoluteString ?? ""))
        if fullRes == nil || fullRes?.isEqual(newFull) == false {
            /// A full resolution record without URL, e.g. before the first pwg.images.getInfo,
            /// does not tell that the image changed: the files in cache must be kept.
            let hadFullRes = (fullRes?.url?.absoluteString ?? "").isEmpty == false
            fullRes = newFull
            // Delete cached image files (image updated, was probably rotated)
            if hadFullRes {
                deleteCachedFiles()
            }
        }
        
        // Derivatives
        let squareRes = imageData.derivatives?.squareImage
        let squareUrl = ImageGetInfo.encodedImageURL(squareRes?.url ?? "")
        let newSquare = Resolution(imageWidth: squareRes?.width?.intValue ?? 1,
                                   imageHeight: squareRes?.height?.intValue ?? 1,
                                   imageURL: NSURL(string: squareUrl?.absoluteString ?? ""))
        if sizes.square == nil || sizes.square?.isEqual(newSquare) == false {
            sizes.square = newSquare
        }
        
        let thumbRes = imageData.derivatives?.thumbImage
        let thumbUrl = ImageGetInfo.encodedImageURL(thumbRes?.url ?? "")
        let newThumb = Resolution(imageWidth: thumbRes?.width?.intValue ?? 1,
                                  imageHeight: thumbRes?.height?.intValue ?? 1,
                                  imageURL: NSURL(string: thumbUrl?.absoluteString ?? ""))
        if sizes.thumb == nil || sizes.thumb?.isEqual(newThumb) == false {
            sizes.thumb = newThumb
        }
        
        let mediumRes = imageData.derivatives?.mediumImage
        let mediumUrl = ImageGetInfo.encodedImageURL(mediumRes?.url ?? "")
        let newMedium = Resolution(imageWidth: mediumRes?.width?.intValue ?? 1,
                                   imageHeight: mediumRes?.height?.intValue ?? 1,
                                   imageURL: NSURL(string: mediumUrl?.absoluteString ?? ""))
        if sizes.medium == nil || sizes.medium?.isEqual(newMedium) == false {
            sizes.medium = newMedium
        }
        
        let smallRes = imageData.derivatives?.smallImage
        let smallUrl = ImageGetInfo.encodedImageURL(smallRes?.url ?? "")
        let newSmall = Resolution(imageWidth: smallRes?.width?.intValue ?? 1,
                                  imageHeight: smallRes?.height?.intValue ?? 1,
                                  imageURL: NSURL(string: smallUrl?.absoluteString ?? ""))
        if sizes.small == nil || sizes.small?.isEqual(newSmall) == false {
            sizes.small = newSmall
        }
        
        let xsmallRes = imageData.derivatives?.xSmallImage
        let xsmallUrl = ImageGetInfo.encodedImageURL(xsmallRes?.url ?? "")
        let newXsmall = Resolution(imageWidth: xsmallRes?.width?.intValue ?? 1,
                                   imageHeight: xsmallRes?.height?.intValue ?? 1,
                                   imageURL: NSURL(string: xsmallUrl?.absoluteString ?? ""))
        if sizes.xsmall == nil || sizes.xsmall?.isEqual(newXsmall) == false {
            sizes.xsmall = newXsmall
        }
        
        let xxsmallRes = imageData.derivatives?.xxSmallImage
        let xxsmallUrl = ImageGetInfo.encodedImageURL(xxsmallRes?.url ?? "")
        let newXxsmall = Resolution(imageWidth: xxsmallRes?.width?.intValue ?? 1,
                                    imageHeight: xxsmallRes?.height?.intValue ?? 1,
                                    imageURL: NSURL(string: xxsmallUrl?.absoluteString ?? ""))
        if sizes.xxsmall == nil || sizes.xxsmall?.isEqual(newXxsmall) == false {
            sizes.xxsmall = newXxsmall
        }
        
        let largeRes = imageData.derivatives?.largeImage
        let largeUrl = ImageGetInfo.encodedImageURL(largeRes?.url ?? "")
        let newLarge = Resolution(imageWidth: largeRes?.width?.intValue ?? 1,
                                  imageHeight: largeRes?.height?.intValue ?? 1,
                                  imageURL: NSURL(string: largeUrl?.absoluteString ?? ""))
        if sizes.large == nil || sizes.large?.isEqual(newLarge) == false {
            sizes.large = newLarge
        }
        
        let xlargeRes = imageData.derivatives?.xLargeImage
        let xlargeUrl = ImageGetInfo.encodedImageURL(xlargeRes?.url ?? "")
        let newXlarge = Resolution(imageWidth: xlargeRes?.width?.intValue ?? 1,
                                   imageHeight: xlargeRes?.height?.intValue ?? 1,
                                   imageURL: NSURL(string: xlargeUrl?.absoluteString ?? ""))
        if sizes.xlarge == nil || sizes.xlarge?.isEqual(newXlarge) == false {
            sizes.xlarge = newXlarge
        }
        
        let xxlargeRes = imageData.derivatives?.xxLargeImage
        let xxlargeUrl = ImageGetInfo.encodedImageURL(xxlargeRes?.url ?? "")
        let newXxlarge = Resolution(imageWidth: xxlargeRes?.width?.intValue ?? 1,
                                    imageHeight: xxlargeRes?.height?.intValue ?? 1,
                                    imageURL: NSURL(string: xxlargeUrl?.absoluteString ?? ""))
        if sizes.xxlarge == nil || sizes.xxlarge?.isEqual(newXxlarge) == false {
            sizes.xxlarge = newXxlarge
        }
        
        let xxxlargeRes = imageData.derivatives?.xxxLargeImage
        let xxxlargeUrl = ImageGetInfo.encodedImageURL(xxxlargeRes?.url ?? "")
        let newXxxlarge = Resolution(imageWidth: xxxlargeRes?.width?.intValue ?? 1,
                                     imageHeight: xxxlargeRes?.height?.intValue ?? 1,
                                     imageURL: NSURL(string: xxxlargeUrl?.absoluteString ?? ""))
        if sizes.xxxlarge == nil || sizes.xxxlarge?.isEqual(newXxxlarge) == false {
            sizes.xxxlarge = newXxxlarge
        }
        
        let xxxxlargeRes = imageData.derivatives?.xxxxLargeImage
        let xxxxlargeUrl = ImageGetInfo.encodedImageURL(xxxxlargeRes?.url ?? "")
        let newXxxxlarge = Resolution(imageWidth: xxxxlargeRes?.width?.intValue ?? 1,
                                      imageHeight: xxxxlargeRes?.height?.intValue ?? 1,
                                      imageURL: NSURL(string: xxxxlargeUrl?.absoluteString ?? ""))
        if sizes.xxxxlarge == nil || sizes.xxxxlarge?.isEqual(newXxxxlarge) == false {
            sizes.xxxxlarge = newXxxxlarge
        }
        
        // Download URL not nil and modified?
        /// - Store relative URLs to save space and because the URL might changed in future
        let newDownloadUrl = ImageGetInfo.encodedImageURL(imageData.downloadUrl ?? "")
        if newDownloadUrl != nil, downloadUrl != newDownloadUrl {
            downloadUrl = newDownloadUrl
        }
        
        // Rank of image in album
        switch sort {
        case .rankAscending:
            if rank != Int64.min, rankManual != rank {
                rankManual = rank
            }
        case .random:
            if rank != Int64.min, rankRandom != rank {
                rankRandom = rank
            }
        default:
            break
        }
        
        // Current user and albums
        link(to: user, albums: albums)
    }
    
    /**
     Updates the details of an image already in cache with the properties returned by pwg.images.getList
     when requesting pwgImagesGetListContent.details, i.e. those not returned by pwg.categories.getImages.
     The other properties (title, dates, URLs, etc.) were not requested and are therefore not modified.
     */
    func updateDetails(with imageData: ImageGetInfo, user: User, albums: Set<Album>) {
        // Raw description, rating score, file size, MD5 checksum, owner, author, privacy level, location and tags
        updateProperties(with: imageData, isDetailed: true, user: user)
        
        // Current user and albums
        link(to: user, albums: albums)
    }
    
    /// Updates the properties which are only returned by pwg.images.getInfo and pwg.images.getList
    /// and which are left untouched when they are not provided.
    /// - Parameter isDetailed: true if the data was returned by one of these methods. A missing description
    /// or location was then removed on the server, and the tags are all those of the image.
    private func updateProperties(with imageData: ImageGetInfo, isDetailed: Bool, user: User) {
        // Raw description (also returned with the images of an album since Piwigo 17)
        /// nil when it was not returned, empty when the image has no description
        if imageData.commentRaw != nil || isDetailed {
            let newCommentRaw = imageData.commentRaw?.utf8mb4Encoded ?? ""
            if commentRaw != newCommentRaw {
                commentRaw = newCommentRaw
            }
        }
        
        // Image rating score (returned by pwg.images.getInfo)
        // Should not be NaN because it can be used as a sorting criterion
        let newScore = Float(imageData.ratingScore ?? "") ?? -1.0
        if newScore != -1.0, ratingScore != newScore {
            ratingScore = newScore
        }
        
        // Image file size and MD5 checksum
        let newSize = 1024 * (imageData.fileSize ?? Int64.zero)
        if newSize != Int64.zero {
            // Remember when pwg.images.getInfos was called
            dateGetInfos = Date.timeIntervalSinceReferenceDate
            // Check if the value has changed
            if fileSize != newSize {
                fileSize = newSize
            }
        }
        
        let newMD5 = imageData.md5checksum ?? ""
        if newMD5.isEmpty == false, md5sum != newMD5 {
            /// A checksum not known yet does not tell that the image changed: the files downloaded
            /// before the first pwg.images.getInfo, e.g. the file shown by the page, must be kept.
            let hadChecksum = md5sum.isEmpty == false
            md5sum = newMD5
            // Delete cache files to force a reload
            if hadChecksum {
                self.deleteCachedFiles()
            }
        }
        
        // Remembers who added the image
        if let newAddedBy = imageData.addedBy?.int16Value, newAddedBy != 0,
            addedBy != newAddedBy {
            addedBy = newAddedBy
        }
        
        // Author
        if let newAuthor = imageData.author {
            let newAuthorUTF8 = newAuthor.utf8mb4Encoded
            if author != newAuthorUTF8 {
                author = newAuthorUTF8
            }
        }
        
        // Privacy level
        let level = imageData.privacyLevel?.int16Value ?? pwgPrivacy.unknown.rawValue
        let newPrivacy = (pwgPrivacy(rawValue: level) ?? .unknown).rawValue
        if newPrivacy != -1, privacyLevel != newPrivacy {
            privacyLevel = newPrivacy
        }
        
        // Location
        let latitude = imageData.latitude?.doubleValue ?? 0.0
        if latitude != 0 || isDetailed, self.latitude != latitude {
            self.latitude = latitude
        }
        let longitude = imageData.longitude?.doubleValue ?? 0.0
        if longitude != 0 || isDetailed, self.longitude != longitude {
            self.longitude = longitude
        }
        
        // Tags
        /// The tags which are not returned with detailed data are unknown, not removed.
        if let tagsData = imageData.tags {
            let tagIDs = Set(tagsData.compactMap({ $0.id?.int32Value }))
            var newTags = (user.server?.tags ?? []).filter({ tagIDs.contains($0.pwgID) })
            if isDetailed == false {
                newTags.formUnion(tags ?? [])
            }
            if (tags ?? []) != newTags {
                tags = newTags
            }
        }
    }
    
    /// Makes the image accessible to the user and adds it to the given albums
    private func link(to user: User, albums: Set<Album>) {
        // This image of the current server is accessible to the user
        if server == nil {
            server = user.server
        }
        if users == nil || users?.contains(where: { $0.objectID == user.objectID }) == false,
           let userInContext = self.managedObjectContext?.object(with: user.objectID) as? User {
            addToUsers(userInContext)
        }
        
        // Categories in which this image belongs to
        let albumIds = Set(self.albums?.compactMap({$0.objectID}) ?? [])
        let newAlbumIds = Set(albums.compactMap({$0.objectID}))
        if albumIds.isSuperset(of: newAlbumIds) == false {
            let newAlbums = Set(newAlbumIds.compactMap({self.managedObjectContext?.object(with: $0) as? Album}))
            addToAlbums(newAlbums)
        }
    }
    
    
    // MARK: - Albums
    /// Albums of the current user account containing this image, smart albums included.
    /// The property 'albums' also contains the copies of these albums kept for the other accounts.
    public var albumsOfCurrentUser: Set<Album> {
        let serverPath = ServerVars.shared.serverPath
        let username = ServerVars.shared.username
        return (albums ?? []).filter({ $0.user?.username == username && $0.user?.server?.path == serverPath })
    }
    
    
    // MARK: - Thumbnail URLs
    public func url(for size: pwgImageSize) -> URL? {
        switch size {
        case .square, .thumb, .medium,
             .xxSmall, .xSmall, .small,
             .large, .xLarge, .xxLarge, .xxxLarge, .xxxxLarge:
            return sizes.url(for: size)
        case .fullRes:
            return self.fullRes?.url as URL?
        }
    }
    
    public func url(forMaxSize size: pwgImageSize) -> URL? {
        let thumbnailSize = self.thumbnailSize(ofMaxSize: size)
        return self.url(for: thumbnailSize)
    }
    
    /// Size of the largest file available for this image up to the wanted size.
    /// The server makes no derivative larger than the original: when the original is smaller
    /// than the wanted size, the original is the file to use, e.g. for its metadata
    /// which the smaller derivatives may have lost.
    public func thumbnailSize(ofMaxSize size: pwgImageSize) -> pwgImageSize {
        // Largest derivative available
        let availableSize = largestDerivativeSize(upTo: size)
        guard availableSize < size, size < .fullRes, hasFullResThumbnail,
              let original = fullRes, let originalURL = original.url,
              (originalURL.absoluteString ?? "").isEmpty == false
        else { return availableSize }

        // Does the original fit inside the box of the wanted size?
        /// Piwigo scales an image down to fit a box of (width, height) pixels but never enlarges it:
        /// the widths and heights of its default boxes are the maximum and minimum number of points at scale 1.
        let boxWidth = Int(size.maxPoints(forScale: 1).rounded())
        let boxHeight = Int(size.minPoints(forScale: 1).rounded())
        if original.width <= boxWidth, original.height <= boxHeight {
            return .fullRes
        }
        return availableSize
    }

    private func largestDerivativeSize(upTo size: pwgImageSize) -> pwgImageSize {
        // ATTENTION: Some URLs may not be available!
        /// - Check available image sizes from the smallest to the highest resolution
        /// - assuming that there exists a thumbnail of the smallest size
        /// - The max size of a video, GIF, EPS or PDF thumbnail is xxxxLarge
        var availableSize: pwgImageSize = .square
        
        // Square Size (should always be available)
        if pwgImageSize.square.isAvailable,
           let imageURL = self.sizes.square?.url, (imageURL.absoluteString ?? "").isEmpty == false {
            // Ensure that at least an URL will be returned
            availableSize = .square
        }
        
        // Done if wanted size reached
        if size == .square {
            return availableSize
        }
        
        // Thumbnail Size (should always be available)
        if pwgImageSize.thumb.isAvailable,
           let imageURL = self.sizes.thumb?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .thumb
        }
        
        // Done if wanted size reached
        if size <= .thumb {
            return availableSize
        }
        
        // XX Small Size
        if pwgImageSize.xxSmall.isAvailable,
           let imageURL = self.sizes.xxsmall?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .xxSmall
        }
        
        // Done if wanted size reached
        if size <= .xxSmall {
            return availableSize
        }
        
        // X Small Size
        if pwgImageSize.xSmall.isAvailable,
           let imageURL = self.sizes.xsmall?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .xSmall
        }
        
        // Done if wanted size reached
        if size <= .xSmall {
            return availableSize
        }
        
        // Small Size
        if pwgImageSize.small.isAvailable,
           let imageURL = self.sizes.small?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .small
        }
        
        // Done if wanted size reached
        if size <= .small {
            return availableSize
        }
        
        // Medium Size (should always be available)
        if pwgImageSize.medium.isAvailable,
           let imageURL = self.sizes.medium?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .medium
        }
        
        // Done if wanted size reached
        if size <= .medium {
            return availableSize
        }
        
        // Large Size
        if pwgImageSize.large.isAvailable,
           let imageURL = self.sizes.large?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .large
        }
        
        // Done if wanted size reached
        if size <= .large {
            return availableSize
        }
        
        // X Large Size
        if pwgImageSize.xLarge.isAvailable,
           let imageURL = sizes.xlarge?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .xLarge
        }
        
        // Done if wanted size reached
        if size <= .xLarge {
            return availableSize
        }
        
        // XX Large Size
        if pwgImageSize.xxLarge.isAvailable,
           let imageURL = self.sizes.xxlarge?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .xxLarge
        }
        
        // Done if wanted size reached or not an image
        if size <= .xxLarge {
            return availableSize
        }
        
        // XXX Large Size
        if pwgImageSize.xxxLarge.isAvailable,
           let imageURL = self.sizes.xxxlarge?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .xxxLarge
        }
        
        // Done if wanted size reached or not an image
        if size <= .xxxLarge {
            return availableSize
        }
        
        // XXXX Large Size
        if pwgImageSize.xxxxLarge.isAvailable,
           let imageURL = self.sizes.xxxxlarge?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .xxxxLarge
        }
        
        // Done if wanted size reached or if a movie, a GIF, an EPS or a PDF file
        if (size <= .xxxxLarge) || !self.hasFullResThumbnail {
            return availableSize
        }
        
        // Full Resolution
        if let imageURL = self.fullRes?.url, !(imageURL.absoluteString ?? "").isEmpty {
            // Ensure that at least an URL will be returned
            availableSize = .fullRes
        }
        return availableSize
    }


    // MARK: - Cached Files
    // Delete image files in cache before deleting object
    /// The uuid of an image, derived from the UUID of its server and its Piwigo ID
    public static func uuid(forImageWithID pwgID: Int64, ofServerWithUUID serverUUID: String) -> String {
        return "\(serverUUID)-\(pwgID)"
    }

    public override func prepareForDeletion() {
        super.prepareForDeletion()
        
        self.deleteCachedFiles()
    }
    
    public func deleteCachedFiles() {
        // Delete cached image files in background queue
        let ID = String(self.pwgID)
        let IDopt = ID + optimisedImageNameExtension
        guard let serverUUID = self.server?.uuid else { return }
        let fm = FileManager.default
        let cacheUrl = DataDirectories.cacheDirectory
            .appendingPathComponent(serverUUID)
        
        // Loop over image sizes
        pwgImageSize.allCases.forEach { size in
            // Delete files, the optimised one even if the other one is missing
            let dirURL = cacheUrl.appendingPathComponent(size.path)
            try? fm.removeItem(at: dirURL.appendingPathComponent(ID))
            try? fm.removeItem(at: dirURL.appendingPathComponent(IDopt))
        }
    }

    public func cacheURL(ofSize size: pwgImageSize) -> URL? {
        // Retrieve server ID
        let serverID = self.server?.uuid ?? ""
        if serverID.isEmpty { return nil }
        
        // Return the URL of the thumbnail file
        let cacheDir = DataDirectories.cacheDirectory.appendingPathComponent(serverID)
        return cacheDir.appendingPathComponent(size.path)
            .appendingPathComponent(String(self.pwgID))
    }
    
    public func cachedThumbnail(ofSize size: pwgImageSize) -> UIImage? {
        autoreleasepool {
            guard let fileURL = self.cacheURL(ofSize: size),
                  let image = UIImage(contentsOfFile: fileURL.path)
            else { return nil }
            return image
        }
    }
    
    
    // MARK: - Rotates Thumbnails
    public func rotateThumbnails(by angle: CGFloat) {
        // Initialisation
        guard let serverID = self.server?.uuid else { return }
        let cacheDir = DataDirectories.cacheDirectory.appendingPathComponent(serverID)
        let fm = FileManager.default
        
        // Loop over all sizes
        autoreleasepool {
            pwgImageSize.allCases.forEach { size in
                // Determine URL of image in cache
                let fileURL = cacheDir.appendingPathComponent(size.path)
                    .appendingPathComponent(String(self.pwgID))
                
                // Rotate thumbnail if any
                if let image = UIImage(contentsOfFile: fileURL.path),
                   let rotatedImage = image.rotated(by: -angle),
                   let data = rotatedImage.jpegData(compressionQuality: 1.0) as? NSData
                {
                    let filePath = fileURL.path
                    try? fm.removeItem(atPath: filePath)
                    do {
                        try data.write(toFile: filePath, options: .atomic)
                    } catch {
                        #if DEBUG
                        debugPrint(error.localizedDescription)
                        #endif
                    }
                }
                
                // Swap dimensions
                switch size {
                case .square:
                    self.sizes.square?.dimensionsSwaped()
                case .thumb:
                    self.sizes.thumb?.dimensionsSwaped()
                case .xxSmall:
                    self.sizes.xxsmall?.dimensionsSwaped()
                case .xSmall:
                    self.sizes.xsmall?.dimensionsSwaped()
                case .small:
                    self.sizes.small?.dimensionsSwaped()
                case .medium:
                    self.sizes.medium?.dimensionsSwaped()
                case .large:
                    self.sizes.large?.dimensionsSwaped()
                case .xLarge:
                    self.sizes.xlarge?.dimensionsSwaped()
                case .xxLarge:
                    self.sizes.xxlarge?.dimensionsSwaped()
                case .xxxLarge:
                    self.sizes.xxxlarge?.dimensionsSwaped()
                case .xxxxLarge:
                    self.sizes.xxxxlarge?.dimensionsSwaped()
                case .fullRes:
                    self.fullRes?.dimensionsSwaped()
                }
                
                // Rotate optimised image if any
                let filePath = fileURL.path + optimisedImageNameExtension
                if let image = UIImage(contentsOfFile: filePath),
                   let rotatedImage = image.rotated(by: -angle) {
                    rotatedImage.saveInOptimumFormat(atPath: filePath)
                }
                
                // The file size and MD5 checksum are unchanged.
            }
        }
    }
}


//extension Image
//{
//    func getProperties() -> ImageProperties
//    {
//        return ImageProperties(
//            pwgID: self.pwgID,
//            albumIDs: (self.albums ?? Set<Album>()).compactMap({ $0.pwgID })
//        )
//    }
//}
