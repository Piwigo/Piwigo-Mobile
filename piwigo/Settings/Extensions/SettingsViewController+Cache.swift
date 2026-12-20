//
//  SettingsViewController+Cache.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 18/02/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

extension SettingsViewController
{
    // MARK: - Image Sizes
    func getThumbnailSizes() -> Set<pwgImageSize> {
        // Album and photo thumbnails
        // Select images whose size is lower than or equal to the default thumbnail sizes
        let allSizes = pwgImageSize.allCases
        let thumbSize = max(AlbumVars.shared.defaultThumbnailSize, AlbumVars.shared.defaultAlbumThumbnailSize)
        return Set(allSizes.filter({$0.rawValue <= thumbSize}))
    }
    
    func getPhotoSizes() -> Set<pwgImageSize> {
        // Album and photo thumbnails
        // Select images whose size is greater than the default thumbnail sizes
        let allSizes = pwgImageSize.allCases
        let thumbSize = max(AlbumVars.shared.defaultThumbnailSize, AlbumVars.shared.defaultAlbumThumbnailSize)
        return Set(allSizes.filter({$0.rawValue > thumbSize}))
    }

    // MARK: - Cached Data
    /// Number of objects in cache, e.g. "12,345 objects"
    func getDataCacheSize(of server: Server) -> String {
        let count = server.getObjectCount(inContext: mainContext)
        return String.localizedStringWithFormat(
            String(localized: "settings_databaseObjects", comment: "%lld objects"), count)
    }

    /// Number of upload requests of the current account and size of their files, e.g. "3 | 120 MB".
    /// The Uploads directory is shared by all servers and accounts: only the files of these requests are measured.
    func getUploadCacheSize(of server: Server) -> String {
        let prefixes = UploadProvider().getFilePrefixes(inContext: mainContext)
        let filesSize = DataDirectories.appUploadsDirectory.folderSize(ofFilesWithPrefixes: prefixes)
        return server.getUploadCount(inContext: mainContext) + " | "
            + ByteCountFormatter.string(fromByteCount: Int64(filesSize), countStyle: .file)
    }
    
    
    // MARK: - Update Cache Cells
    func updateDataCacheCell() {
        let section = SettingsSection.cache.rawValue - (userData.hasUploadRights ? 0 : 1)
        let indexPath = IndexPath(row: 0, section: section)
        if let cell = self.settingsTableView.cellForRow(at: indexPath) as? LabelTableViewCell {
            cell.detailLabel.text = self.dataCacheSize
        }
    }
    
    func updateThumbCacheCell() {
        let section = SettingsSection.cache.rawValue - (userData.hasUploadRights ? 0 : 1)
        let indexPath = IndexPath(row: 1, section: section)
        if let cell = self.settingsTableView.cellForRow(at: indexPath) as? LabelTableViewCell {
            cell.detailLabel.text = self.thumbCacheSize
        }
    }
    
    func updatePhotoCacheCell() {
        let section = SettingsSection.cache.rawValue - (userData.hasUploadRights ? 0 : 1)
        let indexPath = IndexPath(row: 2, section: section)
        if let cell = self.settingsTableView.cellForRow(at: indexPath) as? LabelTableViewCell {
            cell.detailLabel.text = self.photoCacheSize
        }
    }
    
    func updateVideoCacheCell() {
        let section = SettingsSection.cache.rawValue - (userData.hasUploadRights ? 0 : 1)
        let indexPath = IndexPath(row: 3, section: section)
        if let cell = self.settingsTableView.cellForRow(at: indexPath) as? LabelTableViewCell {
            cell.detailLabel.text = self.videoCacheSize
        }
    }
    
