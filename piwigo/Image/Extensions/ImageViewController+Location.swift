//
//  ImageViewController+Location.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 22/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Adds or adjusts the location written in the file of a photo, before Piwigo 17. Since then,
//  the location is a property changed without replacing the file, see EditImageParamsViewController+Location.swift.
//

import Foundation
import UIKit
import CoreLocation
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgMetadataKit
import PwgUIKit

// MARK: Add or Adjust Location
extension ImageViewController
{
    // MARK: - Location Panel
    /// Before Piwigo 17, the server reads the location from the files only: admins can change it for the formats
    /// which ImageIO rewrites and the server reads. It is then a property edited with the others.
    @MainActor
    func canEditLocationOfFile(of image: Image?) -> Bool {
        guard ImagesSetInfoRequest.canSetLocation == false, userData.hasAdminRights, let image else { return false }
        return image.isVideo == false && image.isPDF == false && image.fileName.isEmpty == false
            && ImageGpsWriter.canWriteLocation(inFileWithExtension: URL(fileURLWithPath: image.fileName).pathExtension)
    }

    /// Called by the location of the metadata panel
    @MainActor
    func editLocation() {
        guard let imageData, canEditLocationOfFile(of: imageData) else { return }
        // Disable buttons during action
        setEnableStateOfButtons(false)

        // Present the panel choosing the location
        let locationSB = UIStoryboard(name: "LocationPanelViewController", bundle: nil)
        guard let locationVC = locationSB.instantiateViewController(withIdentifier: "LocationPanelViewController") as? LocationPanelViewController
        else { preconditionFailure("Could not instantiate LocationPanelViewController") }
        let metadataVC = metadataPanel.cardViewController ?? metadataPanel.viewController
        locationVC.originalCoordinate = metadataVC?.coordinate ?? imageData.storedLocation?.coordinate
        locationVC.imageIDs = [imageData.pwgID]
        locationVC.delegate = self
        pushView(locationVC, forButton: actionBarButton)
    }


    // MARK: - Update
    /// Writes the location in the original file and replaces the one of the server, then refreshes the cache
    @MainActor
    func updateLocation(ofImageWithID imageID: Int64?, to coordinate: CLLocationCoordinate2D) {
        guard let imageData, imageData.pwgID == imageID, canEditLocationOfFile(of: imageData) else {
            setEnableStateOfButtons(true)
            return
        }
        let source = SyncMetadataSource(imageData)
        let albumID = categoryId
        let latitude = coordinate.latitude, longitude = coordinate.longitude

        // The HUD shows the progress of the download then of the upload
        showHUD(withTitle: String(localized: "locationHUD_updating", comment: "Updating Location…"), inMode: .determinate)

        Task {
            do {
                try await LoginUtilities().checkSessionOfCurrentUser()
                var newInfo = try await SyncMetadataFiles.replaceFile(of: source, albumID: albumID, progress: { fraction in
                    Task { @MainActor in self.updateHUD(withProgress: fraction) }
                }, writing: { sourceURL, modifiedURL in
                    try ImageGpsWriter.write(latitude: latitude, longitude: longitude, from: sourceURL, to: modifiedURL)
                })
                // The checksum changed: the files in cache are deleted, those of the new file will be downloaded
                newInfo.fixingUnknowns()
                try await ImageProvider().importImages([newInfo], inAlbum: albumID, sort: .albumDefault)
                locationDidChange()
            }
            catch {
                // Session logout required?
                if let error = error as? PwgKitError, error.requiresLogout, userData.pwgID != 0 {
                    ClearCache.closeSessionWithPwgError(from: self, error: error)
                    return
                }
                showLocationError(error.localizedDescription)
            }
        }
    }

    /// The server holds the new location: the page, the menu and the metadata show it
    @MainActor
    private func locationDidChange() {
        updateHUDwithSuccess { [self] in
            hideHUD(afterDelay: pwgDelayHUD) { [self] in
                setEnableStateOfButtons(true)
                updateNavBar()
                if let metadataVC = metadataPanel.cardViewController ?? metadataPanel.viewController {
                    configureMetadata(of: metadataVC)
                }
                (pageViewController?.viewControllers?.first as? ImageDetailViewController)?.downloadHighResImageIfMissing()
            }
        }
    }

    @MainActor
    private func showLocationError(_ errorMessage: String) {
        hideHUD { [self] in
            setEnableStateOfButtons(true)
            let alert = UIAlertController(title: String(localized: "locationFail_title", comment: "Location Not Updated"),
                                          message: String.localizedStringWithFormat(
                                            String(localized: "locationFail_message", comment: "The location of the photo could not be changed.\n%@"),
                                            errorMessage),
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: Localized.dismiss, style: .cancel))
            alert.view.tintColor = PwgColor.tintColor
            present(alert, animated: true) {
                alert.view.tintColor = PwgColor.tintColor
            }
        }
    }
}


// MARK: - LocationPanelDelegate Methods
extension ImageViewController: LocationPanelDelegate
{
    func locationPanel(_ panel: LocationPanelViewController, didChoose coordinate: CLLocationCoordinate2D) {
        updateLocation(ofImageWithID: panel.imageIDs.first, to: coordinate)
    }

    func locationPanelDidCancel(_ panel: LocationPanelViewController) {
        setEnableStateOfButtons(true)
    }
}
