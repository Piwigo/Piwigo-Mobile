//
//  LocalAlbumsProvider.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 26/04/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import Foundation
import Photos
import PwgKit
import PwgAPIKit

enum LocalAlbumType {
    case pasteboard
    case localAlbums, eventsAlbums, syncedAlbums
    case facesAlbums, sharedAlbums, mediaTypes
    case otherAlbums
}

@MainActor
@objc protocol LocalAlbumsProviderDelegate: NSObjectProtocol {
    func didChangePhotoLibrary()
}

/// Provides the albums of the Photo Library on the main actor.
/// The albums are fetched and filtered away from the main thread, one update after the other,
/// and the results replace those read by the table view once they are ready.
@MainActor
final class LocalAlbumsProvider: NSObject, PHPhotoLibraryChangeObserver {

    // Singleton
    static let shared = LocalAlbumsProvider()
    
    // MARK: Properties
    private(set) var didFetchAssetCollections: Bool = false
    var includingEmptyAlbums = false
    private var albums = LocalAlbumsFetch()
    private var lastUpdate: Task<Void, Never>?

    var localAlbums: [PHAssetCollection]  { albums.localAlbums }
    var eventsAlbums: [PHAssetCollection] { albums.eventsAlbums }
    var syncedAlbums: [PHAssetCollection] { albums.syncedAlbums }
    var facesAlbums: [PHAssetCollection]  { albums.facesAlbums }
    var sharedAlbums: [PHAssetCollection] { albums.sharedAlbums }
    var mediaTypes: [PHAssetCollection]   { albums.mediaTypes }
    var otherAlbums: [PHAssetCollection]  { albums.otherAlbums }
    
    /**
     A delegate to give consumers a chance to update
     the user interface when content changes.
     */
    @objc weak var fetchedLocalAlbumsDelegate: (any LocalAlbumsProviderDelegate)?
    
    
    // MARK: - Fetch Local Albums
    /// Fetches and filters the albums of the Photo Library in the background
    func fetchAssetCollections() async {
        let includingEmptyAlbums = self.includingEmptyAlbums
        await update { _ in
            var albums = LocalAlbumsFetch.fetched()
            albums.filter(includingEmptyAlbums: includingEmptyAlbums)
            return albums
        }.value
        
        // Register Photo Library changes once albums were fetched
        if didFetchAssetCollections == false {
            didFetchAssetCollections = true
            PHPhotoLibrary.shared().register(self)
        }
    }
    
    /// Computes new albums from the current ones in the background, after the previous update
    /// is over so that changes of the Photo Library apply to the fetch results they refer to.
    @discardableResult
    private func update(_ work: @escaping @Sendable (LocalAlbumsFetch) -> LocalAlbumsFetch) -> Task<Void, Never> {
        let previousUpdate = lastUpdate
        let task = Task {
            await previousUpdate?.value
            let current = albums
            albums = await Task.detached(priority: .userInitiated) {
                work(current)
            }.value
        }
        lastUpdate = task
        return task
    }
    
