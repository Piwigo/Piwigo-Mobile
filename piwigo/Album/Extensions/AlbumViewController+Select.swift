//
//  AlbumViewController+Select.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 12/04/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgUIKit
import PwgCacheKit

// MARK: Buttons
extension AlbumViewController
{
    // MARK: - Cancel Button
    func getCancelBarButton() -> UIBarButtonItem {
        let button = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelSelect))
        button.accessibilityIdentifier = "Cancel"
        return button
    }
}


// MARK: - Menus
extension AlbumViewController
{
    // MARK: - Select Menu
    /// - for switching to the selection mode
    func selectMenu(enabled: Bool) -> UIMenu {
        let menuId = UIMenu.Identifier("org.piwigo.images.selectMode")
        let menu = UIMenu(title: "", image: nil, identifier: menuId,
                          options: UIMenu.Options.displayInline,
                          children: [selectAction(enabled: enabled)])
        return menu
    }
    
    private func selectAction(enabled: Bool) -> UIAction {
        let actionId = UIAction.Identifier("org.piwigo.images.select")
        let action = UIAction(title: String(localized: "categoryImageList_selectButton", comment: "Select"),
                              image: UIImage(systemName: "checkmark.circle"),
                              identifier: actionId, handler: { [weak self] action in
            guard let self else { return }
            self.didTapSelect()
        })
        action.accessibilityIdentifier = "selectPhotos"
        action.attributes = enabled ? [] : [.disabled]
        return action
    }
    
    
    // MARK: - Images Menu
    /// - for editing image parameters
    /// - for adjusting the information of photos, i.e. adding or adjusting their location
    ///   and syncing the properties held by Piwigo with the metadata of the files
    /// - for rotating photos
    func imagesMenu() -> UIMenu {
        let menuId = UIMenu.Identifier("org.piwigo.images.imageMenu")
        let menu = UIMenu(title: "", image: nil, identifier: menuId,
                          options: UIMenu.Options.displayInline,
                          children: [editParamsAction(),
                                     adjustInfoMenu(),
                                     rotateMenu()].compactMap({$0}))
        return menu
    }

    /// Submenu whose icon is the one of the button showing the information of a photo.
    /// Returns nil when no information of the selected photos can be adjusted.
    private func adjustInfoMenu() -> UIMenu? {
        let children: [UIMenuElement] = [locationAction(), syncMetadataAction()].compactMap { $0 }
        if children.isEmpty { return nil }
        return UIMenu(title: String(localized: "imageOptions_adjustInfo", comment: "Adjust Info…"),
                      image: UIImage(systemName: "info.circle"),
                      identifier: UIMenu.Identifier("org.piwigo.images.adjustInfoMenu"),
                      children: children)
    }

    
    // MARK: - Album Menu
    /// - for copying images to another album (not orphans, which can only be moved to an album)
    /// - for moving images to another album
    func albumMenu() -> UIMenu {
        let menuId = UIMenu.Identifier("org.piwigo.images.albumMenu")
        let copyAction = categoryId == pwgSmartAlbum.orphans.rawValue ? nil : imagesCopyAction()
        let menu = UIMenu(title: "", image: nil, identifier: menuId,
                          options: UIMenu.Options.displayInline,
                          children: [copyAction,
                                     imagesMoveAction()].compactMap({$0}))
        return menu
    }
}


// MARK: - Selection Management
extension AlbumViewController
{
    @objc func didTapSelect() {
        // Should we really enable this mode?
        if albumData.nbImages == 0 {
            return
        }
        
        // Hide buttons
        hideButtons()
        
        // Activate Images Selection mode
        inSelectionMode = true
        
        // Disable interaction with category cells and scroll to first image cell if needed
        var numberOfImageCells = 0
        for cell in collectionView?.visibleCells ?? []
        {
            // Disable user interaction with album cell
            if let albumCell = cell as? AlbumCollectionViewCell {
                albumCell.contentView.alpha = 0.5
                albumCell.isUserInteractionEnabled = false
            }

            // Will scroll to position if no visible image cell
            if cell is ImageCollectionViewCell {
                numberOfImageCells = numberOfImageCells + 1
            }
        }

        // Scroll to position of images if needed
        if numberOfImageCells == 0, nberOfImages() != 0 {
            let indexPathOfFirstImage = IndexPath(item: 0, section: 1)
            collectionView?.scrollToItem(at: indexPathOfFirstImage, at: .top, animated: true)
        }

        // Initialisae navigation bar and toolbar
        initBarsInSelectMode()
    }
    
