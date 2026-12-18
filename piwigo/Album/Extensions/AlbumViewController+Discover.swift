//
//  AlbumViewController+Discover.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 04/05/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgCacheKit

// MARK: Discover Button
extension AlbumViewController
{
    func getDiscoverButton() -> UIBarButtonItem {
        var button: UIBarButtonItem!
        if #available(iOS 26.0, *) {
            button = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: discoverMenu())
        } else {
            // Fallback on previous version
            button = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: discoverMenu())
        }
        button.accessibilityIdentifier = "discover"
        button.accessibilityLabel = String(localized: "discoverMenu_title", comment: "Discover")
        return button
    }
}


// MARK: - Discover Menu
/// - for presenting favorite images if logged in
/// - for presenting the tag selector and then tagged images
/// - for presenting most visited images
/// - for presenting best rated images
/// - for presenting recent images
/// - for presenting the map of the photos whose location is known
extension AlbumViewController
{
    func discoverMenu() -> UIMenu {
        let menuId = UIMenu.Identifier("org.piwigo.discover")
        let children = [smartAlbumsMenu(), viewOptionsMenu(), settingsMenu()].compactMap { $0 }
        let menu = UIMenu(title: "", image: nil, identifier: menuId,
                          options: UIMenu.Options.displayInline,
                          children: children)
        return menu
    }
    
    func smartAlbumsMenu() -> UIMenu {
        let menuId = UIMenu.Identifier("org.piwigo.discover.smart")
        var children: [UIMenuElement] = [taggedAction(), mostVisitedAction(), bestRatedAction(), recentAction(), mapAction()]
        if ServerVars.shared.username.isEmpty == false,
           ServerVars.shared.username.lowercased() != "guest" {
            children.insert(favoritesAction(), at: 0)
        }
        let menu = UIMenu(title: "", image: nil, identifier: menuId,
                          options: UIMenu.Options.displayInline,
                          children: children)
        return menu
    }
    
    private func favoritesAction() -> UIAction {
        let actionId = UIAction.Identifier("Favorites")
        let action = UIAction(title: pwgSmartAlbum.favorites.name,
                              image: UIImage(systemName: "heart"),
                              identifier: actionId, handler: { [weak self] action in
            guard let self else { return }
            // Check that an album of favorites exists in cache (create it if necessary)
            guard let _ = try? AlbumProvider().getOrCreateAlbum(withID: pwgSmartAlbum.favorites.rawValue,
                                                                inContext: mainContext)
            else { return }
            
            // Present favorite images
            guard let favoritesVC = storyboard?.instantiateViewController(withIdentifier: "AlbumViewController") as? AlbumViewController
            else { preconditionFailure("Could not load AlbumViewController") }
            favoritesVC.categoryId = pwgSmartAlbum.favorites.rawValue
            navigationController?.pushViewController(favoritesVC, animated: true)
        })
        return action
    }
    
    private func taggedAction() -> UIAction {
        // Create action
        let actionId = UIAction.Identifier("Tagged")
        let action = UIAction(title: pwgSmartAlbum.tagged.name,
                              image: UIImage(systemName: "tag"),
                              identifier: actionId, handler: { [weak self] action in
            guard let self else { return }
            // Present tag selector
            discoverImagesByTag()
        })
        action.accessibilityIdentifier = "Tagged"
        return action
    }
    
    private func mostVisitedAction() -> UIAction {
        let actionId = UIAction.Identifier("Most visited")
        let action = UIAction(title: pwgSmartAlbum.visits.name,
                              image: UIImage(systemName: "person.3.fill"),
                              identifier: actionId, handler: { [weak self] action in
            guard let self else { return }
            // Present most visited images
            discoverImages(inCategoryId: pwgSmartAlbum.visits.rawValue)
        })
        return action
    }
    
    private func bestRatedAction() -> UIAction {
        let actionId = UIAction.Identifier("Best rated")
        let action = UIAction(title: pwgSmartAlbum.best.name,
                              image: UIImage(systemName: "star.leadinghalf.fill"),
                              identifier: actionId, handler: { [weak self] action in
            guard let self else { return }
            // Present best rated images
            discoverImages(inCategoryId: pwgSmartAlbum.best.rawValue)
        })
        return action
    }
    
    private func recentAction() -> UIAction {
        let actionId = UIAction.Identifier("Recent")
        let action = UIAction(title: pwgSmartAlbum.recent.name,
                              image: UIImage(systemName: "sparkles"),
                              identifier: actionId, handler: { [weak self] action in
            guard let self else { return }
            // Present recent images
            discoverImages(inCategoryId: pwgSmartAlbum.recent.rawValue)
        })
        return action
    }
}
    

// MARK: - Discover Images
extension AlbumViewController
{
    func discoverImages(inCategoryId categoryId: Int32) {
        // Check that a discover album exists in cache (create it if necessary)
        guard let _ = try? albumProvider.getOrCreateAlbum(withID: categoryId, inContext: mainContext)
        else { return }
        
        // Create and push Discover view
        guard let discoverVC = storyboard?.instantiateViewController(withIdentifier: "AlbumViewController") as? AlbumViewController
        else { preconditionFailure("Could not load AlbumImageTableViewController") }
        discoverVC.categoryId = categoryId
        self.navigationController?.pushViewController(discoverVC, animated: true)
    }
    
    func discoverImagesByTag() {
        // Push tag select view
        let tagSelectorSB = UIStoryboard(name: "TagSelectorViewController", bundle: nil)
        guard let tagSelectorVC = tagSelectorSB.instantiateViewController(withIdentifier: "TagSelectorViewController") as? TagSelectorViewController
        else { preconditionFailure("Could not load TagSelectorViewController") }
        tagSelectorVC.userData = userData
        tagSelectorVC.tagSelectedDelegate = self
        pushView(tagSelectorVC, forButton: discoverBarButton)
    }
}


// MARK: - TagSelectorViewDelegate Methods
extension AlbumViewController: @MainActor TagSelectorViewDelegate
{
    func pushTaggedImagesView(_ viewController: UIViewController) {
        // Push sub-album view
        navigationController?.pushViewController(viewController, animated: true)
    }
}