    deinit {
        // Unregister Photo Library changes
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    
    // MARK: - Changes occured in the Photo library
    /// PhotoKit calls this method on a background queue, in the order of the changes.
    /// The main queue keeps this order when the updates are queued.
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let includingEmptyAlbums = self.includingEmptyAlbums
                let task = self.update { current in
                    var albums = current
                    albums.apply(changeInstance)
                    albums.filter(includingEmptyAlbums: includingEmptyAlbums)
                    return albums
                }
                Task {
                    // Reload LocalAlbumsTableView
                    await task.value
                    self.fetchedLocalAlbumsDelegate?.didChangePhotoLibrary()
                }
            }
        }
    }

    
    
    // MARK: - Data Source Utilities
    func titleForHeaderInSectionOf(albumType: LocalAlbumType) -> String {
        var title: String
        switch albumType {
        case .pasteboard:
            return ""
        case .localAlbums:
            title = String(localized: "categoryUpload_LocalAlbums", comment: "Local Albums")
        case .eventsAlbums:
            title = String(localized: "categoryUpload_syncedEvents", comment: "iPhoto Events")
        case .syncedAlbums:
            title = String(localized: "categoryUpload_syncedAlbums", comment: "iPhoto Albums")
        case .facesAlbums:
            title = String(localized: "categoryUpload_syncedFaces", comment: "iPhoto Faces")
        case .sharedAlbums:
            title = String(localized: "categoryUpload_sharedAlbums", comment: "Shared Albums")
        case .mediaTypes:
            title = String(localized: "categoryUpload_mediaTypes", comment: "Media Types")
        case .otherAlbums:
            title = String(localized: "categoryUpload_otherAlbums", comment: "Other Albums")
        }
        return title
    }

    func titleForFooterInSectionOf(albumType: LocalAlbumType) -> String {
        // Set footer
        var count = 0
        switch albumType {
        case .pasteboard:
            return ""
        case .localAlbums:
            count = localAlbums.count
        case .eventsAlbums:
            count = eventsAlbums.count
        case .syncedAlbums:
            count = syncedAlbums.count
        case .facesAlbums:
            count = facesAlbums.count
        case .sharedAlbums:
            count = sharedAlbums.count
        case .mediaTypes:
            count = mediaTypes.count
        case .otherAlbums:
            count = otherAlbums.count
        }
        return Localized.albumCount(count)
    }
}


// MARK: - Fetch Results
/// Fetch results of the Photo Library and the albums presented, computed away from the main thread
struct LocalAlbumsFetch: Sendable {
    // Albums presented
    var localAlbums  = [PHAssetCollection]()
    var eventsAlbums = [PHAssetCollection]()
    var syncedAlbums = [PHAssetCollection]()
    var facesAlbums = [PHAssetCollection]()
    var sharedAlbums = [PHAssetCollection]()
    var mediaTypes = [PHAssetCollection]()
    var otherAlbums = [PHAssetCollection]()
    
    // Smart albums
//    var genericAlbum: PHFetchResult<PHAssetCollection>!
    private var panoramasAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var videosAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var favoritesAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var timeLapsesAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var allHiddenAlbum: PHFetchResult<PHAssetCollection> = .init()
//    private var recentlyAddedAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var burstsAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var slowmoAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var userLibraryAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var selfPortraitsAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var screenshotsAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var depthEffectAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var livePhotosAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var animatedAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var longExposuresAlbum:PHFetchResult<PHAssetCollection> = .init()
    private var cinematicAlbum:PHFetchResult<PHAssetCollection> = .init()
    
    // Local albums
    private var regularAlbums: PHFetchResult<PHAssetCollection> = .init()
    private var syncedEvent: PHFetchResult<PHAssetCollection> = .init()
    private var syncedFaces: PHFetchResult<PHAssetCollection> = .init()
    private var syncedAlbum: PHFetchResult<PHAssetCollection> = .init()
    private var importedAlbums: PHFetchResult<PHAssetCollection> = .init()
    
    // Cloud alums
//    private var CloudMyPhotoStream: PHFetchResult<PHAssetCollection> = .init()
    private var CloudShared: PHFetchResult<PHAssetCollection> = .init()
    
    
    // MARK: - Fetch
    /// Fetches Photo Library albums (slow, not to be called on the main thread)
    static func fetched() -> LocalAlbumsFetch {
        var albums = LocalAlbumsFetch()
        /**
         Smart Album Types
        */
        // Smart albums of no more specific subtype
//        genericAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumGeneric, options: nil)
        
        // Smart album that groups all panorama photos in the photo library
        albums.panoramasAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumPanoramas, options: nil)
        
        // Smart album that groups all video assets in the photo library
        albums.videosAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumVideos, options: nil)
        
        // Smart album that groups all assets that the user has marked as favorites
        albums.favoritesAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil)
        
        // Smart album that groups all time-lapse videos in the photo library
        albums.timeLapsesAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumTimelapses, options: nil)
        
        // Smart album that groups all assets hidden from the Moments view in the Photos app
        albums.allHiddenAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumAllHidden, options: nil)
        
        // Smart album that groups assets that were recently added to the photo library
