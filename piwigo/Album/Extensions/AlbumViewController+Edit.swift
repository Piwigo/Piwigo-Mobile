//
//  AlbumViewController+Edit.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 06/05/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import CoreLocation
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit
import PwgMetadataKit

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


// MARK: - Add or Adjust Location
/// The Piwigo API cannot set the latitude and longitude of an image: the server reads them from the file,
/// so the app writes the GPS tags into the original files and replaces the files of the images on the server.
extension AlbumViewController
{
    /// Photos whose file can hold a location: JPEG, TIFF and HEIF files. Videos and other files are left unchanged.
    private func locatableImages(withIDs imageIDs: Set<Int64>) -> [Image] {
        return (images.fetchedObjects ?? []).filter { image in
            imageIDs.contains(image.pwgID) && image.isVideo == false && image.isPDF == false
                && image.fileName.isEmpty == false
                && ImageGpsWriter.canWriteLocation(inFileWithExtension: URL(fileURLWithPath: image.fileName).pathExtension)
        }
    }

    /// Location known by the server, nil if the photo has none
    private func coordinate(of image: Image) -> CLLocationCoordinate2D? {
        guard image.latitude != 0.0, image.longitude != 0.0 else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: image.latitude, longitude: image.longitude)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    /// The location shared by the photos having one, nil if none has a location or if they were taken at different places
    private func sharedCoordinate(of photos: [Image]) -> CLLocationCoordinate2D? {
        let coordinates = photos.compactMap { coordinate(of: $0) }
        guard let first = coordinates.first,
              coordinates.allSatisfy({ abs($0.latitude - first.latitude) <= 1e-5 && abs($0.longitude - first.longitude) <= 1e-5 })
        else { return nil }
        return first
    }

    /// "Adjust Location" when all photos have a location, "Add Location" otherwise.
    /// The locations of the photos whose data is incomplete are only known once the data is retrieved.
    func locationAction() -> UIAction? {
        let photos = locatableImages(withIDs: selectedImageIDs)
        guard photos.isEmpty == false else { return nil }
        let hasLocation = photos.allSatisfy { coordinate(of: $0) != nil }
        let title = hasLocation
            ? String(localized: "imageOptions_adjustLocation", comment: "Adjust Location")
            : String(localized: "imageOptions_addLocation", comment: "Add Location")
        let actionId = UIAction.Identifier("org.piwigo.images.location")
        let action = UIAction(title: title, image: UIImage(systemName: "mappin.and.ellipse"),
                              identifier: actionId, handler: { [weak self] _ in
            guard let self else { return }
            let imageIDs = Set(locatableImages(withIDs: selectedImageIDs).map(\.pwgID))
            initSelection(ofImagesWithIDs: imageIDs, beforeAction: .editLocation, contextually: false)
        })
        action.accessibilityIdentifier = hasLocation ? "Adjust Location" : "Add Location"
        return action
    }

    /// Presents the panel showing where the photos were taken, or as for a single photo if none has a location
    @MainActor
    func editLocation(ofImagesWithIDs imageIDs: Set<Int64>) {
        let photos = locatableImages(withIDs: imageIDs)
        guard photos.isEmpty == false else {
            setEnableStateOfButtons(true)
            return
        }

        let locationSB = UIStoryboard(name: "LocationPanelViewController", bundle: nil)
        guard let locationVC = locationSB.instantiateViewController(withIdentifier: "LocationPanelViewController") as? LocationPanelViewController
        else { preconditionFailure("Could not instantiate LocationPanelViewController") }
        let thumbnailSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
        locationVC.photos = photos.compactMap { photo in
            guard let coordinate = coordinate(of: photo) else { return nil }
            return LocationPanelPhoto(imageID: photo.pwgID, coordinate: coordinate,
                                      thumbnailURL: photo.url(forMaxSize: thumbnailSize), thumbnailSize: thumbnailSize,
                                      serverID: photo.server?.uuid, fileSize: photo.fileSize)
        }
        locationVC.originalCoordinate = sharedCoordinate(of: photos)
        locationVC.imageIDs = Set(photos.map(\.pwgID))
        locationVC.unknownLocationCount = photos.filter { coordinate(of: $0) == nil }.count
        locationVC.delegate = self
        pushView(locationVC, forButton: actionBarButton)
    }