    func updateUploadCacheCell() {
        let section = SettingsSection.cache.rawValue - (userData.hasUploadRights ? 0 : 1)
        let indexPath = IndexPath(row: 4, section: section)
        if let cell = self.settingsTableView.cellForRow(at: indexPath) as? LabelTableViewCell {
            cell.detailLabel.text = self.uploadCacheSize
        }
    }
    
    
    // MARK: - Return Clear Cache Alert
    @MainActor
    func getClearCacheAlert() -> UIAlertController {
        let alert = UIAlertController(title: "", message: String(localized: "settings_cacheClearMsg", comment: "Are you sure you want to clear the cache? This will make albums and images take a while to load again."), preferredStyle: .actionSheet)
        let hudTitle = String(localized: "settings_cacheClearing", comment: "Clearing Cache")
        
        var title = unsafe String(format: "%@ (%@)", String(localized: "settings_database", comment: "Data"), dataCacheSize)
        let clearDataAction = UIAlertAction(title: title, style: .default, handler: { action in
            // Display HUD during deletion
            self.navigationController?.showHUD(withTitle: hudTitle)
            
            // Delete all data and directories in foreground queue
            ClearCache.clearData() { [self] in
                DispatchQueue.main.async {
                    // Get server instance
                    if let server = try? ServerProvider().getCurrentServer(inContext: self.mainContext) {
                        // Save cleared cache
                        self.mainContext.saveIfNeeded()

                        // Refresh Settings cell related with data
                        self.dataCacheSize = self.getDataCacheSize(of: server)
                    }
                    
                    // Will fetch all album data recursively when fetching the root album
                    // so that the share extension can present the whole album tree
                    // if user launches a refresh
                    AlbumVars.shared.isFetchingAlbumData = []
                    AlbumVars.shared.fetchAlbumDataRecursively = true
                    
                    // Hide HUD on completion
                    self.navigationController?.hideHUD { [self] in
                        self.removeExtraScenesAndReloadRootAlbum()
                    }
                }
            }
        })
        alert.addAction(clearDataAction)
        
        title = unsafe String(format: "%@ (%@)", String(localized: "settingsHeader_thumbnails", comment: "Thumbnails"), thumbCacheSize)
        let clearThumbCacheAction = UIAlertAction(title: title, style: .default, handler: { action in
            // Display HUD during deletion
            self.navigationController?.showHUD(withTitle: hudTitle)
            
            // Delete album and photo thumbnails in foreground queue
            if let server = try? ServerProvider().getCurrentServer(inContext: self.mainContext) {
                let sizes = self.getThumbnailSizes()
                server.clearCachedImages(ofSizes: sizes, exceptVideos: true)
                
                // Refresh Settings cell
                self.thumbCacheSize = server.getCacheSize(forImageSizes: sizes)
            }
            
            // Hide HUD on completion
            self.navigationController?.hideHUD { }
        })
        alert.addAction(clearThumbCacheAction)
        
        title = unsafe String(format: "%@ (%@)", String(localized: "severalImages", comment: "Photos"), photoCacheSize)
        let clearPhotoCacheAction = UIAlertAction(title: title, style: .default, handler: { action in
            // Display HUD during deletion
            self.navigationController?.showHUD(withTitle: hudTitle)
            
            // Delete high-resolution images in foreground queue
            if let server = try? ServerProvider().getCurrentServer(inContext: self.mainContext) {
                let sizes = self.getPhotoSizes()
                server.clearCachedImages(ofSizes: sizes, exceptVideos: true)
                
                // Refresh photo cache cell
                self.photoCacheSize = server.getCacheSize(forImageSizes: sizes)
            }
            
            // Hide HUD on completion
            self.navigationController?.hideHUD { }
        })
        alert.addAction(clearPhotoCacheAction)
        
        title = unsafe String(format: "%@ (%@)", String(localized: "severalVideos", comment: "Videos"), videoCacheSize)
        let clearVideoCacheAction = UIAlertAction(title: title, style: .default, handler: { action in
            // Display HUD during deletion
            self.navigationController?.showHUD(withTitle: hudTitle)
            
            // Delete high-resolution images in foreground queue
            if let server = try? ServerProvider().getCurrentServer(inContext: self.mainContext) {
                server.clearCachedVideos()
                
                // Refresh video cache cell
                self.videoCacheSize = server.getCacheSizeOfVideos()
            }
            
            // Hide HUD on completion
            self.navigationController?.hideHUD { }
        })
        alert.addAction(clearVideoCacheAction)
        
        if userData.hasUploadRights {
            title = unsafe String(format: "%@ (%@)", String(localized: "UploadRequests_cache", comment: "Uploads"), uploadCacheSize)
            let clearUploadCacheAction = UIAlertAction(title: title, style: .default, handler: { action in
                // Display HUD during deletion
                self.navigationController?.showHUD(withTitle: hudTitle)
                
                // Delete upload data and Uploads/tempporary folders in foreground queue
                ClearCache.clearUploads() {
                    DispatchQueue.main.async {
                        // Get server instance
                        if let server = try? ServerProvider().getCurrentServer(inContext: self.mainContext) {
                            // Save cleared cache
                            self.mainContext.saveIfNeeded()
                            
                            // Refresh upload cache cell
                            self.uploadCacheSize = self.getUploadCacheSize(of: server)
                        }
                        
                        // Hide HUD on completion
                        self.navigationController?.hideHUD { }
                    }
                }
            })
            clearUploadCacheAction.accessibilityIdentifier = "uploadCache"
            alert.addAction(clearUploadCacheAction)
        }
        
        let clearAction = UIAlertAction(title: String(localized: "settings_cacheClearAll", comment: "Clear All"), style: .destructive, handler: { action in
            // Display HUD during deletion
            self.navigationController?.showHUD(withTitle: hudTitle)
            
            // Delete whole cache and folders in foreground queue
            ClearCache.clearData(includingLocations: true) {
                DispatchQueue.main.async {
                    // Get server instance
                    if let server = try? ServerProvider().getCurrentServer(inContext: self.mainContext) {
                        // Save cleared cache
                        self.mainContext.saveIfNeeded()
                        
                        // Clear all image files
                        server.clearCachedImages(ofSizes: Set(pwgImageSize.allCases), exceptVideos: false)
                        
                        // Refresh variables and cells
                        self.dataCacheSize = self.getDataCacheSize(of: server)
                        var sizes = self.getThumbnailSizes()
                        self.thumbCacheSize = server.getCacheSize(forImageSizes: sizes)
                        sizes = self.getPhotoSizes()
                        self.photoCacheSize = server.getCacheSize(forImageSizes: sizes)
                        self.videoCacheSize = server.getCacheSizeOfVideos()
                        self.uploadCacheSize = self.getUploadCacheSize(of: server)
                    }
                    
                    // Will fetch all album data recursively when fetching the root album
                    // so that the share extension can present the whole album tree
                    // if the user refreshes the empty root album
                    AlbumVars.shared.isFetchingAlbumData = []
                    AlbumVars.shared.fetchAlbumDataRecursively = true
                    
                    // Hide HUD on completion
                    self.navigationController?.hideHUD { [self] in
                        self.removeExtraScenesAndReloadRootAlbum()
                    }
                }
            }
        })
        alert.addAction(clearAction)
        
        let dismissAction = UIAlertAction(title: Localized.dismiss, style: .cancel, handler: nil)
        alert.addAction(dismissAction)
        
        return alert
    }
    
