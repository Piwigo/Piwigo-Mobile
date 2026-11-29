//
//  AlbumViewController+Metadata.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 29/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgCacheKit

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