    /// Replaces the files of the photos one after the other, then refreshes the cache
    @MainActor
    private func updateLocation(ofImagesWithIDs imageIDs: Set<Int64>, to coordinate: CLLocationCoordinate2D) {
        let sources = locatableImages(withIDs: imageIDs).map(SyncMetadataSource.init)
        guard sources.isEmpty == false else {
            setEnableStateOfButtons(true)
            return
        }
        let albumID = categoryId
        let latitude = coordinate.latitude, longitude = coordinate.longitude

        navigationController?.showHUD(withTitle: String(localized: "locationHUD_updating", comment: "Updating Location…"),
                                      inMode: .determinate)
        Task {
            var failures = [any Error]()
            do {
                try await LoginUtilities().checkSessionOfCurrentUser()
            } catch {
                didFailUpdatingLocation(with: [error], total: sources.count)
                return
            }
            for (index, source) in sources.enumerated() {
                let start = Float(index) / Float(sources.count), span = 1 / Float(sources.count)
                do {
                    var newInfo = try await SyncMetadataFiles.replaceFile(of: source, albumID: albumID, progress: { fraction in
                        Task { @MainActor in self.navigationController?.updateHUD(withProgress: start + span * fraction) }
                    }, writing: { sourceURL, modifiedURL in
                        try ImageGpsWriter.write(latitude: latitude, longitude: longitude, from: sourceURL, to: modifiedURL)
                    })
                    // The checksum changed: the files in cache are deleted, those of the new file will be downloaded
                    newInfo.fixingUnknowns()
                    try await ImageProvider().importImages([newInfo], inAlbum: albumID, sort: .albumDefault)
                } catch {
                    // Logout required: no use trying the next photos
                    if let error = error as? PwgKitError, error.requiresLogout, userData.pwgID != 0 {
                        await navigationController?.hideHUD()
                        ClearCache.closeSessionWithPwgError(from: self, error: error)
                        return
                    }
                    failures.append(error)
                }
                navigationController?.updateHUD(withProgress: start + span)
            }

            if failures.isEmpty {
                navigationController?.updateHUDwithSuccess { [self] in
                    navigationController?.hideHUD(afterDelay: pwgDelayHUD) { [self] in
                        cancelSelect()
                    }
                }
            } else {
                didFailUpdatingLocation(with: failures, total: sources.count)
            }
        }
    }

    /// The selection is kept so that the user can try again
    @MainActor
    private func didFailUpdatingLocation(with failures: [any Error], total: Int) {
        navigationController?.hideHUD { [self] in
            setEnableStateOfButtons(true)
            var errorText = failures.last?.localizedDescription ?? ""
            if total > 1 {
                errorText = String.localizedStringWithFormat(
                    String(localized: "locationFail_count", comment: "Photos not updated: %1$lld of %2$lld"),
                    failures.count, total) + "\n" + errorText
            }
            let format = total > 1
                ? String(localized: "locationFail_messagePlural", comment: "The location of the photos could not be changed.\n%@")
                : String(localized: "locationFail_message", comment: "The location of the photo could not be changed.\n%@")
            let alert = UIAlertController(title: String(localized: "locationFail_title", comment: "Location Not Updated"),
                                          message: String.localizedStringWithFormat(format, errorText),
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
extension AlbumViewController: LocationPanelDelegate
{
    func locationPanel(_ panel: LocationPanelViewController, didChoose coordinate: CLLocationCoordinate2D) {
        updateLocation(ofImagesWithIDs: panel.imageIDs, to: coordinate)
    }

    func locationPanelDidCancel(_ panel: LocationPanelViewController) {
        setEnableStateOfButtons(true)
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