    @MainActor
    @objc func cancelSelect() {
        // Disable Images Selection mode
        inSelectionMode = false
        
        // Update navigation bar and toolbar
        initBarsInPreviewMode()
        updateBarsInPreviewMode()
        setTitleViewFromAlbumData()
        updateButtons()
        
        // Enable interaction with album cells and deselect image cells
        for cell in collectionView?.visibleCells ?? [] {
            // Enable user interaction with album cell
            if let albumCell = cell as? AlbumCollectionViewCell {
                albumCell.contentView.alpha = 1.0
                albumCell.isUserInteractionEnabled = true
            }
        }
        
        // Deselect image cells
        for cell in collectionView?.visibleCells ?? [] {
            // Deselect image cell and disable interaction
            if let imageCell = cell as? ImageCollectionViewCell,
               imageCell.isSelection {
                imageCell.isSelection = false
            }
        }
        
        // Clear array of selected images
        touchedImageIDs = []
        selectedImages = [:]
        selectedFavoriteIDs = Set<Int64>()
        selectedVideosIDs = Set<Int64>()
        for key in selectedSections.keys {
            selectedSections[key] = .select
        }

        // Update select buttons of section headers if needed
        if let sortKey = images.fetchRequest.sortDescriptors?.first?.key,
           [#keyPath(Image.dateCreated), #keyPath(Image.datePosted)].contains(sortKey),
           let headers = collectionView?.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader)
        {
            headers.forEach { header in
                if let header = header as? ImageHeaderReusableView {
                    header.selectButton.setTitle(forState: .select)
                }
            }
        }
    }
    
    func selectImage(_ imageData: Image, isFavorite: Bool) {
        self.selectedImages[imageData.pwgID] = imageData.addedBy
        if isFavorite {
            selectedFavoriteIDs.insert(imageData.pwgID)
        }
        if imageData.isVideo {
            selectedVideosIDs.insert(imageData.pwgID)
        }
    }

    /// The IDs of the users who added the images may have been unknown when the images were selected
    private func updateUploaders(ofSelectedImagesWithIDs imageIDs: Set<Int64>) {
        for image in images.fetchedObjects ?? []
        where imageIDs.contains(image.pwgID) && selectedImages.keys.contains(image.pwgID) {
            selectedImages[image.pwgID] = image.addedBy
        }
    }

    func deselectImages(withIDs imageIDs: Set<Int64>) {
        imageIDs.forEach { self.selectedImages.removeValue(forKey: $0) }
        self.selectedVideosIDs.subtract(imageIDs)
        self.selectedFavoriteIDs.subtract(imageIDs)
    }