//        recentlyAddedAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumRecentlyAdded, options: nil)
        
        // Smart album that groups all burst photo sequences in the photo library
        albums.burstsAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumBursts, options: nil)
        
        // Smart album that groups all Slow-Mo videos in the photo library
        albums.slowmoAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumSlomoVideos, options: nil)
        
        // Smart album that groups all assets that originate in the user’s own library
        albums.userLibraryAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumUserLibrary, options: nil)
        
        // Smart album that groups all photos and videos captured using the device’s front-facing camera
        albums.selfPortraitsAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumSelfPortraits, options: nil)
        
        // Smart album that groups all images captured using the device’s screenshot function
        albums.screenshotsAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumScreenshots, options: nil)
        
        // Smart album that groups all images captured using the Depth Effect camera mode on compatible devices
        albums.depthEffectAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumDepthEffect, options: nil)
        
        // Smart album that groups all Live Photo assets
        albums.livePhotosAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumLivePhotos, options: nil)
        
        // Smart album that groups all image animation assets
        albums.animatedAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumAnimated, options: nil)

        // Smart album that groups all Live Photo assets where the Long Exposure variation is enabled
        albums.longExposuresAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumLongExposures, options: nil)
        
        // A Smart Album that groups all cinematic photo assets
        albums.cinematicAlbum = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumCinematic, options: nil)
        
        /**
         User Album Types
        */
        // Albums created in Photos
        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: #keyPath(PHAssetCollection.localizedTitle), ascending: true)]
        albums.regularAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: fetchOptions)
        
        // Events synced to the device from iPhoto
        albums.syncedEvent = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumSyncedEvent, options: fetchOptions)

        // Faces group synced to the device from iPhoto
        albums.syncedFaces = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumSyncedFaces, options: fetchOptions)

        // Albums synced to the device from iPhoto
        albums.syncedAlbum = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumSyncedAlbum, options: fetchOptions)

        // Albums imported from a camera or external storage
        albums.importedAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumImported, options: fetchOptions)

        /**
         Cloud Album Types
        */
        // User’s personal My Photo Stream album (since iOS 13, limited to low-resolution)
        // See https://github.com/Piwigo/Piwigo/issues/1163
