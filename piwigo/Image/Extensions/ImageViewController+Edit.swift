//
//  ImageViewController+Edit.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 19/06/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgCacheKit

// MARK: Edit Image Propertites
extension ImageViewController
{
    func editParamsAction() -> UIAction {
        // Edit image parameters
        let action = UIAction(title: String(localized: "imageOptions_properties", comment: "Modify Properties"),
                              image: UIImage(systemName: "pencil"),
                              handler: { [weak self] _ in
            guard let self else { return }
            // Edit image properties
            self.editImage()
        })
        action.accessibilityIdentifier = "Edit Parameters"
        return action
    }

    @objc func editImage() {
        guard let imageData = imageData else { return }
        // Disable buttons during action
        setEnableStateOfButtons(false)

        // Present EditImageDetails view
        let editImageSB = UIStoryboard(name: "EditImageParamsViewController", bundle: nil)
        guard let editImageVC = editImageSB.instantiateViewController(withIdentifier: "EditImageParamsViewController") as? EditImageParamsViewController
        else { preconditionFailure("Could not instantiate EditImageParamsViewController") }
        editImageVC.userData = userData
        editImageVC.images = [imageData]
        editImageVC.delegate = self
        pushView(editImageVC, forButton: actionBarButton)
    }
}


// MARK: - Sync Metadata
extension ImageViewController
{
    /// Photos only: the properties of a video or a PDF file are not compared with its metadata
    @MainActor
    func syncMetadataAction() -> UIAction? {
        guard let imageData, imageData.isVideo == false, imageData.isPDF == false else { return nil }
        let action = UIAction(title: String(localized: "imageOptions_syncMetadata", comment: "Sync Metadata…"),
                              image: UIImage(systemName: "arrow.triangle.2.circlepath"),
                              handler: { [weak self] _ in
            self?.syncMetadata()
        })
        action.accessibilityIdentifier = "Sync Metadata"
        return action
    }

    @MainActor
    @objc func syncMetadata() {
        guard let imageData else { return }
        // Disable buttons during action
        setEnableStateOfButtons(false)

        // Present the comparison of the properties held by Piwigo with those of the file
        let syncSB = UIStoryboard(name: "SyncMetadataViewController", bundle: nil)
        guard let syncVC = syncSB.instantiateViewController(withIdentifier: "SyncMetadataViewController") as? SyncMetadataViewController
        else { preconditionFailure("Could not instantiate SyncMetadataViewController") }
        syncVC.userData = userData
        syncVC.images = [imageData]
        syncVC.albumID = categoryId
        syncVC.delegate = self
        pushView(syncVC, forButton: actionBarButton)
    }
}


// MARK: - SyncMetadataDelegate Methods
/// didDeselectImage(withID:) is shared with EditImageParamsDelegate
extension ImageViewController: SyncMetadataDelegate
{
    func didSyncMetadata(ofImageWithID imageID: Int64) {
        guard imageID == imageData?.pwgID else { return }
        // Title, description and metadata of the page
        setTitleViewFromImageData()
        if let imagePVC = pageViewController?.viewControllers?.first {
            (imagePVC as? ImageDetailViewController)?.updateImageMetadata(with: imageData)
            (imagePVC as? GifDetailViewController)?.updateImageMetadata(with: imageData)
        }
        if let metadataVC = metadataPanel.cardViewController ?? metadataPanel.viewController {
            configureMetadata(of: metadataVC)
        }
        // A replaced file was deleted from the cache
        (pageViewController?.viewControllers?.first as? ImageDetailViewController)?.downloadHighResImageIfMissing()
    }

    func didFinishSyncingMetadata() {
        setEnableStateOfButtons(true)
        updateNavBar()
    }
}


// MARK: - EditImageParamsDelegate Methods
extension ImageViewController: EditImageParamsDelegate
{
    func didDeselectImage(withID imageID: Int64) {
        // Should never be called when the properties of a single image are edited
    }

    func didChangeImageParameters(_ params: Image) {
        // Update title view
        setTitleViewFromImageData()
        
        // Update image metadata
        if let imagePVC = pageViewController?.viewControllers?.first {
            (imagePVC as? ImageDetailViewController)?.updateImageMetadata(with: params)
            (imagePVC as? GifDetailViewController)?.updateImageMetadata(with: params)
            (imagePVC as? VideoDetailViewController)?.updateImageMetadata(with: params)
            (imagePVC as? PdfDetailViewController)?.updateImageMetadata(with: params)
        }
    }

    func didFinishEditingParameters() {
        // Enable buttons after action
        setEnableStateOfButtons(true)

        // Reload tab bar
        updateNavBar()
    }
}
