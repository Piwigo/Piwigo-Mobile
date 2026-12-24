//
//  AlbumViewController+Delete.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 06/05/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

extension AlbumViewController
{
    // MARK: - Delete Bar Button
    func getDeleteBarButton() -> UIBarButtonItem {
        return UIBarButtonItem.deleteImageButton(self, action: #selector(deleteSelection))
    }

    
    // MARK: - Delete or Remove Images
    @MainActor
    @objc func deleteSelection() {
        initSelection(ofImagesWithIDs: selectedImageIDs, beforeAction: .delete, contextually: false)
    }

    @MainActor
    func askDeleteConfirmation(forImagesWithID imageIDs: Set<Int64>, contextually: Bool) {
        // Who added the images is now known: can the user delete all of them?
        /// Community users can only delete the images they have uploaded
        let imagesToDelete = (images.fetchedObjects ?? []).filter({ imageIDs.contains($0.pwgID) })
        let addedByIDs = Set(imagesToDelete.map({ $0.addedBy }))
        if imagesToDelete.isEmpty ||
            userData.hasEditRights(forImagesAddedToAlbum: categoryId, byUserWithIDs: addedByIDs) == false {
            if contextually {
                setEnableStateOfButtons(true)
            } else {
                updateBarsInSelectMode()
            }
            return
        }
        
        // Split orphaned and non-orphaned images
        var toRemove = Set<Image>()
        var toDelete = Set<Image>()
        for image in imagesToDelete {
            if image.albumsOfCurrentUser.filter({$0.pwgID > 0}).count == 1 {
                toDelete.insert(image)
            } else {
                toRemove.insert(image)
            }
        }
        let totalNberToDelete = toDelete.count + toRemove.count

        // We cannot propose to remove images from a smart album
        // and only admins can remove images from an album
        if albumData.pwgID < 0 || userData.hasAdminRights == false {
            toDelete.formUnion(toRemove)
            toRemove = []
        }
        
        // Ask if the user really wants to delete these images?
        var msg = "";
        if totalNberToDelete > 1 {
            msg = String.localizedStringWithFormat(String(localized: "deleteSeveralImages_message", comment: "Are you sure you want to delete the selected %@ photos/videos?"), NSNumber(value: totalNberToDelete))
        } else if let imageData = toDelete.first, imageData.isVideo {
            msg = String(localized: "deleteSingleVideo_message", comment: "Are you sure you want to delete this video? This cannot be undone!")
        } else {
            msg = String(localized: "deleteSingleImage_message", comment: "Are you sure you want to delete this image? This cannot be undone!")
        }
        let alert = UIAlertController(title: nil, message: msg, preferredStyle: .actionSheet)

        // Button for cancelling the action
        let cancelAction = UIAlertAction(title: Localized.cancel,
                                         style: .cancel, handler: { [self] action in
            updateBarsInSelectMode()
        })
        alert.addAction(cancelAction)

        // Button for deleting all images
        if totalNberToDelete > 1 {
            msg = String.localizedStringWithFormat(String(localized: "deleteSeveralImages_title", comment: "Delete %@ Photos/Videos"), NSNumber(value: totalNberToDelete))
        } else if let imageData = toDelete.first, imageData.isVideo {
            msg = String(localized: "deleteSingleVideo_title", comment: "Delete Video")
        } else {
            msg = String(localized: "deleteSingleImage_title", comment: "Delete Photo")
        }
        let deleteImagesAction = UIAlertAction(
            title: msg, style: .destructive, handler: { [self] action in
                // Append image to remove
                toDelete.formUnion(toRemove)

                // Display HUD during server update
                var msgHUD = ""
                if toDelete.count > 1 {
                    msgHUD = String(localized: "deleteSeveralImagesHUD_deleting", comment: "Deleting Photos/Videos…")
                } else if let imageData = toDelete.first, imageData.isVideo {
                    msgHUD = String(localized: "deleteSingleVideoHUD_deleting", comment: "Deleting Video…")
                } else {
                    msgHUD = String(localized: "deleteSingleImageHUD_deleting", comment: "Deleting Photo…")
                }
                navigationController?.showHUD(withTitle: msgHUD, inMode: .indeterminate)

                // Start deleting images
                deleteImages(toDelete)
            })
        alert.addAction(deleteImagesAction)

        if !toRemove.isEmpty {
            let removeImagesAction = UIAlertAction(
                title: toDelete.isEmpty ? String(localized: "removeSingleImage_title", comment: "Remove from Album") : String(localized: "deleteCategory_orphanedImages", comment: "Delete Orphans"),
                style: toDelete.isEmpty ? .default : .destructive,
                handler: { [self] action in
                    // Display HUD during server update
                    var msgHUD = ""
                    let totalNberOfImages = toRemove.count + (toDelete.isEmpty ? 0 : 1)
                    if totalNberOfImages > 1 {
                        msgHUD = toDelete.isEmpty
                        ? String(localized: "removeSeveralImagesHUD_removing", comment: "Removing Photos/Videos…")
                        : String(localized: "deleteSeveralImagesHUD_deleting", comment: "Deleting Photos/Videos…")
                        navigationController?.showHUD(withTitle: msgHUD, inMode: userData.canSetCategory ? .indeterminate : .determinate)
                    } else if toRemove.isEmpty {
                        // Delete a single image
                        if let imageData = toDelete.first, imageData.isVideo {
                            msgHUD = String(localized: "deleteSingleVideoHUD_deleting", comment: "Deleting Video…")
                        } else {
                            msgHUD = String(localized: "deleteSingleImageHUD_deleting", comment: "Deleting Photo…")
                        }
                        navigationController?.showHUD(withTitle: msgHUD, inMode: .indeterminate)
                    } else {
                        // Remove a single image
                        if let imageData = toRemove.first, imageData.isVideo {
                            msgHUD = String(localized: "removeSingleVideoHUD_removing", comment: "Removing Video…")
                        } else {
                            msgHUD = String(localized: "removeSingleImageHUD_removing", comment: "Removing Photo…")
                        }
                        navigationController?.showHUD(withTitle: msgHUD, inMode: .indeterminate)
                    }

                    // Start removing images
                    if userData.canSetCategory {
                        self.dissociateImages(toRemove, andThenDelete: toDelete)
                    } else {
                        self.removeImages(toRemove, andThenDelete: toDelete, total: Float(totalNberToDelete))
                    }
                })
            alert.addAction(removeImagesAction)
        }

        // Present list of actions
        alert.view.tintColor = PwgColor.tintColor
        alert.overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
        if inSelectionMode, contextually == false {
            alert.popoverPresentationController?.barButtonItem = deleteBarButton
        } else if let imageID = imagesToDelete.first?.pwgID,
                  let visibleCells = collectionView?.visibleCells,
                  let cell = visibleCells.first(where: { ($0 as? ImageCollectionViewCell)?.imageData.pwgID == imageID}) {
            alert.popoverPresentationController?.sourceView = cell.contentView
        }
        present(alert, animated: true) {
            // Bugfix: iOS9 - Tint not fully Applied without Reapplying
            alert.view.tintColor = PwgColor.tintColor
        }
    }

    /// For calling Piwigo server in version 2.10 to 13.x
    @MainActor
    func removeImages(_ toRemove: Set<Image>, andThenDelete toDelete: Set<Image>, total: Float) {
        var imagesToRemove = toRemove
        guard let imageData = imagesToRemove.first
        else {
            // Continue with deletion if needed
            self.deleteImages(toDelete)
            return
        }

        // Send requests to Piwigo server
        let imageID = imageData.pwgID
        let albumID = albumData.pwgID
        Task {
            do throws(PwgKitError) {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                
                // Dissociate image
                try await JSONManager.shared.dissociateImage(withID: imageID, fromAlbumWithID: albumID)
                
                // Update cache and proceed with next image
                await MainActor.run { [self] in
                    // Remove image from source album in cache
                    if let album = imageData.albumsOfCurrentUser.first(where: { $0.pwgID == categoryId }) {
                        imageData.removeFromAlbums(album)
                        
                        // Update albums
                        try? self.albumProvider.updateAlbums(removingImages: 1, fromAlbum: album, inContext: self.mainContext)
                    }
                    
                    // Next image
                    imagesToRemove.removeFirst()
                    
                    // Update HUD
                    let ratio = Float(imagesToRemove.count) / total
                    self.navigationController?.updateHUD(withProgress: 1.0 - ratio)
                    
                    // Next image
                    removeImages(imagesToRemove, andThenDelete:toDelete, total: total)
                }
            }
            catch {
                await MainActor.run { [self] in
                    self.removeImages(imagesToRemove, andThenDelete: toDelete, total: total, error: error)
                }
            }
        }
    }
    
    /// For calling Piwigo server in version 2.10 to 13.x
    @MainActor
    private func removeImages(_ toRemove: Set<Image>, andThenDelete toDelete: Set<Image>,
                              total: Float, error: PwgKitError) {
        // Session logout required?
        if error.requiresLogout, userData.pwgID != 0 {
            ClearCache.closeSessionWithPwgError(from: self, error: error)
            return
        }
        
        // Report error
        var imagesToRemove = toRemove
        let title = String(localized: "moveImageError_title", comment: "Move Failed")
        let message = String(localized: "deleteImageFail_message", comment: "Image could not be deleted.")
        if imagesToRemove.count > 1 {
            cancelDismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) { [self] in
                navigationController?.hideHUD() { [self] in
                    // Save changes
                    self.mainContext.saveIfNeeded()
                    // Hide HUD and update buttons
                    self.updateBarsInSelectMode()
                }
            } dismiss: { [self] in
                // Bypass image
                imagesToRemove.removeFirst()
                // Continue removing images
                removeImages(imagesToRemove, andThenDelete:toDelete, total: total)
            }
        } else {
            dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) { [self] in
                navigationController?.hideHUD() { [self] in
                    // Save changes
                    self.mainContext.saveIfNeeded()
                    // Hide HUD and update buttons
                    self.updateBarsInSelectMode()
                }
            }
        }
    }

    /// For calling Piwigo server in version +14.0 on behalf of an administrator
    @MainActor
    private func dissociateImages(_ toRemove: Set<Image>, andThenDelete toDelete: Set<Image>) {
        // Send requests to Piwigo server
        let albumID = albumData.pwgID
        let imageIDs = toRemove.map({ $0.pwgID })
        Task {
            do throws(PwgKitError) {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                
                // Dissociate images
                try await JSONManager.shared.setCategory(albumID, forImageIDs: imageIDs, withAction: .dissociate)
                
                // Update cache and UI
                await MainActor.run { [self] in
                    // Remove images from album
                    if let album = albumProvider.getAlbum(withID: categoryId, inContext: mainContext) {
                        album.removeFromImages(toRemove)
                        
                        // Update albums
                        let nberOfImages = Int64(toRemove.count)
                        try? self.albumProvider.updateAlbums(removingImages: nberOfImages, fromAlbum: album, inContext: self.mainContext)
                        self.albumData = album.getProperties()
                    }
                    
                    // Continue with deletion if needed
                    self.deleteImages(toDelete)
                }
            }
            catch {
                self.dissociateImagesError(error)
            }
        }
    }

    @MainActor
    private func dissociateImagesError(_ error: PwgKitError) {
        // Session logout required?
        if error.requiresLogout, userData.pwgID != 0 {
            ClearCache.closeSessionWithPwgError(from: self, error: error)
            return
        }
        
        // Report error
        let title = String(localized: "deleteImageFail_title", comment: "Delete Failed")
        let message = String(localized: "deleteImageFail_message", comment: "Image could not be deleted.")
        dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) { [self] in
            navigationController?.hideHUD() { [self] in
                // Save changes
                self.mainContext.saveIfNeeded()
                // Hide HUD and update buttons
                self.updateBarsInSelectMode()
            }
        }
    }

    @MainActor
    func deleteImages(_ toDelete: Set<Image>) {
        if toDelete.isEmpty {
            self.navigationController?.updateHUDwithSuccess() { [self] in
                // Save changes
                self.mainContext.saveIfNeeded()
                // Hide HUD and deselect images
                self.navigationController?.hideHUD(afterDelay: pwgDelayHUD) { [self] in
                    self.cancelSelect()
                }
            }
            return
        }

        // Let's delete all images at once
        Task {
            do throws(PwgKitError) {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                
                // Delete images
                let imageIds: [Int64] = toDelete.map({ $0.pwgID })
                _ = try await JSONManager.shared.deleteImages(withID: imageIds)

                // Update cache and UI
                await MainActor.run { [self] in
                    // Save image IDs for marking Upload requests in the background
                    let imageIDs = Array(toDelete).map({$0.pwgID})

                    // Remove images from cache
                    for imageData in toDelete {
                        // Delete image from cache (also deletes image files)
                        self.mainContext.delete(imageData)

                        // Retrieve albums associated to the deleted image
                        if let albums = imageData.albums {
                            // Remove image from cached albums
                            albums.forEach { album in
                                try? self.albumProvider.updateAlbums(removingImages: 1, fromAlbum: album,
                                                                     inContext: self.mainContext)
                                // Update properties
                                if album.pwgID == categoryId {
                                    self.albumData = album.getProperties()
                                }
                            }
                        }
                    }

                    // Save changes
                    self.mainContext.saveIfNeeded()

                    // Delete upload requests of images deleted from the Piwigo server
                    Task(priority: .utility) { @UploadManagerActor in
                        UploadManager.shared.deleteUploadsOfDeletedImages(withIDs: imageIDs)
                    }

                    // Hide HUD
                    self.navigationController?.updateHUDwithSuccess() { [self] in
                        self.navigationController?.hideHUD(afterDelay: pwgDelayHUD) { [self] in
                            cancelSelect()
                        }
                    }
                }
            }
            catch {
                self.deleteImagesError(error)
            }
        }
    }
    
    @MainActor
    private func deleteImagesError(_ error: PwgKitError) {
        // Session logout required?
        if error.requiresLogout, userData.pwgID != 0 {
            ClearCache.closeSessionWithPwgError(from: self, error: error)
            return
        }

        // Report error
        let title = String(localized: "deleteImageFail_title", comment: "Delete Failed")
        let message = String(localized: "deleteImageFail_message", comment: "Image could not be deleted.")
        dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) { [self] in
            // Save changes
            self.mainContext.saveIfNeeded()
            // Hide HUD and update buttons
            navigationController?.hideHUD() { [self] in
                updateBarsInSelectMode()
            }
        }
    }
}