    func updateSelectButton(ofSection section: Int) -> SelectButtonState {
        // No selector for users not allowed to share images or manage favorites
        if (userData.canDownloadImages() || userData.canManageFavorites()) == false {
            return .none
        }

        // Album section?
        let snapshot = currentSnapshot
        if let index = snapshot.indexOfSection(pwgAlbumGroup.none.sectionKey),
           index == section {
            return .none
        }

        // Number of images in section
        var nberOfImagesInSection = Int.zero
        let sectionID = snapshot.sectionIdentifiers[section]
        nberOfImagesInSection = snapshot.numberOfItems(inSection: sectionID)
        if nberOfImagesInSection == 0 {
            selectedSections[section] = SelectButtonState.none
            return .none
        }
        
        // All images in the section cannot be selected if fewer images are selected overall
        // (this avoids faulting every image of the section while the user is scrolling)
        if selectedImages.count < nberOfImagesInSection {
            selectedSections[section] = SelectButtonState.select
            return .select
        }
        
        // Check whether all images in the section are selected,
        // stopping at the first one which is not selected
        for objectID in snapshot.itemIdentifiers(inSection: sectionID) {
            guard let image = try? self.mainContext.existingObject(with: objectID) as? Image,
                  selectedImages.keys.contains(image.pwgID)
            else {
                // Not all images are selected
                selectedSections[section] = SelectButtonState.select
                return .select
            }
        }

        // All images are selected
        selectedSections[section] = SelectButtonState.deselect
        return .deselect
    }

    
    // MARK: - Prepare Selection
    @MainActor
    func initSelection(ofImagesWithIDs imageIDs: Set<Int64>,
                       beforeAction action: pwgImageAction, contextually: Bool) {
        if imageIDs.isEmpty { return }

        // Disable buttons
        setEnableStateOfButtons(false)

        // Prepare variable for HUD and attribute action
        switch action {
        case .edit              /* Edit images parameters */,
             .editLocation      /* Add or adjust the location of photos */,
             .syncMetadata      /* Compare properties with metadata */,
             .delete            /* Distinguish orphanes and ask for confirmation */,
             .share             /* Check Photo Library access rights */:
            
            // Identify images with incomplete data, retrieve missing data and perform wanted action
            prepareDataRetrieval(ofImagesWithIDs: imageIDs, beforeAction: action, contextually: contextually)
            
        case .copyImages        /* Copy images to album to select */,
             .moveImages        /* Move images to album to select */:
            
            // Add category ID to list of recently used albums
            let userInfo = ["categoryId": albumData.pwgID]
            NotificationCenter.default.post(name: .pwgAddRecentAlbum, object: nil, userInfo: userInfo)
            
            // Complete image data is not necessary for Piwigo server version +14.x
            if ServerVars.shared.usesSetCategory {
                // Select album and copy images into that album
                performAction(action, withImageIDs: imageIDs, contextually: contextually)
            } else {
                // Identify images with incomplete data, retrieve missing data and perform wanted action
                prepareDataRetrieval(ofImagesWithIDs: imageIDs, beforeAction: action, contextually: contextually)
            }
            
        case .favorite          /* Favorite photos   */,
             .unfavorite        /* Unfavorite photos */:
            
            // Display HUD
            let title = imageIDs.count > 1 ?
                String(localized: "editImageDetailsHUD_updatingPlural", comment: "Updating Photos…") :
                String(localized: "editImageDetailsHUD_updatingSingle", comment: "Updating Photo…")
            navigationController?.showHUD(withTitle: title, inMode: imageIDs.count > 1 ? .determinate : .indeterminate)
            
            // Add or remove image from favorites
            performAction(action, withImageIDs: imageIDs, contextually: contextually)
            
        case .rotateImagesLeft  /* Rotate photos 90° to left */,
             .rotateImagesRight /* Rotate photos 90° to right */:
            
            // Display HUD
            let title = imageIDs.count > 1 ?
                String(localized: "rotateSeveralImageHUD_rotating", comment: "Rotating Photos…") :
                String(localized: "rotateSingleImageHUD_rotating", comment: "Rotating Photo…")
            navigationController?.showHUD(withTitle: title, inMode: imageIDs.count > 1 ? .determinate : .indeterminate)
            
            // Add or remove image from favorites
            performAction(action, withImageIDs: imageIDs, contextually: contextually)
        }
    }
    
