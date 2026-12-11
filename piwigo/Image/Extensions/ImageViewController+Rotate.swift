//
//  ImageViewController+Rotate.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 17/02/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit

// MARK: Rotate Image
extension ImageViewController
{
    // MARK: - Menu
    @MainActor
    func rotateMenu() -> UIMenu? {
        // Check that the rotateImage plugin is installed and available
        guard ServerVars.shared.usesImageRotate else { return nil }
        return UIMenu(title: String(localized: "rotateImage_rotate", comment: "Rotate 90°…"),
                      image: imageData.rotateMenuImage,
                      identifier: UIMenu.Identifier("org.piwigo.piwigoImage.rotate"),
                      children: [rotateRightAction(), rotateLeftAction()])
    }
    

    // MARK: - Actions
    @MainActor
    func rotateRightAction() -> UIAction {
        // Rotate image right
        let action = UIAction(title: String(localized: "rotateImage_right", comment: "Clockwise"),
                              image: UIImage(systemName: "rotate.right"),
                              handler: { [weak self] _ in
            guard let self else { return }
            // Edit image informations
            self.rotateImage(by: CGFloat(-.pi/2.0))
        })
        action.accessibilityIdentifier = "Rotate Right"
        return action
    }

    @MainActor
    func rotateLeftAction() -> UIAction {
        // Rotate image left
        let action = UIAction(title: String(localized: "rotateImage_left", comment: "Counterclockwise"),
                              image: UIImage(systemName: "rotate.left"),
                              handler: { [weak self] _ in
            guard let self else { return }
            // Edit image informations
            self.rotateImage(by: CGFloat(.pi/2.0))
        })
        action.accessibilityIdentifier = "Rotate Left"
        return action
    }


    // MARK: - Rotate Image
    @MainActor
    @objc func rotateImage(by angle: CGFloat) {
        guard let imageData = imageData else { return }
        // Disable buttons during action
        setEnableStateOfButtons(false)

        // Display HUD during rotation
        showHUD(withTitle: String(localized: "rotateSingleImageHUD_rotating", comment: "Rotating Photo…"))
        
        // Send request to Piwigo server
        Task {
            do throws(PwgKitError) {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                
                // Rotate thumbnails
                try await JSONManager.shared.rotateImage(withID: imageData.pwgID, by: angle)
                
                // Image rotated successfully ► Rotate thumbnails in cache
                /// Image data not always immediately available from server.
                /// We rotate the images stored in cache instead of downloading them.
                imageData.rotateThumbnails(by: angle)
                
                // Update UI
                await MainActor.run {
                    // Rotate image view
                    if let imageDVC = pageViewController?.viewControllers?.first as? ImageDetailViewController {
                        // Zoom out if needed
                        imageDVC.scrollView.setZoomScale(imageDVC.scrollView.minimumZoomScale, animated: true)
                        // Rotate image view
                        imageDVC.rotateImageView(by: angle) { [self] in
                            // Hide HUD
                            self.updateHUDwithSuccess { [self] in
                                self.hideHUD(afterDelay: pwgDelayHUD) { [self] in
                                    // Re-enable buttons
                                    self.setEnableStateOfButtons(true)
                                }
                            }
                        }
                    }
                    // Update thumbnails if needed
                    if let children = presentingViewController?.children {
                        let albumVCs = children.compactMap({$0 as? AlbumViewController}).filter({$0.categoryId != Int32.zero})
                        albumVCs.forEach { albumVC in
                            let visibleCells = albumVC.collectionView?.visibleCells ?? []
                            let imageCells = visibleCells.compactMap({$0 as? ImageCollectionViewCell})
                            if let cell = imageCells.first(where: { $0.imageData.pwgID == imageData.pwgID}) {
                                cell.config(withImageData: imageData, size: albumVC.imageSize, sortOption: albumVC.sortOption)
                            }
                        }
                    }
                    // Save changes
                    mainContext.saveIfNeeded()
                }
            }
            catch {
                self.rotateImageInDatabaseError(error)
            }
        }
    }
    
    @MainActor
    private func rotateImageInDatabaseError(_ error: PwgKitError) {
        // Session logout required?
        if error.requiresLogout, userData.pwgID != 0 {
            ClearCache.closeSessionWithPwgError(from: self, error: error)
            return
        }
        
        // Hide HUD
        self.hideHUD { [self] in
            // Plugin rotateImage installed?
            let title = String(localized: "rotateImageFail_title", comment: "Rotation Failed")
            var message = ""
            if error.pluginMissing {
                message = String(localized: "rotateImageFail_plugin", comment: "The rotateImage plugin is not activated.")
            }
            else {
                message = String(localized: "rotateImageFail_message", comment: "Image could not be rotated")
            }
            
            // Report error
            self.dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) { [self] in
                // Re-enable buttons
                setEnableStateOfButtons(true)
            }
        }
    }
}


// MARK: - Rotate Menu Icon
extension Image
{
    /// Icon of the command Rotate 90°…, a rectangle in the orientation of the photo.
    /// These symbols appeared in iOS 17: the command has no icon in earlier versions.
    var rotateMenuImage: UIImage? {
        guard #available(iOS 17.0, *) else { return nil }
        let isPortrait = (fullRes?.height ?? 0) > (fullRes?.width ?? 0)
        return UIImage(systemName: isPortrait ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
    }
}
