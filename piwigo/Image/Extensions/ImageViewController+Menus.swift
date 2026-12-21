//
//  ImageViewController+Menus.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 19/06/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit

// MARK: Menus
extension ImageViewController
{
    // MARK: - Albums
    /// - for copying images to another album
    /// - for moving images to another album
    /// - for setting an image as album thumbnail
    /// - for going to another album containing that image
    @MainActor
    func albumMenu() -> UIMenu {
        var children: [UIMenuElement?] = [copyAction(), moveAction()]
        if userData.hasAdminRights {
            children.append(setAsThumbnailAction())
        }
        children.append(goToAlbumMenu())
        return UIMenu(title: "", image: nil,
                      identifier: UIMenu.Identifier("org.piwigo.image.albumMenu"),
                      options: .displayInline,
                      children: children.compactMap { $0 })
    }


    // MARK: - Image Preview
    /// - for showing the photo on the map when it is geotagged
    /// - for going to another album containing that image, unless the album menu proposes it
    /// Returns nil when there is no other album to go to and the photo is not geotagged.
    @MainActor
    func goToMenu(includesAlbums: Bool = true) -> UIMenu? {
        let children: [UIMenuElement] = [showOnMapAction(), includesAlbums ? goToAlbumMenu() : nil].compactMap({ $0 })
        if children.isEmpty { return nil }
        return UIMenu(title: "", image: nil,
                      identifier: UIMenu.Identifier("org.piwigo.image.goToMenu"),
                      options: UIMenu.Options.displayInline,
                      children: children)
    }


    // MARK: - Image Edition
    /// - for rotating image (not video, nor EPS, PDF, and GIF whose animation would be lost)
    /// - for adding or adjusting the location of a photo
    /// - for sharing the URL of the page presenting the image on the Piwigo server
    @MainActor
    func editMenu() -> UIMenu {
        // The properties held by Piwigo are modified and synced with the metadata from the info button of the toolbar
        var children: [UIMenuElement?] = [locationAction()]
        if ServerVars.shared.usesImageRotate, imageData.hasFullResThumbnail {
            children.append(rotateMenu())
        }
        children.append(shareLinkAction())
        return UIMenu(title: "", image: nil,
                      identifier: UIMenu.Identifier("org.piwigo.image.editMenu"),
                      options: .displayInline,
                      children: children.compactMap {$0} )
    }


    // MARK: - Image Sharing
    /// - for sharing the URL of the page presenting the image on the Piwigo server,
    ///   to the users who cannot edit the image (the edit menu proposes it to the others)
    @MainActor
    func shareMenu() -> UIMenu {
        return UIMenu(title: "", image: nil,
                      identifier: UIMenu.Identifier("org.piwigo.image.shareMenu"),
                      options: .displayInline,
                      children: [shareLinkAction()])
    }
}
