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
import PwgAPIKit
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


// MARK: - Rename Original File
extension ImageViewController
{
    /// Renames the original file in the database of Piwigo, keeping its extension.
    /// Nothing is renamed if another image is presented when the editing ends, e.g. after a page turn.
    @MainActor
    func renameOriginalFile(ofImageWithID imageID: Int64, to name: String) {
        guard let imageData, imageData.pwgID == imageID else {
            (metadataPanel.cardViewController ?? metadataPanel.viewController)?.reloadFileName()
            return
        }
        let fileExtension = (imageData.fileName as NSString).pathExtension
        let fileName = fileExtension.isEmpty ? name : "\(name).\(fileExtension)"
        guard fileName != imageData.fileName else { return }

        showHUD(withTitle: String(localized: "renameImageHUD_label", comment: "Renaming Original File…"))
        let paramsDict: [String : Any] = ["image_id" : imageID,
                                          "file" : fileName,
                                          "single_value_mode" : "replace"]
        Task { [weak self] in
            await self?.renameOriginalFile(ofImageWithID: imageID, as: fileName, with: paramsDict)
        }
    }

    /// Sends the new name to the server, then updates the cache and the views
    @MainActor
    private func renameOriginalFile(ofImageWithID imageID: Int64, as fileName: String,
                                    with paramsDict: [String : Any]) async {
        do throws(PwgKitError) {
            try await JSONManager.shared.setInfos(with: paramsDict)

            // Update the cache, the title and the metadata of the image if it is still the same
            if let image = imageData, image.pwgID == imageID {
                image.fileName = fileName
                mainContext.saveIfNeeded()
                didChangeImageParameters(image)
            }
            refreshMetadataSummary()
            updateHUDwithSuccess { [weak self] in
                self?.hideHUD(afterDelay: pwgDelayHUD) { }
            }
        }
        catch {
            // Restore the previous name in the table
            (metadataPanel.cardViewController ?? metadataPanel.viewController)?.reloadFileName()
            await self.hideHUD()
            self.dismissPiwigoError(
                withTitle: String(localized: "renameCategoyError_title", comment: "Rename Fail"),
                message: String(localized: "renameImageError_message", comment: "Failed to rename your image filename"),
                errorMessage: error.localizedDescription) { }
        }
    }
}


// MARK: - Sync Metadata
extension ImageViewController
{
    /// Photos only: the properties of a video or a PDF file are not compared with its metadata.
    /// The Sync button of the metadata panel or card presents the comparison.
    @MainActor
    var canSyncMetadata: Bool {
        guard let imageData else { return false }
        return imageData.isVideo == false && imageData.isPDF == false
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
        // The properties presented by the panel may have been replaced by those of the file
        (metadataPanel.cardSwitchViewController ?? metadataPanel.switchViewController)?.reloadProperties()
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
