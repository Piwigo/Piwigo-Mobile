//
//  Server+CoreDataClass.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 21/08/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//
//  An NSManagedObject subclass for the Server entity.
//

import Foundation
import CoreData
import PwgKit

/* Server instances represent Piwigo servers.
   They are identified with a unique couple:
    - an UUID which is later used to store images in cache,
    - the server path e.g. "mywebsite.com/piwigo".
 */
@objc(Server)
public final nonisolated class Server: NSManagedObject, Identifiable {

    /**
     Updates the attributes of a Server instance.
     */
    public func update(withProtocol serverProtocol: String, path: String, fileTypes: String,
                       lastUsed: Date = Date()) throws {
        // Server path
        guard path.isEmpty == false,
              let _ = URL(string: serverProtocol + path) else {
            throw PwgKitError.wrongServerURL
        }
        if self.path != path {
            self.path = path
        }
        
        // UUID
        if uuid.isEmpty {
            uuid = UUID().uuidString
        }

        // File types accepted by the server
        let newFileTypes = fileTypes.isEmpty ? "jpg,jpeg,png,gif" : fileTypes
        if self.fileTypes != newFileTypes {
            self.fileTypes = newFileTypes
        }
        
        // Last time the user used this server
        let lastUsedInterval = lastUsed.timeIntervalSinceReferenceDate
        if self.lastUsed != lastUsedInterval {
            self.lastUsed = lastUsedInterval
        }
    }
    
    
    // MARK: - Cache Management
    public func getAlbumImageCount(inContext taskContext: NSManagedObjectContext) -> String {
        // WAL checkpointing is not controllable ► not an appropriate solution
//        let dataURL = DataDirectories.appGroupDirectory
//        let folderSize = dataURL.folderSize
//        return ByteCountFormatter.string(fromByteCount: Int64(folderSize), countStyle: .file)
        
        // Calculate number of objects in background thread
        var totalCount = LocationProvider().getObjectCount(inContext: taskContext)
        totalCount += AlbumProvider().getObjectCount(inContext: taskContext)
        totalCount += ImageProvider().getObjectCount(inContext: taskContext)
        totalCount += TagProvider().getObjectCount(inContext: taskContext)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: totalCount as NSNumber) ?? "NaN"
    }

    public func getUploadCount(inContext taskContext: NSManagedObjectContext) -> String {
        // Calculate number of objects in background thread
        let uploadCount = UploadProvider().getTotalCount(inContext: taskContext)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: uploadCount as NSNumber) ?? "NaN"
    }

    public func getCacheSize(forImageSizes sizes: Set<pwgImageSize>) -> String {
        var folderSize = UInt64.zero
        let serverUrl = DataDirectories.cacheDirectory.appendingPathComponent(self.uuid)
        sizes.forEach({ size in
            let cacheUrl = serverUrl.appendingPathComponent(size.path)
            if size == .fullRes {
                folderSize += cacheUrl.photoFolderSize
            } else {
                folderSize += cacheUrl.folderSize
            }
        })
        return ByteCountFormatter.string(fromByteCount: Int64(folderSize), countStyle: .file)
    }

    /// Sizes of the cached thumbnails, photos and videos of a server, measured without its managed object
    /// so that they can be measured off the main thread. The folder of the full resolution images, which also
    /// holds the videos, is listed once.
    public static func getCacheSizes(ofServerWithUUID uuid: String, thumbnailSizes: Set<pwgImageSize>,
                                     photoSizes: Set<pwgImageSize>) -> (thumbnails: String, photos: String, videos: String) {
        let serverUrl = DataDirectories.cacheDirectory.appendingPathComponent(uuid)
        var thumbnails = UInt64.zero, photos = UInt64.zero, videos = UInt64.zero
        for size in thumbnailSizes.union(photoSizes) {
            let cacheUrl = serverUrl.appendingPathComponent(size.path)
            var imagesSize = UInt64.zero
            if size == .fullRes {
                let sizes = cacheUrl.photoAndVideoFolderSizes
                imagesSize = sizes.photos
                videos += sizes.videos
            } else {
                imagesSize = cacheUrl.folderSize
            }
            if thumbnailSizes.contains(size) { thumbnails += imagesSize }
            if photoSizes.contains(size) { photos += imagesSize }
        }
        let string = { (size: UInt64) in ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
        return (string(thumbnails), string(photos), string(videos))
    }

    public func getCacheSizeOfVideos() -> String {
        let serverUrl = DataDirectories.cacheDirectory.appendingPathComponent(self.uuid)
        let cacheUrl = serverUrl.appendingPathComponent(pwgImageSize.fullRes.path)
        let folderSize = cacheUrl.videoFolderSize
        return ByteCountFormatter.string(fromByteCount: Int64(folderSize), countStyle: .file)
    }

    public func clearCachedImages(ofSizes sizes: Set<pwgImageSize>, exceptVideos: Bool) {
        let serverUrl = DataDirectories.cacheDirectory.appendingPathComponent(self.uuid)
        sizes.forEach { size in
            let cacheUrl = serverUrl.appendingPathComponent(size.path)
            if size == .fullRes, exceptVideos {
                let contents = try? FileManager.default.contentsOfDirectory(at: cacheUrl, includingPropertiesForKeys: nil)
                let onlyPhotos = (contents ?? []).filter({$0.pathExtension != "mov"})
                onlyPhotos.forEach { photoURL in
                    try? FileManager.default.removeItem(at: photoURL)
                }
            } else {
                try? FileManager.default.removeItem(at: cacheUrl)
            }
        }
    }
    
    public func clearCachedVideos() {
        let serverUrl = DataDirectories.cacheDirectory.appendingPathComponent(self.uuid)
        let cacheUrl = serverUrl.appendingPathComponent(pwgImageSize.fullRes.path)
        let contents = try? FileManager.default.contentsOfDirectory(at: cacheUrl, includingPropertiesForKeys: nil)
        let onlyVideos = (contents ?? []).filter({$0.pathExtension == "mov"})
        onlyVideos.forEach { videoURL in
            try? FileManager.default.removeItem(at: videoURL)
        }
    }
}