    @MainActor
    private func performAction(_ action: pwgImageAction, withImageIDs imageIDs: Set<Int64>, contextually: Bool) {
        switch action {
        case .edit          /* Edit images parameters */:
            // Who added the images is now known: can the user edit all of them?
            updateUploaders(ofSelectedImagesWithIDs: imageIDs)
            guard canEditSelection else {
                updateBarsInSelectMode()
                return
            }
            editImages(withIDs: imageIDs)
        case .editLocation  /* Add or adjust the location of photos */:
            editLocation(ofImagesWithIDs: imageIDs)
        case .syncMetadata  /* Compare properties with metadata */:
            syncMetadata(ofImagesWithIDs: imageIDs)
        case .delete        /* Distinguish orphanes and ask for confirmation */:
            updateUploaders(ofSelectedImagesWithIDs: imageIDs)
            askDeleteConfirmation(forImagesWithID: imageIDs, contextually: contextually)
        case .share         /* Check Photo Library access rights */:
            // Display or update HUD
            if navigationController?.isShowingHUD() ?? false {
                navigationController?.updateHUD(title: Localized.loading, inMode: .indeterminate)
            } else if selectedImages.count > 200 {
                navigationController?.showHUD(withTitle: Localized.loading, inMode: .indeterminate)
            }
            // Check access to the Photo Library
            /// The images are prepared on a later pass of the main queue, so the HUD shows first.
            checkPhotoLibraryAccessBeforeSharing(imagesWithID: imageIDs, contextually: contextually)
        case .copyImages    /* Copy images to Album */:
            copyToAlbum(imagesWithID: imageIDs)
        case .moveImages    /* Move images to album */:
            moveToAlbum(imagesWithID: imageIDs)
        case .favorite:
            favorite(imagesWithID: imageIDs, total: Float(imageIDs.count), contextually: contextually)
        case .unfavorite:
            unfavorite(imagesWithID: imageIDs, total: Float(imageIDs.count), contextually: contextually)
        case .rotateImagesLeft:
            rotateImages(withID: imageIDs, by: CGFloat(.pi/2.0), total: Float(imageIDs.count))
        case .rotateImagesRight:
            rotateImages(withID: imageIDs, by: CGFloat(-.pi/2.0), total: Float(imageIDs.count))
        }
    }

    /// The description to edit is the one stored by the server, which is returned with the images of an album
    /// since Piwigo 17 only, and not with tagged and favorite images by all versions.
    /// It must be retrieved when it is unknown, or known for more than a day as it may have changed since.
    @MainActor
    private func needsRawComment(ofImage image: Image) -> Bool {
        guard EditImageParamsViewController.serverReturnsRawComment,
              image.commentStr.isEmpty == false || image.commentRaw.isEmpty == false
        else { return false }
        if image.commentRaw.isEmpty { return true }
        
        // When was the description retrieved?
        var dateOfComment = image.dateGetInfos
        if ServerVars.shared.pwgVersion.compare("17.0.0", options: .numeric) != .orderedAscending,
           albumData.pwgID != pwgSmartAlbum.favorites.rawValue,
           albumData.pwgID > pwgSmartAlbum.tagged.rawValue {
            dateOfComment = max(dateOfComment, albumData.dateGetImages)
        }
        return Date.timeIntervalSinceReferenceDate - dateOfComment > TimeInterval(86400)
    }

    @MainActor
    private func prepareDataRetrieval(ofImagesWithIDs imageIDs: Set<Int64>,
                                      beforeAction action: pwgImageAction, contextually: Bool) {
        // Remove images from which we already have complete data
        var imageIDsToRetrieve = imageIDs
        let imagesToCheck = (images.fetchedObjects ?? []).filter({imageIDs.contains($0.pwgID)})
        for imageID in imageIDs {
            guard let imageToCheck = imagesToCheck.first(where: {$0.pwgID == imageID})
            else { continue }
            if imageToCheck.fileSize != Int64.zero,
               action != .edit || needsRawComment(ofImage: imageToCheck) == false {
                imageIDsToRetrieve.remove(imageID)
            }
        }
        
        // Should we retrieve data of some images?
        if imageIDsToRetrieve.isEmpty {
            performAction(action, withImageIDs: imageIDs, contextually: contextually)
        } else {
            // Display HUD
            navigationController?.showHUD(withTitle: Localized.loading,
                          inMode: imageIDsToRetrieve.count > 1 ? .determinate : .indeterminate)
            
            // Retrieve image data if needed
            Task.detached {
                do throws(PwgKitError) {
                    // Check session
                    try await LoginUtilities().checkSessionOfCurrentUser()
                    
                    // Retrieve image data
                    await MainActor.run { [self] in
                        self.retrieveData(ofImagesWithID: imageIDsToRetrieve, among: imageIDs,
                                          beforeAction: action, contextually: contextually)
                    }
                } catch {
                    await MainActor.run { [self] in
                        self.retrieveImageDataError(error, contextually: contextually)
                    }
                }
            }
        }
    }
    
