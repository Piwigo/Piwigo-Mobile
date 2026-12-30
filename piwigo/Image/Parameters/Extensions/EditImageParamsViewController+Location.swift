//
//  EditImageParamsViewController+Location.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 30/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  The location stored in the database of the server, changed with the other properties since Piwigo 17.
//  Older servers read it from the files only: it is then presented but cannot be changed here.
//

import CoreLocation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgMetadataKit
import PwgUIKit

extension EditImageParamsViewController
{
    // MARK: - Table
    var canEditLocation: Bool {
        return ImagesSetInfoRequest.canSetLocation
    }

    /// Presents another location, or none
    func presentLocation(_ location: ImageLocation?) {
        let oldRows = rows(of: .location)
        guard locationDetails.setCoordinate(location?.coordinate) else {
            // Same location, whose colour may change
            if indexPath(of: .address) != nil { reloadAddressRow() } else { reloadLocationSection() }
            return
        }
        if oldRows == rows(of: .location), let indexPath = indexPath(of: .map),
           let mapCell = editImageParamsTableView.cellForRow(at: indexPath) as? MapTableViewCell {
            /// The map is updated where it is: a new cell would be grey until its map is rendered
            locationDetails.configure(mapCell)
            reloadAddressRow()
        } else {
            reloadLocationSection()
        }
        locationDetails.requestAddress()
    }

    private func reloadLocationSection() {
        guard let section = sections.firstIndex(of: .location) else { return }
        UIView.performWithoutAnimation {
            editImageParamsTableView.reloadSections(IndexSet(integer: section), with: .none)
        }
    }

    func reloadAddressRow() {
        guard isViewLoaded, let tableView = editImageParamsTableView, let indexPath = indexPath(of: .address),
              tableView.numberOfSections > indexPath.section,
              tableView.numberOfRows(inSection: indexPath.section) > indexPath.row
        else { return }
        UIView.performWithoutAnimation {
            tableView.reloadRows(at: [indexPath], with: .none)
        }
    }


    // MARK: - Actions
    /// Proposes to copy the coordinates and to open Maps and, since Piwigo 17, to adjust and to remove the location
    func presentLocationActions() {
        var actions = [UIAlertAction]()
        if canEditLocation {
            actions.append(UIAlertAction(title: String(localized: "imageOptions_adjustLocation", comment: "Adjust Location"),
                                         style: .default) { [weak self] _ in
                self?.editLocation()
            })
            actions.append(UIAlertAction(title: String(localized: "imageOptions_removeLocation", comment: "Remove Location"),
                                         style: .destructive) { [weak self] _ in
                self?.didChooseLocation(nil)
            })
        }
        guard let alert = locationDetails.actionSheet(adding: actions) else { return }
        present(alert, animated: true) {
            // Bugfix: iOS9 - Tint not fully Applied without Reapplying
            alert.view.tintColor = PwgColor.tintColor
        }
    }

    /// Presents the panel choosing the location of the photos
    func editLocation() {
        guard canEditLocation else { return }
        removePickersIfNeeded()

        let locationSB = UIStoryboard(name: "LocationPanelViewController", bundle: nil)
        guard let locationVC = locationSB.instantiateViewController(withIdentifier: "LocationPanelViewController") as? LocationPanelViewController
        else { preconditionFailure("Could not instantiate LocationPanelViewController") }
        locationVC.delegate = self
        locationVC.isSavedWithProperties = true
        locationVC.imageIDs = Set(images.map(\.pwgID))
        if shouldUpdateLocation || images.count == 1 {
            // The location chosen for all photos, or the one of the photo
            locationVC.originalCoordinate = locationDetails.coordinate
        } else {
            // The panel shows where the photos were taken
            let thumbnailSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
            locationVC.photos = images.compactMap { image in
                guard let location = image.storedLocation else { return nil }
                return LocationPanelPhoto(imageID: image.pwgID, coordinate: location.coordinate,
                                          thumbnailURL: image.url(forMaxSize: thumbnailSize), thumbnailSize: thumbnailSize,
                                          serverID: image.server?.uuid, fileSize: image.fileSize)
            }
            /// The location shared by the photos having one, nil if they were taken at different places
            let locations = images.compactMap(\.storedLocation)
            if let first = locations.first, locations.allSatisfy({ $0.isSame(as: first) }) {
                locationVC.originalCoordinate = first.coordinate
            }
            locationVC.unknownLocationCount = images.count - locations.count
        }

        let navController = UINavigationController(rootViewController: locationVC)
        navController.modalPresentationStyle = .formSheet
        if view.layoutTraitCollection.hasRegularWidthAndHeight {
            navController.preferredContentSize = CGSize(width: pwgPadSettingsWidth,
                                                        height: ceil(view.windowBounds.height * 2 / 3))
        }
        present(navController, animated: true)
    }

    /// Keeps the location, or its removal, until the user saves the properties
    private func didChooseLocation(_ location: ImageLocation?) {
        // Nothing to update when all photos already have this location
        commonLocation = location
        shouldUpdateLocation = images.contains { ImageLocation.areSame($0.storedLocation, location) == false }
        presentLocation(location)
    }


    // MARK: - Error
    /// The other properties are saved: the editor is closed after the user has read the message
    func showLocationError(forImagesWithIDs imageIDs: Set<Int64>) {
        var errorText = PwgKitError.unexpectedError.localizedDescription
        if images.count > 1 {
            errorText = String.localizedStringWithFormat(
                String(localized: "locationFail_count", comment: "Photos not updated: %1$lld of %2$lld"),
                imageIDs.count, images.count) + "\n" + errorText
        }
        let format = images.count > 1
            ? String(localized: "locationFail_messagePlural", comment: "The location of the photos could not be changed.\n%@")
            : String(localized: "locationFail_message", comment: "The location of the photo could not be changed.\n%@")
        hideHUD { [self] in
            let alert = UIAlertController(title: String(localized: "locationFail_title", comment: "Location Not Updated"),
                                          message: String.localizedStringWithFormat(format, errorText),
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: Localized.dismiss, style: .cancel) { [weak self] _ in
                self?.didSaveParameters()
            })
            alert.view.tintColor = PwgColor.tintColor
            present(alert, animated: true) {
                alert.view.tintColor = PwgColor.tintColor
            }
        }
    }
}


// MARK: - LocationPanelDelegate Methods
extension EditImageParamsViewController: LocationPanelDelegate
{
    func locationPanel(_ panel: LocationPanelViewController, didChoose coordinate: CLLocationCoordinate2D) {
        guard let location = ImageLocation(coordinate) else { return }
        didChooseLocation(location)
    }

    func locationPanelDidCancel(_ panel: LocationPanelViewController) {
        // Nothing changes
    }
}
