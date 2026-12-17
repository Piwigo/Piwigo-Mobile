//
//  CacheVars.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 06/06/2021.
//  Copyright © 2021 Piwigo.org. All rights reserved.
//

import Foundation
import PwgKit

// Mark CacheVars as Sendable since Apple documents UserDefaults as thread-safe
public class CacheVars: @unchecked Sendable {
    
    // Singleton
    public static let shared = CacheVars()
    
    // Remove deprecated stored objects if needed
    init() {
        // Deprecated data?
        let deprecatedKeys = ["couldNotMigrateCoreDataStore"]
        for key in deprecatedKeys {
            if UserDefaults.standard.object(forKey: key) != nil {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
//        if let _ = UserDefaults.dataSuite.object(forKey: "test") {
//            UserDefaults.dataSuite.removeObject(forKey: "test")
//        }
    }
    
    // MARK: - Vars in UserDefaults / Standard
    // Data cache variables stored in UserDefaults / Standard
    /// None
    
    
    // MARK: - Vars in UserDefaults / App Group
    // Variables stored in UserDefaults / App Group
    /// - List of albums recently visited / used
    @UserDefault("recentCategories", defaultValue: "0", userDefaults: UserDefaults.dataSuite)
    public var recentCategories: String
    
    /// - Maximum number of recent abums  presented to the user
    @UserDefault("maxNberRecentCategories", defaultValue: 5, userDefaults: UserDefaults.dataSuite)
    public var maxNberRecentCategories: Int
    
    /// - Date of the last recursive fetch of all album data, in seconds since reference date
    ///   (exploited to keep album data available to the share extension by refreshing them once a day)
    @UserDefault("dateOfLastAlbumRefresh", defaultValue: TimeInterval.zero, userDefaults: UserDefaults.dataSuite)
    public var dateOfLastAlbumRefresh: TimeInterval

    /// - Whether the images in cache have the uuid derived from their server and Piwigo ID
    ///   (set once by ImageIdentityMigration, introduced in v4.5)
    @UserDefault("didDeriveImageUUIDs", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var didDeriveImageUUIDs: Bool

    /// - Whether the details of images in cache should be fetched by the background task 'imageInfos'.
    ///   Set when images are listed by the background task 'imageListing' or uploaded,
    ///   see ImageProvider.didAddImages(),
    ///   and at logout because the next account may have images without details.
    ///   Reset by the background task once no image is left without details.
    @UserDefault("shouldFetchImageDetails", defaultValue: true, userDefaults: UserDefaults.dataSuite)
    public var shouldFetchImageDetails: Bool

    
    // MARK: - Vars in Memory
    // Variables kept in memory
    /// To prevent Core Data usage until the database migration is finished.
    public var isMigrationRunning: Bool = false
}
