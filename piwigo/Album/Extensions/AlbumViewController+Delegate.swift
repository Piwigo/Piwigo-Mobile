//
//  AlbumViewController+Delegate.swift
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

// MARK: UICollectionViewDelegate Methods
extension AlbumViewController: UICollectionViewDelegate
{
    // MARK: - Present Album or Image
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        // Albums and images cannot be opened while the admin is reordering albums
        if inReorderMode {
            if collectionView.cellForItem(at: indexPath) is AlbumCollectionViewCell {
                stopShakingAlbums()
            }
            return
        }
        
        // Retrieve object ID
        guard let objectID = self.diffableDataSource.itemIdentifier(for: indexPath)
        else { return }
        
        // Album or image?
        if let album = try? self.mainContext.existingObject(with: objectID) as? Album {
            // Push new album view
            let albumSB = UIStoryboard(name: "AlbumViewController", bundle: nil)
            guard let subAlbumVC = albumSB.instantiateViewController(withIdentifier: "AlbumViewController") as? AlbumViewController
            else { preconditionFailure("Could not load AlbumViewController") }
            subAlbumVC.categoryId = album.pwgID
            pushAlbumView(subAlbumVC, completion: {_ in })
        }
        else if let selectedCell = collectionView.cellForItem(at: indexPath) as? ImageCollectionViewCell {
            // Action depends on mode
            if inSelectionMode {
                // Check image ID
                guard let imageData = selectedCell.imageData,
                      imageData.pwgID != 0
                else { return }
                
                // Selection mode active => add/remove image from selection
                if !selectedImages.keys.contains(imageData.pwgID) {
                    selectImage(imageData, isFavorite: selectedCell.isFavorite)
                    selectedCell.isSelection = true
                } else {
                    deselectImages(withIDs: Set([imageData.pwgID]))
                    selectedCell.isSelection = false
                }
                
                // Update nav buttons
                updateBarsInSelectMode()
                
                // Update state of Select button if needed
                let selectState = updateSelectButton(ofSection: indexPath.section)
                let indexPathOfHeader = IndexPath(item: 0, section: indexPath.section)
                if let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPathOfHeader) as? ImageHeaderReusableView {
                    header.selectButton.setTitle(forState: selectState)
                }
                return
            }
            
            // Add category ID to list of recently used albums
            let userInfo = ["categoryId": NSNumber(value: albumData.pwgID)]
            NotificationCenter.default.post(name: .pwgAddRecentAlbum, object: nil, userInfo: userInfo)
            
