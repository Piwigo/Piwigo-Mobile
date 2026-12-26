//
//  AppDelegate+Screenshots.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 26/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

#if DEBUG && targetEnvironment(simulator)
import Foundation
import notify

import PwgKit
import PwgCacheKit

/// Darwin notifications exchanged with the UI tests, which run in another process.
/// The same names are defined in PwgScreenshots.swift.
private let pwgScreenshotsRefreshCache = "org.piwigo.screenshots.refreshCache"
private let pwgScreenshotsRefreshFailed = "org.piwigo.screenshots.refreshCache.failed"
private let pwgScreenshotsRefreshFinished = "org.piwigo.screenshots.refreshCache.finished"

extension AppDelegate
{
    // MARK: - Screenshots | Cache Refresh
    /* Background tasks are not available in the simulator. The UI tests producing the screenshots
       therefore ask the app to perform the same work while it is active, one step after the other:
       - refresh the data of all albums (see AppDelegate+AlbumRefresh),
       - list the images of the albums whose images were never fetched (see AppDelegate+ImageListing),
       - fetch the details of the images in cache (see AppDelegate+ImageInfos).
     */
    func registerScreenshotsCacheRefresh() {
        var token: Int32 = 0
        let status = unsafe notify_register_dispatch(pwgScreenshotsRefreshCache, &token, .main) { @Sendable _ in
            Task { @MainActor in
                let success = await self.refreshCacheForScreenshots()
                if success == false {
                    _ = unsafe notify_post(pwgScreenshotsRefreshFailed)
                }
                _ = unsafe notify_post(pwgScreenshotsRefreshFinished)
            }
        }
        if status != 0 {    // i.e. NOTIFY_STATUS_OK
            AppDelegate.logger.notice("Screenshots: could not register the cache refresh (status \(status)).")
        }
    }

    private func refreshCacheForScreenshots() async -> Bool {
        // Don't use the cache during a migration
        if CacheVars.shared.isMigrationRunning {
            AppDelegate.logger.notice("Screenshots: cache not refreshed because a migration is ongoing.")
            return false
        }

        // Let the album view finish fetching its data (30 s at most)
        /// The listing would otherwise leave out the album being fetched.
        for _ in 0..<60 where AlbumVars.shared.isFetchingAlbumData.isEmpty == false {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }

        // Each step relies on the data cached by the previous one
        guard await refreshAlbumData(),
              await listImagesOfAlbumsMissingImages(),
              await fetchImageDetails()
        else {
            AppDelegate.logger.notice("Screenshots: failed to refresh the cache.")
            return false
        }
        AppDelegate.logger.notice("Screenshots: cache refreshed with success.")
        return true
    }
}
#endif
