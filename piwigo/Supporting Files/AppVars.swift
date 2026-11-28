//
//  AppVars.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 01/06/2021.
//  Copyright © 2021 Piwigo.org. All rights reserved.
//
// A UserDefaultsManager subclass that persists app settings.

import Foundation
import UIKit
import PwgKit

// Mark AppVars as Sendable since Apple documents UserDefaults as thread-safe
final class AppVars: @unchecked Sendable {
        
    // Singleton
    static let shared = AppVars()
    
    // Remove deprecated stored objects if needed
    init() {
        // Deprecated data?
        let deprecatedKeys = ["memoryCache",
                              "diskCache",
                              "switchPaletteThreshold"]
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
    // Application variables stored in UserDefaults / Standard
    /// — Clear clipboard after delay option (never by default)
    @UserDefault("clearClipboardDelay", defaultValue: pwgClearClipboard.never.rawValue)
    var clearClipboardDelay: Int
    
    /// - Remember which help views were watched
    @UserDefault("didWatchHelpViews", defaultValue: 0b00000000_00000000)
    var didWatchHelpViews: UInt16
    
    /// - Remember when the last help view was presented
    @UserDefault("dateOfLastHelpView", defaultValue: Date.distantPast.timeIntervalSinceReferenceDate)
    var dateOfLastHelpView: TimeInterval
    
    /// - Request help for translating Piwigo once a month max
    let pwgOneMonth: TimeInterval = 31.0 * 24.0 * 60.0 * 60.0     // i.e. 31 days
    @UserDefault("dateOfLastTranslationRequest", defaultValue: Date.timeIntervalSinceReferenceDate)
    var dateOfLastTranslationRequest: TimeInterval
    
    /// - Remember for which version the What's New in Piwigo view was presented
    @UserDefault("didShowWhatsNewAppVersion", defaultValue: "2.12.7")
    var didShowWhatsNewAppVersion: String
    
    /// - Remember when the first '-opt' cached image was produced with version 3.2.3
    @UserDefault("dateOfFirstOptImageV323", defaultValue: Date.distantFuture.timeIntervalSinceReferenceDate)
    var dateOfFirstOptImageV323: TimeInterval
    
    /// - Remember when the App Store was last queried for a new version (once a day max)
    @UserDefault("dateOfLastUpdateCheck", defaultValue: Date.distantPast.timeIntervalSinceReferenceDate)
    var dateOfLastUpdateCheck: TimeInterval
    
    /// - Remember the latest version found on the App Store, its product page and the iOS version it requires
    @UserDefault("latestStoreVersion", defaultValue: "")
    var latestStoreVersion: String
    @UserDefault("latestStoreURL", defaultValue: "")
    var latestStoreURL: String
    @UserDefault("latestStoreMinimumOS", defaultValue: "")
    var latestStoreMinimumOS: String
    
    /// - Remember for which App Store version the user was invited to update the app
    @UserDefault("lastInvitedStoreVersion", defaultValue: "")
    var lastInvitedStoreVersion: String
    
    
    // MARK: - Vars in UserDefaults / App Group
    // Application variables stored in UserDefaults / App Group
    /// - None
    
    
    // MARK: - Vars in Memory
    // Application variables kept in memory
    /// - App Lock status
    var isAppUnlocked: Bool = false
    
    /// - Number of albums in cache (excepted smart albums) calculated before connecting other scenes
    var nberOfAlbumsInCache: Int = 0
    
    /// - Flag indicating if an external display is connected
    var inSingleDisplayMode: Bool = true
    
    /// - Remember the latest recursive album data fetch
    var dateOfLatestRecursiveAlbumDataFetch = Date.distantPast
    
    /// - To remember the natural scale associated with the integrated screen for future initialisations
    var currentDeviceScale = CGFloat.zero
}
