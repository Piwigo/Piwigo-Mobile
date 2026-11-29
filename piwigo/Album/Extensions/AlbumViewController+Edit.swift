//
//  AlbumViewController+Edit.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 06/05/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgCacheKit

extension AlbumViewController
{
    // MARK: Edit Images Parameters Action
    func editParamsAction() -> UIAction {
        let actionId = UIAction.Identifier("org.piwigo.images.edit")
        let action = UIAction(title: String(localized: "imageOptions_properties", comment: "Modify Properties"),
                              image: UIImage(systemName: "pencil"),
                              identifier: actionId, handler: { [weak self] action in
           guard let self else { return }
           // Edit image informations
            editSelection()
        })
        action.accessibilityIdentifier = "editProperties"
        return action
    }


    // MARK: Edit Images Parameters
    @objc func editSelection() {
        initSelection(ofImagesWithIDs: selectedImageIDs, beforeAction: .edit, contextually: false)
    }

    @MainActor
    func editImages(withIDs imageIDs: Set<Int64>) {
        if imageIDs.isEmpty {
            // No image => End (should never happen)
            navigationController?.updateHUDwithSuccess() { [self] in
                navigationController?.hideHUD(afterDelay: pwgDelayHUD) { [self] in
                    cancelSelect()
                }
            }
            return
        }
        
        // Present EditImageParams view
        let editImageSB = UIStoryboard(name: "EditImageParamsViewController", bundle: nil)
        guard let editImageVC = editImageSB.instantiateViewController(withIdentifier: "EditImageParamsViewController") as? EditImageParamsViewController
        else { preconditionFailure("Could not load EditImageParamsViewController") }
        editImageVC.userData = userData
        let albumImages = images.fetchedObjects ?? []
        editImageVC.images = albumImages.filter({imageIDs.contains($0.pwgID)})
        editImageVC.delegate = self
        pushView(editImageVC, forButton: actionBarButton)
    }
}


// MARK: - Sync Metadata
extension AlbumViewController
{
    /// Offered when the selection contains photos: videos and PDF files are skipped
    func syncMetadataAction() -> UIAction? {
        guard selectedImageIDs.subtracting(selectedVideosIDs).isEmpty == false else { return nil }
        let actionId = UIAction.Identifier("org.piwigo.images.syncMetadata")
        let action = UIAction(title: String(localized: "imageOptions_syncMetadata", comment: "Sync Metadata…"),
                              image: UIImage(systemName: "arrow.triangle.2.circlepath"),
                              identifier: actionId, handler: { [weak self] _ in
            guard let self else { return }
            initSelection(ofImagesWithIDs: selectedImageIDs, beforeAction: .syncMetadata, contextually: false)
        })
        action.accessibilityIdentifier = "syncMetadata"
        return action
    }

    @MainActor
    func syncMetadata(ofImagesWithIDs imageIDs: Set<Int64>) {
        let albumImages = (images.fetchedObjects ?? []).filter({ imageIDs.contains($0.pwgID) })
        guard albumImages.isEmpty == false else {
            cancelSelect()
            return
        }

        // Present the comparison of the properties held by Piwigo with the metadata of the files
        let syncSB = UIStoryboard(name: "SyncMetadataViewController", bundle: nil)
        guard let syncVC = syncSB.instantiateViewController(withIdentifier: "SyncMetadataViewController") as? SyncMetadataViewController
        else { preconditionFailure("Could not load SyncMetadataViewController") }
        syncVC.userData = userData
        syncVC.images = albumImages
        syncVC.albumID = categoryId
        syncVC.delegate = self
        pushView(syncVC, forButton: actionBarButton)
    }
}


// MARK: - SyncMetadataDelegate Methods
/// didDeselectImage(withID:) is shared with EditImageParamsDelegate
extension AlbumViewController: SyncMetadataDelegate
{
    func didSyncMetadata(ofImageWithID imageID: Int64) {
        // The cells are updated by the fetched results controller
    }

    func didFinishSyncingMetadata() {
        cancelSelect()
    }
}


// MARK: - EditImageParamsDelegate Methods
extension AlbumViewController: @MainActor EditImageParamsDelegate
{
    func didDeselectImage(withID imageID: Int64) {
        // Deselect image
        deselectImages(withIDs: Set([imageID]))
        collectionView?.reloadData()
    }

    func didChangeImageParameters(_ params: Image) {
        // Refresh image cell
//        let indexPath = IndexPath(item: indexOfUpdatedImage, section: 0)
//        if imagesCollection?.indexPathsForVisibleItems.contains(indexPath) ?? false {
//            imagesCollection?.reloadItems(at: [indexPath])
//        }
    }

    func didFinishEditingParameters() {
        cancelSelect()
    }
}