    @MainActor
    private func removeExtraScenesAndReloadRootAlbum() {
        // Get all scenes
        var connectedScenes = UIApplication.shared.connectedScenes
        
        // Disconnect inactive scenes
        let scenesInBackground = connectedScenes
            .filter({[.background, .unattached, .foregroundInactive].contains($0.activationState)})
        for scene in scenesInBackground {
            UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
            connectedScenes.remove(scene)
        }
        
        // Clear external displays
        var externalScenes = [UIScene]()
        if #available(iOS 16.0, *) {
            externalScenes = connectedScenes.filter({$0.session.role == .windowExternalDisplayNonInteractive})
        } else {
            // Fallback to previous versions
            externalScenes = connectedScenes.filter({$0.session.role == .windowExternalDisplay})
        }
        externalScenes.forEach { scene in
            if let scene = scene as? UIWindowScene,
               let imageVC = scene.rootViewController() as? ExternalDisplayViewController {
                imageVC.imageData = nil
                imageVC.imageView.image = nil
                imageVC.video = nil
            }
        }
        
        // Get scene displaying settings
        let settingsScene = connectedScenes.first { scene in
            if let window = (scene.delegate as? SceneDelegate)?.window,
               let topMostVC = window.windowScene?.topMostViewController(),
               topMostVC is SettingsViewController {
                return true
            }
            return false
        }
        
        // Remove scenes except the one presenting the settings
        guard let settingsScene else { return }
        connectedScenes.forEach { scene in
            if scene !== settingsScene  {
                UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
                connectedScenes.remove(scene)
            }
        }
        
        // Refresh the root album
        if let window = (connectedScenes.first?.delegate as? SceneDelegate)?.window,
           let rootVC = window.windowScene?.rootViewController() {
            for child in rootVC.children {
                if let albumVC = child as? AlbumViewController {
                    if albumVC.categoryId == Int32.zero {
                        albumVC.resetPredicatesAndPerformFetch()
                    } else {
                        albumVC.dismiss(animated: false)
                    }
                }
            }
        }
    }
}