//        CloudMyPhotoStream = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumMyPhotoStream, options: nil)

        // iCloud Shared Photo Stream albums.
        albums.CloudShared = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: fetchOptions)

        return albums
    }

    
    // MARK: - Filter
    /**
     Filters the local albums from the Photo Library
     Empty albums are not presented, left albums are sorted by localized title
    */
    mutating func filter(includingEmptyAlbums: Bool) {
        // Local albums
        // Library, photo stream and favorites at the top
//        var localAlbums = collections(in: [userLibraryAlbum, CloudMyPhotoStream, favoritesAlbum].compactMap { $0 }, includingEmptyAlbums: includingEmptyAlbums)
        let regular = collections(in: [regularAlbums].compactMap { $0 }, includingEmptyAlbums: includingEmptyAlbums)
        localAlbums = collections(in: [userLibraryAlbum, favoritesAlbum].compactMap { $0 }, includingEmptyAlbums: includingEmptyAlbums)
        // Followed by albums created in Photos
        if regular.count > 0 { localAlbums.append(contentsOf: regular) }
        
        // Synced events
        eventsAlbums = collections(in: [syncedEvent].compactMap { $0 }, includingEmptyAlbums: includingEmptyAlbums)

        // Synced albums
        syncedAlbums = collections(in: [syncedAlbum].compactMap { $0 }, includingEmptyAlbums: includingEmptyAlbums)

        // Synced faces
        facesAlbums = collections(in: [syncedFaces].compactMap { $0 }, includingEmptyAlbums: includingEmptyAlbums)

        // Shared albums
        sharedAlbums = collections(in: [CloudShared].compactMap { $0 }, includingEmptyAlbums: includingEmptyAlbums)

        // Media types (selection of smart albums)
        mediaTypes = collections(in: [videosAlbum, selfPortraitsAlbum,
                                                      livePhotosAlbum, depthEffectAlbum,
                                                      panoramasAlbum, timeLapsesAlbum,
                                                      slowmoAlbum, burstsAlbum, cinematicAlbum,
                                                      longExposuresAlbum, screenshotsAlbum,
                                                      animatedAlbum].compactMap { $0 }, includingEmptyAlbums: includingEmptyAlbums)

        // Other albums
        otherAlbums = collections(in: [allHiddenAlbum, importedAlbums].compactMap { $0 }, includingEmptyAlbums: includingEmptyAlbums)
    }
    
    private func collections(in fetchedAssetCollections: [PHFetchResult<PHAssetCollection>],
                             includingEmptyAlbums: Bool) -> [PHAssetCollection] {
        // Fetch assets to determine non-empty collections
//        let start = CFAbsoluteTimeGetCurrent()
        var collections = [PHAssetCollection]()

        // Fetch first image in each collection to reject empty collections
        // Concurrent loop is not feasible as the array size depends on the number of left collections
        let fetchOptions = PHFetchOptions()
        fetchOptions.fetchLimit = 1
        for fetchResult in fetchedAssetCollections {
            // Keep only non-empty albums
            unsafe fetchResult.enumerateObjects { (collection, _, _) in
                if includingEmptyAlbums ||
                    PHAsset.fetchAssets(in: collection, options: fetchOptions).count > 0 {
                    collections.append(collection)
                }
            }
        }
        
//        let diff = (CFAbsoluteTimeGetCurrent() - start)*1000
//        debugPrint("••> Took \(diff) ms to filter albums")
        return collections
    }

    
    // MARK: - Changes
    /// Replaces the fetch results modified by a change of the Photo Library
    mutating func apply(_ changeInstance: PHChange) {
        // Check each of the fetches for changes,
        // and update the cached fetch results, and reload the table sections to match.
//        if let changeDetails = changeInstance.changeDetails(for: genericAlbum) {
//            genericAlbum = changeDetails.fetchResultAfterChanges
//        }

        if let changeDetails = changeInstance.changeDetails(for: panoramasAlbum) {
            panoramasAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: videosAlbum) {
            videosAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: favoritesAlbum) {
            favoritesAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: timeLapsesAlbum) {
            timeLapsesAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: allHiddenAlbum) {
            allHiddenAlbum = changeDetails.fetchResultAfterChanges
        }

//        if let changeDetails = changeInstance.changeDetails(for: recentlyAddedAlbum) {
//            recentlyAddedAlbum = changeDetails.fetchResultAfterChanges
//        }

        if let changeDetails = changeInstance.changeDetails(for: burstsAlbum) {
            burstsAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: slowmoAlbum) {
            slowmoAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: userLibraryAlbum) {
            userLibraryAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: selfPortraitsAlbum) {
            selfPortraitsAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: screenshotsAlbum) {
            screenshotsAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: depthEffectAlbum) {
            depthEffectAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: livePhotosAlbum) {
            livePhotosAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: animatedAlbum) {
            animatedAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: longExposuresAlbum) {
            longExposuresAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: regularAlbums) {
            regularAlbums = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: syncedEvent) {
            syncedEvent = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: syncedFaces) {
            syncedFaces = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: syncedAlbum) {
            syncedAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: cinematicAlbum) {
            cinematicAlbum = changeDetails.fetchResultAfterChanges
        }

        if let changeDetails = changeInstance.changeDetails(for: importedAlbums) {
            importedAlbums = changeDetails.fetchResultAfterChanges
        }
        
//        if let changeDetails = changeInstance.changeDetails(for: CloudMyPhotoStream) {
//            CloudMyPhotoStream = changeDetails.fetchResultAfterChanges
//        }

        if let changeDetails = changeInstance.changeDetails(for: CloudShared) {
            CloudShared = changeDetails.fetchResultAfterChanges
        }
    }
}