    @MainActor
    private func retrieveData(ofImagesWithID someIDs: Set<Int64>, among imageIDs: Set<Int64>,
                              beforeAction action: pwgImageAction, contextually: Bool) {
        // Image data are not complete when retrieved using pwg.categories.getImages
        Task {
            do throws(PwgKitError) {
                // Retrieve the data of all images at once if possible (since Piwigo 17)
                var remainingIDs = someIDs
                if ServerVars.shared.pwgVersion.compare("17.0.0", options: .numeric) != .orderedAscending {
                    remainingIDs = try await retrieveDataAtOnce(ofImagesWithID: someIDs, among: imageIDs)
                }
                
                // Retrieve the data of the remaining images, one after the other
                while let imageID = remainingIDs.first {
                    // Retrieve image data
                    let pwgData = try await JSONManager.shared.getInfos(forID: imageID)
                    
                    // Update image data in cache
                    // The provided sort option will not change the rankManual/rankRandom values.
                    try await ImageProvider().importImages([pwgData], inAlbum: albumData.pwgID, sort: .albumDefault)
                    
                    // Image info retrieved
                    remainingIDs.remove(imageID)
                    updateHUD(withNberOfRemainingImages: remainingIDs.count, among: imageIDs.count)
                }
                
                // Perform the wanted action
                /// The HUD is kept when sharing images because it will be updated.
                if action != .share {
                    await navigationController?.hideHUD()
                }
                performAction(action, withImageIDs: imageIDs, contextually: contextually)
            } catch {
                retrieveImageDataError(error, contextually: contextually)
            }
        }
    }
    
    /// Retrieves the data of several images per request with pwg.images.getList (since Piwigo 17).
    /// - Returns: the IDs of the images whose data must be retrieved with pwg.images.getInfo, i.e. those:
    ///   - left out by the server without error (e.g. deleted since): pwg.images.getInfo will return the reason,
    ///   - not requested because the server refused the request.
    @MainActor
    private func retrieveDataAtOnce(ofImagesWithID someIDs: Set<Int64>,
                                    among imageIDs: Set<Int64>) async throws(PwgKitError) -> Set<Int64> {
        var remainingIDs = someIDs
        var IDsToRequest = Array(someIDs)[...]
        var nberPerRequest = min(pwgImagesGetListContent.maxNberOfImages, ServerVars.shared.maxNberOfImagesPerRequest)
        while IDsToRequest.isEmpty == false {
            // Retrieve the data of the next images
            let nextIDs = Array(IDsToRequest.prefix(max(1, nberPerRequest)))
            let pwgData: [ImageGetInfo]
            do throws(PwgKitError) {
                pwgData = try await JSONManager.shared.getInfos(forIDs: nextIDs, content: .all)
            }
            catch {
                // Request refused by the server?
                guard case .pwgError(let code, let message) = error, error.requiresLogout == false
                else { throw error }
                // Too many images requested? ► Adopt the limit of the server
                guard code == 1003,
                      let limit = pwgImagesGetListContent.maxNberOfImages(fromErrorMessage: message,
                                                                          afterRefusalOf: nextIDs.count)
                else { return remainingIDs }
                ServerVars.shared.maxNberOfImagesPerRequest = limit
                nberPerRequest = limit
                continue
            }
            IDsToRequest.removeFirst(nextIDs.count)
            
            // Update image data in cache, in small groups for updating the HUD
            // The provided sort option will not change the rankManual/rankRandom values.
            for start in stride(from: 0, to: pwgData.count, by: pwgImageInfosImportSize) {
                let group = Array(pwgData[start..<min(start + pwgImageInfosImportSize, pwgData.count)])
                try await ImageProvider().importImages(group, inAlbum: albumData.pwgID, sort: .albumDefault)
                remainingIDs.subtract(group.compactMap({ $0.id }))
                updateHUD(withNberOfRemainingImages: remainingIDs.count, among: imageIDs.count)
            }
        }
        return remainingIDs
    }
    
    @MainActor
    private func updateHUD(withNberOfRemainingImages nberOfRemainingImages: Int, among nberOfImages: Int) {
        let progress: Float = Float(1) - Float(nberOfRemainingImages) / Float(nberOfImages)
        navigationController?.updateHUD(withProgress: progress)
    }
    
