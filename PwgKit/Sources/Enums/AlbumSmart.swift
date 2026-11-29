//
//  AlbumSmart.swift
//  PwgKit
//
//  Created by Eddy Lelièvre-Berna on 23/10/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import Foundation

// MARK: - Album Sort Types
public enum pwgSmartAlbum: Int32, Sendable {
    case root      = 0          // Root album
    case search    = -1         // Search
    case visits    = -2         // Most visited
    case best      = -3         // Best rated
    case recent    = -4         // Recent photos
    case favorites = -5         // Favorites
    case orphans   = -6         // Photos of the map belonging to no album
    case tagged    = -10        // Tagged photos (offset applied to tag ID)
}

// When adopting iOS 16 as minimum target, migrate to LocalizedStringResource()
extension pwgSmartAlbum {
    public var name: String {
        switch self {
        case .root:
            return String(localized: "categorySelection_root", bundle: .pwgKit,
                          comment: "Root Album")
        case .search:
            return ""
        
        case .visits:
            return String(localized: "categoryDiscoverVisits_title", bundle: .pwgKit,
                          comment: "Most visited")
        case .best:
            return String(localized: "categoryDiscoverBest_title", bundle: .pwgKit,
                          comment: "Best rated")
        case .recent:
            return String(localized: "categoryDiscoverRecent_title", bundle: .pwgKit,
                          comment: "Recent photos")
        case .favorites:
            return String(localized: "categoryDiscoverFavorites_title", bundle: .pwgKit,
                          comment: "My Favorites")
        case .orphans:
            return String(localized: "categoryDiscoverOrphans_title", bundle: .pwgKit,
                          comment: "Orphans")
        case .tagged:
            return String(localized: "categoryDiscoverTagged_title", bundle: .pwgKit,
                          comment: "Tagged")
        }
    }
}