            // Selection mode not active => display full screen image
            presentImage(ofCell: selectedCell, at: indexPath, animated: true)
        }
    }
    
    func presentImage(ofCell selectedCell: ImageCollectionViewCell, at indexPath: IndexPath, animated: Bool) {
        // Create ImageViewController
        let imageDetailSB = UIStoryboard(name: "ImageViewController", bundle: nil)
        guard let imageDetailView = imageDetailSB.instantiateViewController(withIdentifier: "ImageViewController") as? ImageViewController
        else { preconditionFailure("Could not load ImageViewController") }
        imageDetailView.userData = userData
        imageDetailView.categoryId = albumData.pwgID
        imageDetailView.images = images
        if let firstSectionID = currentSnapshot.sectionIdentifiers.first,
           firstSectionID == pwgAlbumGroup.none.sectionKey {
            let imageIndexPath = IndexPath(item: indexPath.item, section: indexPath.section - 1)
            imageDetailView.indexPath = imageIndexPath
        } else {
            imageDetailView.indexPath = indexPath
        }
        imageDetailView.imgDetailDelegate = self
        
        // Prepare image animated transitioning
        animatedCell = selectedCell
        albumViewSnapshot = view.snapshotView(afterScreenUpdates: false)
        cellImageViewSnapshot = selectedCell.snapshotView(afterScreenUpdates: false)
        navBarSnapshot = navigationController?.navigationBar.snapshotView(afterScreenUpdates: false)
        
        // Push ImageDetailView embedded in navigation controller
        let navController = UINavigationController(rootViewController: imageDetailView)
        navController.hidesBottomBarWhenPushed = true
        navController.transitioningDelegate = self
        navController.modalPresentationStyle = .custom
        navController.modalPresentationCapturesStatusBarAppearance = true
        navigationController?.present(navController, animated: animated)
    }
    
    
    // MARK: - Context Menus
    @available(iOS, introduced: 13.0, deprecated: 16.0, message: "")
    func collectionView(_ collectionView: UICollectionView,
                        contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        // A long press moves the album in reorder mode
        if inReorderMode { return nil }
        
        // Only users with upload rights can add photos and share albums
        /// AlbumDescCollectionViewCell is a subclass of AlbumCollectionViewCell
        if collectionView.cellForItem(at: indexPath) is AlbumCollectionViewCell,
           canPresentContextMenu(forAlbumAt: indexPath) {
            // Return context menu configuration
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { suggestedActions in
                return self.albumContextMenu(indexPath)
            }
        }
        else if let cell = collectionView.cellForItem(at: indexPath) as? ImageCollectionViewCell,
                let imageData = cell.imageData {
            // Return context menu configuration
            let identifier = NSString(string: "\(imageData.pwgID)")
            return UIContextMenuConfiguration(identifier: identifier, previewProvider: {
                // Create preview view controller
                return ImagePreviewViewController(imageData: imageData)
            },
                                              actionProvider: { suggestedActions in
                // Present context menu
                return self.imageContextMenu(forCell: cell, imageData: imageData, at: indexPath)
            })
        }
        return nil
    }
    
    @available(iOS 16.0, *)
    func collectionView(_ collectionView: UICollectionView,
                        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        // A long press moves the album in reorder mode
        if inReorderMode { return nil }
        
        // Manages only one album or image
        guard indexPaths.count == 1, let indexPath = indexPaths.first
        else { return nil }
        
        // Only users with upload rights can add photos and share albums
        /// AlbumDescCollectionViewCell is a subclass of AlbumCollectionViewCell
        if collectionView.cellForItem(at: indexPath) is AlbumCollectionViewCell,
           canPresentContextMenu(forAlbumAt: indexPath) {
            // Return context menu configuration
            return UIContextMenuConfiguration(actionProvider: { suggestedActions in
                return self.albumContextMenu(indexPath)
            })
        }
        else if let cell = collectionView.cellForItem(at: indexPath) as? ImageCollectionViewCell,
                let imageData = cell.imageData {
            // Return context menu configuration
            return UIContextMenuConfiguration(identifier: nil, previewProvider: {
                // Create preview view controller
                return ImagePreviewViewController(imageData: imageData)
            },
                                              actionProvider: { suggestedActions in
                // Present context menu
                return self.imageContextMenu(forCell: cell, imageData: imageData, at: indexPath)
            })
        }
        return nil
    }
    
    
    // MARK: - Album Context Menu
    /// Admins and users with upload rights for the album (Community plugin) can add photos and share it.
    private func canPresentContextMenu(forAlbumAt indexPath: IndexPath) -> Bool {
        guard let objectID = self.diffableDataSource.itemIdentifier(for: indexPath),
              let album = try? self.mainContext.existingObject(with: objectID) as? Album
        else { return false }
        return userData.hasUploadRights(forCatID: album.pwgID)
    }
    
    private func albumContextMenu(_ indexPath: IndexPath) -> UIMenu {
        var children: [UIMenuElement?] = [self.addPhotosMenu(indexPath),
                                          self.editAlbumMenu(indexPath)]
        // Only admins can delete albums
        if userData.hasAdminRights {
            children.append(self.deleteAlbumMenu(indexPath))
        }
        return UIMenu(title: "", children: children.compactMap({$0}))
    }
    
    /// Section gathering the commands renaming, moving and sharing the album, and reordering the albums.
    /// The items of the inline share menu are added to it so that no separator splits them.
    private func editAlbumMenu(_ indexPath: IndexPath) -> UIMenu? {
        var children = [UIMenuElement]()
        // Only admins can rename and move albums
        if userData.hasAdminRights {
            children.append(contentsOf: [renameAlbumAction(indexPath), moveAlbumAction(indexPath)])
        }
        if let shareMenu = shareAlbumMenu(forAlbumAt: indexPath) as? UIMenu {
            children.append(contentsOf: shareMenu.children)
        }
        if canReorderAlbums {
            children.append(reorderAlbumsAction())
        }
        if children.isEmpty { return nil }
        let menuId = UIMenu.Identifier("org.piwigo.editAlbum")
        return UIMenu(identifier: menuId, options: UIMenu.Options.displayInline, children: children)
    }
    
    private func addPhotosMenu(_ indexPath: IndexPath) -> UIMenu {
        let addPhotos = addPhotosAction(indexPath)
        let menuId = UIMenu.Identifier("org.piwigo.addPhotos")
        return UIMenu(identifier: menuId, options: UIMenu.Options.displayInline, children: [addPhotos])
    }
    
    private func addPhotosAction(_ indexPath: IndexPath) -> UIAction {
        let imageUpload: UIImage?
        if #available(iOS 17.0, *) {
            let imageConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            imageUpload = UIImage(systemName: "photo.badge.plus", withConfiguration: imageConfig)
        } else {
            imageUpload = UIImage(named: "photo.badge.plus")
        }
        return UIAction(title: String(localized: "categoryCellOption_addPhotos", comment: "Add Photos"),
                        image: imageUpload) { action in
            // Push album view
            let albumSB = UIStoryboard(name: "AlbumViewController", bundle: nil)
            guard let objectID = self.diffableDataSource.itemIdentifier(for: indexPath),
                  let albumData = try? self.mainContext.existingObject(with: objectID) as? Album,
                  let subAlbumVC = albumSB.instantiateViewController(withIdentifier: "AlbumViewController") as? AlbumViewController
            else { preconditionFailure("Could not load AlbumViewController") }
            subAlbumVC.categoryId = albumData.pwgID
            self.pushAlbumView(subAlbumVC) { _ in }
            subAlbumVC.checkPhotoLibraryAccess()
        }
    }
    
    private func renameAlbumAction(_ indexPath: IndexPath) -> UIAction {
        return UIAction(title: String(localized: "categoryCellOption_rename", comment: "Rename Album"),
                        image: UIImage(systemName: "character.cursor.ibeam")) { action in
            guard let objectID = self.diffableDataSource.itemIdentifier(for: indexPath),
                  let album = try? self.mainContext.existingObject(with: objectID) as? Album,
                  let topViewController = self.navigationController
            else { return }
            let rename = AlbumRenaming(album: album, topViewController: topViewController)
            rename.displayAlert { _ in }
        }
    }
    
    private func moveAlbumAction(_ indexPath: IndexPath) -> UIAction {
        return UIAction(title: String(localized: "categoryCellOption_move", comment: "Move Album"),
                        image: UIImage(systemName: "arrow.forward")) { action in
            let moveSB = UIStoryboard(name: "SelectCategoryViewController", bundle: nil)
            guard let objectID = self.diffableDataSource.itemIdentifier(for: indexPath),
                  let albumData = try? self.mainContext.existingObject(with: objectID) as? Album,
                  let moveVC = moveSB.instantiateViewController(withIdentifier: "SelectCategoryViewController") as? SelectCategoryViewController
            else { return }
            if moveVC.setInput(parameter: albumData, for: .moveAlbum) {
                moveVC.userData = self.userData
                self.pushAlbumView(moveVC) { _ in }
            }
        }
    }
    
    private func reorderAlbumsAction() -> UIAction {
        let action = UIAction(title: String(localized: "categoryCellOption_reorder", comment: "Reorder Albums"),
                              image: UIImage(systemName: "arrow.up.arrow.down")) { [weak self] _ in
            self?.startReorderingAlbums()
        }
        action.accessibilityIdentifier = "reorderAlbumsAction"
        return action
    }
    
    private func deleteAlbumMenu(_ indexPath: IndexPath) -> UIMenu? {
        // Disallow user to delete the active auto-upload destination album
        guard let objectID = self.diffableDataSource.itemIdentifier(for: indexPath),
              let album = try? self.mainContext.existingObject(with: objectID) as? Album,
              UploadVars.shared.isAutoUploadActive == false ||
                UploadVars.shared.autoUploadCategoryId != Int(album.pwgID)
        else { return nil }
        
        let delete = deleteAlbumAction(indexPath)
        let menuId = UIMenu.Identifier("org.piwigo.deleteAlbum")
        return UIMenu(identifier: menuId, options: UIMenu.Options.displayInline, children: [delete])
    }
    
    private func deleteAlbumAction(_ indexPath: IndexPath) -> UIAction {
        let deleteAction = UIAction(title: String(localized: "categoryCellOption_delete", comment: "Delete Album"),
                            image: UIImage(systemName: "trash"),
                            attributes: .destructive) { action in
                guard let objectID = self.diffableDataSource.itemIdentifier(for: indexPath),
                      let album = try? self.mainContext.existingObject(with: objectID) as? Album,
                      let topViewController = self.navigationController
                else { return }
                Task {
                    let nbOrphans = (try? await JSONManager.shared.calcOrphans(album.pwgID)) ?? 0
                    await MainActor.run {
                        let delete = AlbumDeletion(album: album, nbOrphans: nbOrphans,
                                                   topViewController: topViewController)
                        delete.displayAlert { _ in }
                    }
                }
            }
        deleteAction.accessibilityIdentifier = "deleteAlbumAction"
        return deleteAction
    }
    
    
    // MARK: - Image Context Menu
    private func imageContextMenu(forCell cell: ImageCollectionViewCell, imageData: Image,
                                  at indexPath: IndexPath) -> UIMenu {
        var children = [UIMenuElement]()
        if let imageID = cell.imageData?.pwgID {
            // Since Piwigo 14, we know whether a user is allowed to download images
            let canShareImages = userData.canDownloadImages()
            if canShareImages {
                children.append(shareImageAction(withID: imageID))
            }
            
            // pwg.users.favorites… methods available from Piwigo version 2.10 for registered users
            if userData.canManageFavorites() {
                if cell.isFavorite {
                    children.append(unfavoriteImageAction(withID: imageID))
                } else {
                    children.append(favoriteImageAction(withID: imageID))
                }
            }
            
            // Not all users can select/deselect images
            if canShareImages || userData.canManageFavorites() {
                if self.selectedImages.keys.contains(imageID) {
                    // Image selected ► Propose to deselect it
                    children.append(deselectImageAction(forCell: cell, at: indexPath))
                } else {
                    // Image not selected ► Propose to select it
                    children.append(selectImageAction(forCell: cell, at: indexPath))
                }
            }
            
            // Only admins can set the cover of an album
            if userData.hasAdminRights {
                children.append(setAsAlbumCoverAction(with: imageData))
            }
            
            // Admins can delete all images
            // Community users can only delete images they have uploaded
            if userData.hasEditRights(forImagesAddedToAlbum: categoryId,
                                      byUserWithIDs: [imageData.addedBy]) {
                children.append(deleteImageMenu(forImageID: imageID))
            }
        }
        return UIMenu(title: "", children: children)
    }
    
    private func shareImageAction(withID imageID: Int64) -> UIAction {
        return UIAction(title: String(localized: "categoryImageList_share", comment: "Share"),
                        image: UIImage(systemName: "square.and.arrow.up")) { _ in
            self.initSelection(ofImagesWithIDs: Set([imageID]), beforeAction: .share, contextually: true)
        }
    }
    
    private func favoriteImageAction(withID imageID: Int64) -> UIAction {
        return UIAction(title: String(localized: "categoryImageList_favorite", comment: "Favorite"),
                        image: UIImage(systemName: "heart")) { _ in
            self.initSelection(ofImagesWithIDs: Set([imageID]), beforeAction: .favorite, contextually: true)
        }
    }
    
    private func unfavoriteImageAction(withID imageID: Int64) -> UIAction {
        return UIAction(title: String(localized: "categoryImageList_unfavorite", comment: "Unfavorite"),
                        image: UIImage(systemName: "heart.slash")) { _ in
            self.initSelection(ofImagesWithIDs: Set([imageID]), beforeAction: .unfavorite, contextually: true)
        }
    }
    
    private func selectImageAction(forCell cell: ImageCollectionViewCell, at indexPath: IndexPath) -> UIAction {
        // Image not selected ► Propose to select it
        return UIAction(title: String(localized: "categoryImageList_selectButton", comment: "Select"),
                        image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in
            guard let self else { return }
            // Select image
            guard let imageData = cell.imageData else { return }
            self.selectImage(imageData, isFavorite: cell.isFavorite)
            cell.isSelection = true

            // Check if the selection mode is active
            if self.inSelectionMode {
                // Update the navigation bar and title view
                self.updateBarsInSelectMode()
            } else {
                // Enable the selection mode
                self.inSelectionMode = true
                self.hideButtons()
                self.initBarsInSelectMode()
            }
            
            // Update state of Select button if needed
            let selectState = self.updateSelectButton(ofSection: indexPath.section)
            let indexPath = IndexPath(item: 0, section: indexPath.section)
            if let header = self.collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? ImageHeaderReusableView {
                header.selectButton.setTitle(forState: selectState)
            }
        }
    }
    
    private func deselectImageAction(forCell cell: ImageCollectionViewCell, at indexPath: IndexPath) -> UIAction {
        // Image selected ► Propose to deselect it
        var image: UIImage?
        if #available(iOS 16, *) {
            image = UIImage(systemName: "checkmark.circle.badge.xmark")
        } else {
            image = UIImage(systemName: "checkmark.circle")
        }
        return UIAction(title: String(localized: "categoryImageList_deselectButton", comment: "Deselect"),
                        image: image) { _ in
            // Deselect image
            guard let imageData = cell.imageData else { return }
            self.deselectImages(withIDs: Set([imageData.pwgID]))
            cell.isSelection = false

            // Check if the selection mode should be disabled
            if self.selectedImages.isEmpty {
                // Disable the selection mode
                self.cancelSelect()
            } else {
                // Update the navigation bar and title view
                self.updateBarsInSelectMode()
            }
            
            // Update state of Select button if needed
            let selectState = self.updateSelectButton(ofSection: indexPath.section)
            let indexPath = IndexPath(item: 0, section: indexPath.section)
            if let header = self.collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? ImageHeaderReusableView {
                header.selectButton.setTitle(forState: selectState)
            }
        }
    }
    
    private func setAsAlbumCoverAction(with imageData: Image) -> UIAction {
        let action = UIAction(title: String(localized: "imageOptions_setAlbumImage", comment: "Use as Album Cover"),
                              image: UIImage(systemName: "rectangle.and.paperclip")) { [weak self] _ in
            guard let self else { return }
            // Present album selector for setting album cover
            let setThumbSB = UIStoryboard(name: "SelectCategoryViewController", bundle: nil)
            guard let setThumbVC = setThumbSB.instantiateViewController(withIdentifier: "SelectCategoryViewController") as? SelectCategoryViewController
            else { return }
            setThumbVC.userData = self.userData
            if setThumbVC.setInput(parameter: [imageData, self.categoryId] as [Any], for: .setAlbumThumbnail) {
                self.pushAlbumView(setThumbVC) { _ in }
            }
        }
        action.accessibilityIdentifier = "org.piwigo.image.setThumbnail"
        return action
    }
    
    private func deleteImageMenu(forImageID imageID: Int64) -> UIMenu {
        let delete = deleteImageAction(forImageID: imageID)
        let menuId = UIMenu.Identifier("org.piwigo.removeFromCameraRoll")
        return UIMenu(identifier: menuId, options: UIMenu.Options.displayInline, children: [delete])
    }
    
    private func deleteImageAction(forImageID imageID: Int64) -> UIAction {
        // Image selected ► Propose to deselect it
        return UIAction(title: String(localized: "deleteSingleImage_title", comment: "Delete Photo"),
                        image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
            self.initSelection(ofImagesWithIDs: Set([imageID]), beforeAction: .delete, contextually: true)
        }
    }
}