    @MainActor
    private func retrieveImageDataError(_ error: PwgKitError, contextually: Bool) {
        // Session logout required?
        if error.requiresLogout {
            ClearCache.closeSessionWithPwgError(from: self, error: error)
            return
        }
        
        // Report error
        let title = String(localized: "imageDetailsFetchError_title", comment: "Image Details Fetch Failed")
        let message = String(localized: "imageDetailsFetchError_message", comment: "Fetching the photo data failed.")
        dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) { [self] in
            navigationController?.hideHUD() { [self] in
                if contextually {
                    setEnableStateOfButtons(true)
                } else {
                    updateBarsInSelectMode()
                }
            }
        }
    }
}

// MARK: - UIGestureRecognizerDelegate Methods
extension AlbumViewController: UIGestureRecognizerDelegate
{
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Will examine touchs only in select mode
        if inSelectionMode {
            return true
        }
        return false
    }
    
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // Will interpret touches only in horizontal direction
        if let gPR = gestureRecognizer as? UIPanGestureRecognizer,
           let collectionView = collectionView {
            let translation = gPR.translation(in: collectionView)
            if abs(translation.x) > abs(translation.y) {
                return true
            }
        }
        return false
    }
    
    @objc func touchedImages(_ gestureRecognizer: UIPanGestureRecognizer?) {
        // Just in case…
        guard let collectionView = collectionView,
              let gestureRecognizerState = gestureRecognizer?.state,
              let point = gestureRecognizer?.location(in: collectionView),
              let indexPath = collectionView.indexPathForItem(at: point)
        else { return }
        
        // Select/deselect cells
        //        let start = CFAbsoluteTimeGetCurrent()
        if [.began, .changed].contains(gestureRecognizerState)
        {
            // Get cell at touch position
            if let imageCell = collectionView.cellForItem(at: indexPath) as? ImageCollectionViewCell,
               let imageData = imageCell.imageData
            {
                // Update the selection if not already done
                if touchedImageIDs.contains(imageData.pwgID) { return }
                
                // Store that the user touched this cell during this gesture
                touchedImageIDs.append(imageData.pwgID)
                
                // Update the selection state
                if !selectedImages.keys.contains(imageData.pwgID) {
                    selectImage(imageData, isFavorite: imageCell.isFavorite)
                    imageCell.isSelection = true
                } else {
                    imageCell.isSelection = false
                    deselectImages(withIDs: Set([imageData.pwgID]))
                }
                
                // Update the navigation bar
                updateBarsInSelectMode()
            }
        }
        
        // Is this the end of the gesture?
        if gestureRecognizerState == .ended {
            // Clear list of touched images
            touchedImageIDs = []
            
            // Update state of Select button if needed
            let selectState = updateSelectButton(ofSection: indexPath.section)
            let indexPath = IndexPath(item: 0, section: indexPath.section)
            if let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? ImageHeaderReusableView {
                header.selectButton.setTitle(forState: selectState)
            }
        }
        //        let diff = (CFAbsoluteTimeGetCurrent() - start)*1000
        //        debugPrint("••> image selected/deselected in \(diff.rounded()) ms")
    }
}


// MARK: - ImageDetailDelegate Methods
extension AlbumViewController: ImageDetailDelegate
{
    func didSelectImage(atIndexPath indexPath: IndexPath) {
        // Album section presented?
        var imageIndexPath = indexPath
        if let firstSectionID = currentSnapshot.sectionIdentifiers.first,
           firstSectionID == pwgAlbumGroup.none.sectionKey {
            imageIndexPath.section += 1
        }
        
        // Scroll view and prepare transition
        if collectionView?.numberOfSections ?? 0 > imageIndexPath.section,
           collectionView?.numberOfItems(inSection: imageIndexPath.section) ?? 0 > imageIndexPath.item
        {
            // Scroll view to center image
            collectionView?.scrollToItem(at: imageIndexPath, at: .centeredVertically, animated: true)
            
            // Prepare variables for transitioning delegate
            if let selectedCell = collectionView?.cellForItem(at: imageIndexPath) as? ImageCollectionViewCell {
                animatedCell = selectedCell
                albumViewSnapshot = view.snapshotView(afterScreenUpdates: false)
                cellImageViewSnapshot = selectedCell.snapshotView(afterScreenUpdates: false)
                navBarSnapshot = navigationController?.navigationBar.snapshotView(afterScreenUpdates: false)
            }
        }
    }
}
