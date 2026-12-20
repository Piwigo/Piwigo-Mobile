//
//  AlbumVars.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 25/05/2021.
//  Copyright © 2021 Piwigo.org. All rights reserved.
//
// A UserDefaultsManager subclass that persists album settings.

import Foundation
import UIKit
import PwgKit

// Mark AlbumVars as Sendable since Apple documents UserDefaults as thread-safe
// and pwgImageSize, pwgImageSort, pwgImageGroup are Sendable
final class AlbumVars: @unchecked Sendable {
        
    // Singleton
    static let shared = AlbumVars()
    
    // Remove deprecated stored objects if needed
    init() {
        // Deprecated data?
        let deprecatedKeys = ["recentPeriod"]
        for key in deprecatedKeys {
            if UserDefaults.standard.object(forKey: key) != nil {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        if let defaultSort = UserDefaults.standard.object(forKey: "defaultSort") {
            UserDefaults.standard.removeObject(forKey: "defaultSort")
            if UserDefaults.standard.object(forKey: "defaultSortRaw") == nil {
                UserDefaults.standard.set(defaultSort, forKey: "defaultSortRaw")
            }
        }
//        if let _ = UserDefaults.dataSuite.object(forKey: "test") {
//            UserDefaults.dataSuite.removeObject(forKey: "test")
//        }
    }

    // MARK: - Vars in UserDefaults / Standard
    // Album variables stored in UserDefaults / Standard
    /// - Default root album, 0 by default
    @UserDefault("defaultCategory", defaultValue: Int32.zero)
    var defaultCategory: Int32

    /// - Default album thumbnail size determined from the available image sizes to present 144x144 pixel thumbnails
    @UserDefault("defaultAlbumThumbnailSize", defaultValue: -1)
    var defaultAlbumThumbnailSize: Int16
    
    /// - Display album description in collection views
    @UserDefault("displayAlbumDescriptions", defaultValue: false)
    var displayAlbumDescriptions: Bool

    /// - Display the description of the current album at the top of its view
    @UserDefault("displayAlbumDescriptionHeader", defaultValue: true)
    var displayAlbumDescriptionHeader: Bool

    /// - Default image sort option
    @UserDefault("defaultSortRaw", defaultValue: pwgImageSort.albumDefault.rawValue)
    private var defaultSortRaw: Int16
    var defaultSort: pwgImageSort {
        get { return pwgImageSort(rawValue: defaultSortRaw) ?? .albumDefault }
        set(value) {
            if pwgImageSort.allCases.contains(value) {
                defaultSortRaw = value.rawValue
            }
        }
    }

    /// - Default grouping option when sorting images by date
    @UserDefault("defaultGroupRaw", defaultValue: pwgImageGroup.none.rawValue)
    private var defaultGroupRaw: Int16
    var defaultGroup: pwgImageGroup {
        get { return pwgImageGroup(rawValue: defaultGroupRaw) ?? .none }
        set(value) {
            if pwgImageGroup.allCases.contains(value) {
                defaultGroupRaw = value.rawValue
            }
        }
    }

    /// - Display images titles in collection views
    @UserDefault("displayImageTitles", defaultValue: true)
    var displayImageTitles: Bool

    /// - Image thumbnail size determined from the available image sizes
    @UserDefault("defaultThumbnailSize", defaultValue: -1)
    var defaultThumbnailSize: Int16

    /// - Number of images per row in portrait mode
    /// UIDevice.current is main-actor isolated: the hardware model tells iPhones apart instead.
    @UserDefault("thumbnailsPerRowInPortrait",
                 defaultValue: ["iPhone", "iPod"].contains(where: UIDevice.machineIdentifier.hasPrefix) ? 4 : 6)
    var thumbnailsPerRowInPortrait: Int

    /// - Seconds taken by this device to prepare the map for one photo, measured at the last opening (0 if unknown)
    @UserDefault("mapSecondsPerPhoto", defaultValue: 0.0)
    var mapSecondsPerPhoto: Double


    // MARK: - Vars in UserDefaults / App Group
    // Album variables stored in UserDefaults / App Group
    /// - None


    // MARK: - Constants and Vars in Memory
    // Album cell constants
    let kAlbumCellSpacing = CGFloat(8)               // Horizontal spacing between album cells
    let kAlbumCellVertSpacing = CGFloat(8)           // Vertical spacing between album cells
    let kAlbumMarginsSpacing = CGFloat(4)            // Left and right margins for albums
    
    // Image cell constants
    let kImageCellSpacing4iPhone = CGFloat(1)        // Spacing between images (horizontally and vertically)
    let kImageCellHorSpacing4iPad = CGFloat(8)
    let kImageCellHorSpacing4iPadPopup = CGFloat(1)
    let kImageCellVertSpacing4iPad = CGFloat(8)
    let kImageCellVertSpacing4iPadPopup = CGFloat(1)
    // let kImageMarginsSpacing = CGFloat(0)            // Left and right margins for images
    let kThumbnailFileSize = CGFloat(144)            // Default Piwigo thumbnail file size
    
    let kImageDetailsCellSpacing = CGFloat(8)        // Spacing between image details cells
    let kImageDetailsMarginsSpacing = CGFloat(16)    // Left and right margins for image details cells

    // Album variables kept in memory
    /// - To remember which album data is being fetched
    var isFetchingAlbumData = Set<Int32>()

    /// - To fetch all album data recursively when fetching the root album after a successful login
    ///   (keeps the album cache complete for e.g. the share extension)
    var fetchAlbumDataRecursively = false

    /// - To remember whether the ShareAlbum plugin accepts this user, who must be an administrator
    ///   or a member of the "sharealbum_powerusers" group. The plugin offers no method telling
    ///   this beforehand, so the first sharealbum.getList of the session is the probe:
    ///   nil until it has run, then true, or false when it was rejected with a 403 error.
    ///   Not persisted because the right can be revoked on the server at any time.
    var canShareAlbums: Bool? = nil

    /// - To remember how much the shared albums were visited, as returned by the last
    ///   sharealbum.getList or sharealbum.getInfo. Only used to inform the user before he
    ///   invalidates a link, so these counters are not stored in cache: they change on every
    ///   anonymous visit and are refreshed each time an album appears (see fetchShareOfAlbum).
    var shareVisits = [Int32: ShareVisits]()
}


/// How much a shared album was visited by people having no Piwigo account.
struct ShareVisits: Sendable {
    let count: Int64                    // Number of visits since the share was created
    let lastVisit: TimeInterval?        // nil when the album was never visited
}
