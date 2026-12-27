//
//  AlbumViewController+Menu.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 12/04/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit

// MARK: - Contextual Menu
extension AlbumViewController {
    
    // MARK: - Update Collection & Menu
    func updateImageCollection(afterFetchingRanks shouldFetch: Bool = false) {
        if shouldFetch {
            // Some image ranks are unknown and must be retrieved
            startFetchingAlbumAndImages(withHUD: true)
        } else {
            // Re-fetch image collection
            try? images.performFetch()
            collectionView?.reloadData()
        }
    }

    func updateCollectionAndMenu(afterFetchingRanks shouldFetch: Bool = false) {
        // Re-fetch image collection
        updateImageCollection(afterFetchingRanks: shouldFetch)
        
        // Update menu
        // Not all users can select/deselect images
        var children = [UIMenuElement?]()
        if userData.canDownloadImages() || userData.canManageFavorites() {
            children = [selectMenu(enabled: albumData.nbImages != 0),
                        albumSectionMenu(), viewOptionsMenu()]
        } else {
            children = [albumSectionMenu(), viewOptionsMenu()]
        }
        let updatedMenu = selectBarButton?.menu?.replacingChildren(children.compactMap({$0}))
        selectBarButton?.menu = updatedMenu
    }
    

    // MARK: - Album View Options
    // Menu presenting vew options
    func viewOptionsMenu() -> UIMenu {
        // The sub-menus are rebuilt each time the menu is presented so that the
        // selected sort and group options always reflect the current settings,
        // even when the menu itself is not rebuilt after a change
        // (e.g. in the root album, or after using the segmented control of a section header).
        let deferred = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { completion([]); return }
            completion([sortMenu(), groupMenu(), showMenu()].compactMap({$0}))
        }
        let options: UIMenu.Options
        if #available(iOS 26.0, *) {
            options = []
        } else {
            // Fallback on previous version
            options = .displayInline
        }
        let menuId = UIMenu.Identifier("org.piwigo.view.options")
        return UIMenu(title: String(localized: "categoryView_options", comment: "View Options"),
                      image: nil, identifier: menuId, options: options, children: [deferred])
    }
    
    
    // MARK: - Sort Image
    /// - for selecting image sort options
    func sortMenu() -> UIMenu? {
        // No images in root album
        guard categoryId != pwgSmartAlbum.root.rawValue else { return nil }
        
        let options: UIMenu.Options = [.singleSelection]
        let menuId = UIMenu.Identifier("org.piwigo.images.sort")
        return UIMenu(title: String(localized: "categorySort_sort", comment: "Sort Images By…"),
                      image: nil, identifier: menuId, options: options,
                      children: [defaultSortAction(), titleSortAction(),
                                 createdSortAction(), postedSortAction(),
                                 ratingSortAction(), visitsSortAction(),
                                 manualSortAction(), randomSortAction()].compactMap({$0}))
    }
    
    func defaultSortAction() -> UIAction? {
        // Unavailable when presenting some smart albums
        let unwantedAlbums = [pwgSmartAlbum.visits.rawValue, pwgSmartAlbum.best.rawValue]
        if unwantedAlbums.contains(categoryId) {
            return nil
        }
        
        let actionId = UIAction.Identifier("org.piwigo.images.sort.default")
        let isActive = sortOption == .albumDefault
        let action = UIAction(title: pwgImageSort.albumDefault.name,
                              image: nil, identifier: actionId,
                              state: isActive ? .on : .off, handler: { [weak self] action in
            guard let self else { return }
            // Should sorting be changed?
            if isActive { return }
            
            // Change image sorting
            sortOption = .albumDefault
            unsafe images.delegate = nil
            images = data.images(sortedBy: .albumDefault)
            unsafe images.delegate = self
            updateCollectionAndMenu()
        })
        action.accessibilityIdentifier = "DefaultSort"
        return action
    }
    
    func titleSortAction() -> UIAction? {
        // Unavailable when presenting some smart albums
        let unwantedAlbums = [pwgSmartAlbum.visits.rawValue, pwgSmartAlbum.best.rawValue]
        if unwantedAlbums.contains(categoryId) {
            return nil
        }
        var action: UIAction?
        let actionId = UIAction.Identifier("org.piwigo.images.sort.title")
        let title = String(localized: "categorySort_name", comment: "Photo Title")
        switch sortOption {
        case .nameAscending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .nameDescending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .nameDescending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        case .nameDescending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .nameAscending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .nameAscending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        default:
            action = UIAction(title: title, subtitle: nil, image: nil,
                              identifier: actionId, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .nameAscending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .nameAscending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        }
        action?.accessibilityIdentifier = "TitleSort"
        return action
    }
    
    func createdSortAction() -> UIAction? {
        // Unavailable when presenting some smart albums
        let unwantedAlbums = [pwgSmartAlbum.visits.rawValue, pwgSmartAlbum.best.rawValue]
        if unwantedAlbums.contains(categoryId) {
            return nil
        }
        
        var action: UIAction?
        let actionId = UIAction.Identifier("org.piwigo.images.sort.created")
        let title = String(localized: "categorySort_dateCreated", comment: "Date Created")
        switch sortOption {
        case .dateCreatedAscending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .dateCreatedDescending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .dateCreatedDescending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        case .dateCreatedDescending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .dateCreatedAscending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .dateCreatedAscending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        default:
            action = UIAction(title: title, subtitle: nil, image: nil,
                              identifier: actionId, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .dateCreatedDescending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .dateCreatedDescending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        }
        action?.accessibilityIdentifier = "CreatedSort"
        return action
    }
    
    func postedSortAction() -> UIAction? {
        // Unavailable when presenting some smart albums
        let unwantedAlbums = [pwgSmartAlbum.visits.rawValue, pwgSmartAlbum.best.rawValue]
        if unwantedAlbums.contains(categoryId) {
            return nil
        }
        
        var action: UIAction?
        let actionId = UIAction.Identifier("org.piwigo.images.sort.posted")
        let title = String(localized: "categorySort_datePosted", comment: "Date Posted")
        switch sortOption {
        case .datePostedAscending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .datePostedDescending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .datePostedDescending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        case .datePostedDescending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .datePostedAscending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .datePostedAscending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        default:
            action = UIAction(title: title, subtitle: nil, image: nil,
                              identifier: actionId, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .datePostedDescending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .datePostedDescending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        }
        action?.accessibilityIdentifier = "PostedSort"
        return action
    }
    
    func ratingSortAction() -> UIAction? {
        // Unavailable when presenting some smart albums
        let unwantedAlbums = [pwgSmartAlbum.visits.rawValue]
        if unwantedAlbums.contains(categoryId) {
            return nil
        }
        
        var action: UIAction?
        let actionId = UIAction.Identifier("org.piwigo.images.sort.rate")
        let title = String(localized: "categorySort_ratingScore", comment: "Rating Score")
        switch sortOption {
        case .ratingScoreAscending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .ratingScoreDescending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .ratingScoreDescending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        case .ratingScoreDescending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .ratingScoreAscending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .ratingScoreAscending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        default:
            action = UIAction(title: title, subtitle: nil, image: nil,
                              identifier: actionId, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .ratingScoreDescending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .ratingScoreDescending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        }
        action?.accessibilityIdentifier = "RatingSort"
        return action
    }
    
    func visitsSortAction() -> UIAction? {
        // Unavailable when presenting some smart albums
        let unwantedAlbums = [pwgSmartAlbum.best.rawValue]
        if unwantedAlbums.contains(categoryId) {
            return nil
        }
        
        var action: UIAction?
        let actionId = UIAction.Identifier("org.piwigo.images.sort.visits")
        let title = String(localized: "categorySort_visits", comment: "Visits")
        switch sortOption {
        case .visitsAscending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .visitsDescending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .visitsDescending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        case .visitsDescending:
            action = UIAction(title: title, subtitle: sortOption.shortName,
                              image: nil, identifier: actionId,
                              state: .on, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .visitsAscending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .visitsAscending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        default:
            action = UIAction(title: title, subtitle: nil, image: nil,
                              identifier: actionId, handler: { [weak self] action in
                guard let self else { return }
                sortOption = .visitsDescending
                unsafe images.delegate = nil
                images = data.images(sortedBy: .visitsDescending)
                unsafe images.delegate = self
                updateCollectionAndMenu()
            })
        }
        action?.accessibilityIdentifier = "VisitsSort"
        return action
    }
    
    func manualSortAction() -> UIAction? {
        // Unavailable when presenting some smart albums
        let unwantedAlbums = [pwgSmartAlbum.visits.rawValue, pwgSmartAlbum.best.rawValue]
        if unwantedAlbums.contains(categoryId) {
            return nil
        }
        
        let actionId = UIAction.Identifier("org.piwigo.images.sort.manual")
        let isActive = sortOption == .rankAscending
        let action = UIAction(title: pwgImageSort.rankAscending.name,
                              image: nil, identifier: actionId,
                              state: isActive ? .on : .off, handler: { [weak self] action in
            guard let self else { return }
            // Should sorting be changed?
            if isActive { return }
            
            // Change image sorting
            sortOption = .rankAscending
            unsafe images.delegate = nil
            images = data.images(sortedBy: .rankAscending)
            unsafe images.delegate = self
            let shouldFetch = images.fetchedObjects?.first(where: {$0.rankManual == Int64.min}) != nil
            updateCollectionAndMenu(afterFetchingRanks: shouldFetch)
        })
        action.accessibilityIdentifier = "ManualSort"
        return action
    }

    func randomSortAction() -> UIAction? {
        // Unavailable when presenting some smart albums
        let unwantedAlbums = [pwgSmartAlbum.visits.rawValue, pwgSmartAlbum.best.rawValue]
        if unwantedAlbums.contains(categoryId) {
            return nil
        }
        
        let actionId = UIAction.Identifier("org.piwigo.images.sort.random")
        let isActive = sortOption == .random
        let action = UIAction(title: String(localized: "categorySort_randomly", comment: "Randomly"),
                              image: nil, identifier: actionId,
                              state: isActive ? .on : .off, handler: { [weak self] action in
            guard let self else { return }
            // Should sorting be changed?
            if isActive { return }
            
            // Change image sorting
            sortOption = .random
            unsafe images.delegate = nil
            images = data.images(sortedBy: .random)
            unsafe images.delegate = self
            let shouldFetch = images.fetchedObjects?.first(where: {$0.rankRandom == Int64.min}) != nil
            updateCollectionAndMenu(afterFetchingRanks: shouldFetch)
        })
        action.accessibilityIdentifier = "RandomSort"
        return action
    }
    

    // MARK: - Group Images Options
    /// - for choosing how to group images
    func groupMenu() -> UIMenu? {
        // No images in root album
        guard categoryId != pwgSmartAlbum.root.rawValue else { return nil }
        
        // Only available when images are sorted by date
        guard let sortKey = images.fetchRequest.sortDescriptors?.first?.key,
              [#keyPath(Image.dateCreated), #keyPath(Image.datePosted)].contains(sortKey)
        else { return nil }
        
        // Create a menu for selecting how to group images
        let options: UIMenu.Options = [.singleSelection]
        let children = [byDayAction(), byWeekAction(), byMonthAction(), byNoneAction()].compactMap({$0})
        return UIMenu(title: String(localized: "categoryView_group", comment: "Group Images By…"),
                      image: nil,
                      identifier: UIMenu.Identifier("org.piwigo.images.group.main"),
                      options: options,
                      children: children)
    }
    
    func byDayAction() -> UIAction? {
        let isActive = AlbumVars.shared.defaultGroup == .day
        let action = UIAction(title: String(localized: "Day", comment: "Day"), image: nil,
                              identifier: UIAction.Identifier("org.piwigo.images.group.day"),
                              state: isActive ? .on : .off,
                              handler: { [weak self] action in
            guard let self else { return }
            // Should image grouping be changed?
            if isActive { return }
            
            // Change image grouping
            unsafe images.delegate = nil
            images = data.images(groupedBy: .day)
            unsafe images.delegate = self
            updateCollectionAndMenu()
        })
        action.accessibilityIdentifier = "groupByDay"
        return action
    }
    
    func byWeekAction() -> UIAction? {
        let isActive = AlbumVars.shared.defaultGroup == .week
        let action = UIAction(title: String(localized: "Week", comment: "Week"), image: nil,
                              identifier: UIAction.Identifier("org.piwigo.images.group.week"),
                              state: isActive ? .on : .off,
                              handler: { [weak self] action in
            guard let self else { return }
            // Should image grouping be changed?
            if isActive { return }
            
            // Change image grouping
            unsafe images.delegate = nil
            images = data.images(groupedBy: .week)
            unsafe images.delegate = self
            updateCollectionAndMenu()
        })
        action.accessibilityIdentifier = "groupByWeek"
        return action
    }
    
    func byMonthAction() -> UIAction? {
        let isActive = AlbumVars.shared.defaultGroup == .month
        let action = UIAction(title: String(localized: "Month", comment: "Month"), image: nil,
                              identifier: UIAction.Identifier("org.piwigo.images.group.month"),
                              state: isActive ? .on : .off,
                              handler: { [weak self] action in
            guard let self else { return }
            // Should sorting be changed?
            if isActive { return }
            
            // Should image grouping be changed?
            unsafe images.delegate = nil
            images = data.images(groupedBy: .month)
            unsafe images.delegate = self
            updateCollectionAndMenu()
        })
        action.accessibilityIdentifier = "groupByMonth"
        return action
    }
    
    func byNoneAction() -> UIAction? {
        let isActive = AlbumVars.shared.defaultGroup == .none
        let action = UIAction(title: String(localized: "None", comment: "None"), image: nil,
                              identifier: UIAction.Identifier("org.piwigo.images.group.none"),
                              state: isActive ? .on : .off,
                              handler: { [weak self] action in
            guard let self else { return }
            // Should image grouping be changed?
            if isActive { return }
            
            // Change image grouping
            unsafe images.delegate = nil
            images = data.images(groupedBy: .none)
            unsafe images.delegate = self
            updateCollectionAndMenu()
        })
        action.accessibilityIdentifier = "groupByNone"
        return action
    }
    

    // MARK: - Show Options
    /// - for choosing whether to show the album description, image titles and sub-album descriptions
    func showMenu() -> UIMenu? {
        // Create a menu for selecting what to show
        let children = [showHideAlbumDescriptionAction(), showHideTitlesAction(),
                        showHideDescriptionsAction()].compactMap({$0})
        return UIMenu(title: String(localized: "categoryView_show", comment: "Show…"),
                      image: nil,
                      identifier: UIMenu.Identifier("org.piwigo.images.show.main"),
                      options: categoryId == Int32.zero ? .displayInline : [],
                      children: children)
    }

    func showHideAlbumDescriptionAction() -> UIAction? {
        // No description at the top of the root album
        guard categoryId != pwgSmartAlbum.root.rawValue else { return nil }
        
        let isActive = AlbumVars.shared.displayAlbumDescriptionHeader
        let action = UIAction(title: String(localized: "settings_displayAlbumDescription", comment: "Album Description"),
                              image: isActive ? UIImage(systemName: "checkmark") : nil,
                              identifier: UIAction.Identifier("org.piwigo.images.show.albumDescription"),
                              handler: { [weak self] action in
            guard let self else { return }
            // Show or hide the album description at the top of all album views
            AlbumVars.shared.displayAlbumDescriptionHeader = !isActive
            (navigationController?.viewControllers ?? []).forEach({ viewController in
                if let albumVC = viewController as? AlbumViewController {
                    albumVC.collectionView?.collectionViewLayout.invalidateLayout()
                    albumVC.collectionView?.reloadData()
                }
            })
        })
        action.accessibilityIdentifier = "showHideAlbumDescription"
        return action
    }

    func showHideTitlesAction() -> UIAction? {
        // No images in root album
        guard categoryId != pwgSmartAlbum.root.rawValue else { return nil }
        
        let isActive = AlbumVars.shared.displayImageTitles
        let action = UIAction(title: String(localized: "settings_displayTitles", comment: "Image Titles"),
                              image: isActive ? UIImage(systemName: "checkmark") : nil,
                              identifier: UIAction.Identifier("org.piwigo.images.show.titles"),
                              handler: { [weak self] action in
            guard let self else { return }
            // Show or hide image titles
            AlbumVars.shared.displayImageTitles = !isActive
            // Update collection and menu (this action is not offered in the root album)
            updateCollectionAndMenu()
        })
        action.accessibilityIdentifier = "showHideImageTitles"
        return action
    }

    func showHideDescriptionsAction() -> UIAction? {
        // "Album Descriptions" in the root album, "Sub-album Descriptions" in other albums
        let title = categoryId == pwgSmartAlbum.root.rawValue
            ? String(localized: "settings_displayDescriptions", comment: "Album Descriptions")
            : String(localized: "settings_displaySubAlbumDescriptions", comment: "Sub-album Descriptions")
        let isActive = AlbumVars.shared.displayAlbumDescriptions
        let action = UIAction(title: title,
                              image: isActive ? UIImage(systemName: "checkmark") : nil,
                              identifier: UIAction.Identifier("org.piwigo.images.show.descriptions"),
                              handler: { [weak self] action in
            guard let self else { return }
            // Show or hide album descriptions of visible views
            AlbumVars.shared.displayAlbumDescriptions = !isActive
            (navigationController?.viewControllers ?? []).forEach({ viewController in
                if let albumVC = viewController as? AlbumViewController {
                    albumVC.collectionView?.reloadData()
                }
            })
            // Update menu
            if categoryId == Int32.zero {
                let children = [smartAlbumsMenu(), viewOptionsMenu(), settingsMenu()].compactMap({$0})
                let updatedMenu = discoverBarButton.menu?.replacingChildren(children)
                discoverBarButton.menu = updatedMenu
            } else {
                updateCollectionAndMenu()
            }
        })
        action.accessibilityIdentifier = "showHideAlbumDescriptions"
        return action
    }
}


// MARK: - ImageHeaderDelegate Methods
extension AlbumViewController: @MainActor ImageHeaderDelegate
{
    func changeImageGrouping(for group: pwgImageGroup) {
        // User changed segmented control choice
        unsafe images.delegate = nil
        images = data.images(groupedBy: group)
        unsafe images.delegate = self
        updateImageCollection()
    }
    
    func didSelectImagesOfSection(_ section: Int) {
        // Images cannot be selected while the admin is reordering albums
        if inReorderMode { return }
        
        // Is the selection mode active?
        if inSelectionMode == false {
            // Hide buttons
            hideButtons()
            
            // Activate Images Selection mode
            inSelectionMode = true
            
            // Disable interaction with album cells
            for cell in collectionView?.visibleCells ?? []
            {
                // Disable user interaction with album cell
                if let albumCell = cell as? AlbumCollectionViewCell {
                    albumCell.contentView.alpha = 0.5
                    albumCell.isUserInteractionEnabled = false
                }
            }
            
            // Initialisae navigation bar and toolbar
            initBarsInSelectMode()
        }
        
//        let start = CFAbsoluteTimeGetCurrent()
        if selectedSections[section] == .select {
            // Loop over all images in section to select them
            let snapshot = self.currentSnapshot
            let sectionID = snapshot.sectionIdentifiers[section]
            let sectionItems = snapshot.itemIdentifiers(inSection: sectionID)
            sectionItems.forEach { objectID in
                // Retrieve image data
                guard let image = try? self.mainContext.existingObject(with: objectID) as? Image,
                      selectedImages.keys.contains(image.pwgID) == false
                else { return }
                
                // Select this image
                if let indexPath = diffableDataSource.indexPath(for: objectID),
                   let cell = collectionView?.cellForItem(at: indexPath) as? ImageCollectionViewCell {
                    selectImage(image, isFavorite: cell.isFavorite)
                    cell.isSelection = true
                } else {
                    // pwg.users.favorites… methods available from Piwigo version 2.10
                    selectImage(image, isFavorite: favAlbum?.images.contains(image.pwgID) ?? false)
                }
            }
            // Change section button state
            selectedSections[section] = .deselect
        } 
        else {
            // Loop over all images in section to deselect them
            let snapshot = self.currentSnapshot
            let sectionID = snapshot.sectionIdentifiers[section]
            let sectionItems = snapshot.itemIdentifiers(inSection: sectionID)
            sectionItems.forEach { objectID in
                // Retrieve image data
                guard let image = try? self.mainContext.existingObject(with: objectID) as? Image,
                      selectedImages.keys.contains(image.pwgID)
                else { return }

                // Deselect this image
                deselectImages(withIDs: Set([image.pwgID]))
                if let indexPath = diffableDataSource.indexPath(for: objectID),
                   let cell = collectionView?.cellForItem(at: indexPath) as? ImageCollectionViewCell {
                    cell.isSelection = false
                }
            }
            
            // Change section button state
            selectedSections[section] = .select
        }
//        let diff = (CFAbsoluteTimeGetCurrent() - start)*1000
//        debugPrint("=> Select/Deselect \(localImagesCollection.numberOfItems(inSection: section)) images of section \(section) took \(diff) ms")
        
        // Update navigation bar and toolbar
        updateBarsInSelectMode()

        // Update button
        collectionView?.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader).forEach { indexPath in
            guard indexPath.section == section ,
                  let sectionState = selectedSections[section]
            else { return }
            if let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? ImageHeaderReusableView {
                header.selectButton.setTitle(forState: sectionState)
            }
        }
    }
}


// MARK: - Share Album Menu
extension AlbumViewController {
    
    /// Returns the menu proposing to share an album, or nil when it cannot be shared, i.e. when:
    /// — the album is the root album or a smart album, which have no page on the server;
    /// — the album is not in cache, or its status is unknown;
    /// — the album is public but the URL of its page is unknown;
    /// — the album is private and the ShareAlbum plugin is not installed,
    ///   or rejected this user during this session.
    ///
    /// A public album can be browsed by anyone, so the URL of its page is simply sent as is.
    /// A private album requires the ShareAlbum plugin, which creates a URL giving access to
    /// that album only, to people having no Piwigo account.
    func shareAlbumMenu(forAlbumWithID pwgID: Int32) -> UIMenuElement? {
        // Don't share smart albums and the root album
        guard pwgID > 0,
              let album = albumProvider.getAlbum(withID: pwgID, inContext: mainContext)
        else { return nil }
        
        let menuId = UIMenu.Identifier("org.piwigo.album.share")
        let children: [UIMenuElement]
        switch pwgAlbumStatus(rawValue: album.status) {
        case .publicStatus:
            // Anyone can browse a public album ► propose to send the URL of its page
            guard let pageUrl = album.pageUrl as? URL else { return nil }
            children = [shareAlbumLinkAction(pageUrl, ofAlbumNamed: album.name)]
            
        case .privateStatus:
            // Only the ShareAlbum plugin can share a private album.
            /// canShareAlbums remains nil until a sharealbum method of this session succeeded,
            /// i.e. until fetchSharedAlbums() or fetchShareOfAlbum() has run.
            guard ServerVars.shared.usesShareAlbum,
                  AlbumVars.shared.canShareAlbums == true
            else { return nil }
            
            // The share data is the one refreshed when the album appeared (see fetchShareOfAlbum)
            children = shareAlbumCommands(forAlbumWithID: pwgID)
            guard children.isEmpty == false else { return nil }
            
        default:
            // The status of this album is unknown
            return nil
        }
        return UIMenu(title: "", image: nil, identifier: menuId,
                      options: UIMenu.Options.displayInline,
                      children: children)
    }
    
    /// Section of the action menu gathering the commands about the album: showing its photos on a map and sharing it.
    /// The items of both inline menus are merged so that no separator splits them.
    func albumSectionMenu() -> UIMenuElement? {
        let menus = [showOnMapMenu(), shareAlbumMenu(forAlbumWithID: categoryId)].compactMap { $0 as? UIMenu }
        let children = menus.flatMap(\.children)
        if children.isEmpty { return nil }
        return UIMenu(title: "", image: nil, identifier: UIMenu.Identifier("org.piwigo.album.albumSection"),
                      options: .displayInline, children: children)
    }

    /// Variant used by the contextual menu of an album cell.
    func shareAlbumMenu(forAlbumAt indexPath: IndexPath) -> UIMenuElement? {
        guard let objectID = diffableDataSource.itemIdentifier(for: indexPath),
              let album = try? mainContext.existingObject(with: objectID) as? Album
        else { return nil }
        return shareAlbumMenu(forAlbumWithID: album.pwgID)
    }
    
    
    /// Returns the commands proposed for a private album, according to the share data in cache.
    private func shareAlbumCommands(forAlbumWithID pwgID: Int32) -> [UIMenuElement] {
        guard let album = albumProvider.getAlbum(withID: pwgID, inContext: mainContext)
        else { return [] }
        
        // The album is not shared yet ► propose to share it
        guard let shareUrl = album.shareUrl as? URL
        else { return [shareAlbumAction(forAlbumWithID: pwgID, named: album.name)] }
        
        // The album is already shared ► propose to send, renew or cancel its link
        let menuId = UIMenu.Identifier("org.piwigo.album.share.private")
        return [UIMenu(title: String(localized: "shareAlbum_private", comment: "Share Private Album"),
                       image: UIImage(systemName: "link"), identifier: menuId,
                       children: [shareLinkAction(shareUrl, ofAlbumNamed: album.name),
                                  renewLinkAction(forAlbumWithID: pwgID, named: album.name),
                                  stopSharingAction(forAlbumWithID: pwgID)])]
    }
    
    
    // MARK: - Share Album Actions
    private func shareAlbumLinkAction(_ pageUrl: URL, ofAlbumNamed name: String) -> UIAction {
        return UIAction(title: String(localized: "shareAlbum_public", comment: "Share Public Album"),
                        image: UIImage(systemName: "link")) { [self] _ in
            // Anyone can browse a public album: send the URL of its page as is
            presentActivityView(with: pageUrl, titled: name)
        }
    }
    
    private func shareAlbumAction(forAlbumWithID pwgID: Int32, named name: String) -> UIAction {
        return UIAction(title: String(localized: "shareAlbum_private", comment: "Share Private Album"),
                        image: UIImage(systemName: "link")) { [self] _ in
            // Share the album, then propose to send the link
            updateShare(ofAlbumWithID: pwgID) { catID in
                try await JSONManager.shared.createShare(ofAlbumWithID: catID)
            } completion: { [self] shareUrl in
                if let shareUrl {
                    presentActivityView(with: shareUrl, titled: name)
                }
            }
        }
    }
    
    private func shareLinkAction(_ shareUrl: URL, ofAlbumNamed name: String) -> UIAction {
        return UIAction(title: String(localized: "shareAlbum_shareLink", comment: "Share Link…"),
                        image: UIImage(systemName: "square.and.arrow.up")) { [self] _ in
            presentActivityView(with: shareUrl, titled: name)
        }
    }
    
    private func renewLinkAction(forAlbumWithID pwgID: Int32, named name: String) -> UIAction {
        let title = String(localized: "shareAlbum_renewLink", comment: "Renew Link")
        return UIAction(title: title,
                        image: UIImage(systemName: "arrow.triangle.2.circlepath")) { [self] _ in
            // Renewing the code invalidates the link which was already sent to people
            let message = String(localized: "shareAlbum_renewLink_message",
                                 comment: "The current link will stop working…")
            confirmShareChange(title: title,
                               message: message + visitsMessage(forAlbumWithID: pwgID)) { [self] in
                // Renew the share code, then propose to send the new link
                updateShare(ofAlbumWithID: pwgID) { catID in
                    try await JSONManager.shared.renewShare(ofAlbumWithID: catID)
                } completion: { [self] shareUrl in
                    if let shareUrl {
                        presentActivityView(with: shareUrl, titled: name)
                    }
                }
            }
        }
    }
    
    private func stopSharingAction(forAlbumWithID pwgID: Int32) -> UIAction {
        let title = String(localized: "shareAlbum_stopSharing", comment: "Stop Sharing")
        return UIAction(title: title,
                        image: UIImage(systemName: "xmark.circle"),
                        attributes: .destructive) { [self] _ in
            // Cancelling the share invalidates the link which was already sent to people
            let message = String(localized: "shareAlbum_stopSharing_message",
                                 comment: "The link will stop working…")
            confirmShareChange(title: title,
                               message: message + visitsMessage(forAlbumWithID: pwgID)) { [self] in
                // Cancel the share, which clears the share data of the album in cache
                updateShare(ofAlbumWithID: pwgID) { catID in
                    try await JSONManager.shared.cancelShare(ofAlbumWithID: catID)
                    return nil
                } completion: { _ in }
            }
        }
    }
    
    
    // MARK: - Share Album Utilities
    /// Returns a sentence telling how much a shared album was visited since it was shared,
    /// to be appended to the message of a confirmation alert. Returns an empty string when
    /// these data are unknown, i.e. when no sharealbum request was performed for this album
    /// or when the server did not return the creation date of the share.
    private func visitsMessage(forAlbumWithID pwgID: Int32) -> String {
        guard let visits = AlbumVars.shared.shareVisits[pwgID],
              let album = albumProvider.getAlbum(withID: pwgID, inContext: mainContext),
              album.shareCreationDate > DateUtilities.unknownDateInterval
        else { return "" }
        
        // Dates are presented relatively to now, e.g. "3 months ago"
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        let now = Date()
        let sharedSince = formatter.localizedString(
            for: Date(timeIntervalSinceReferenceDate: album.shareCreationDate), relativeTo: now)
        
        // The album was never visited
        guard visits.count > Int64.zero, let lastVisit = visits.lastVisit
        else {
            return "\n\n" + String.localizedStringWithFormat(
                String(localized: "shareAlbum_notVisited", comment: "This album was shared … not been visited"),
                sharedSince)
        }
        
        // The album was visited
        let visitsStr = String.localizedStringWithFormat(
            String(localized: "shareAlbum_visits", comment: "This album was shared … visited … times"),
            sharedSince, visits.count)
        let lastVisitStr = String.localizedStringWithFormat(
            String(localized: "shareAlbum_lastVisit", comment: "The last visit was …"),
            formatter.localizedString(for: Date(timeIntervalSinceReferenceDate: lastVisit), relativeTo: now))
        return "\n\n" + visitsStr + " " + lastVisitStr
    }
    
    /// Asks the user to confirm an action which invalidates the link of a shared album,
    /// i.e. which prevents the people who already received it from opening the album.
    private func confirmShareChange(title: String, message: String,
                                    handler: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        
        let cancelAction = UIAlertAction(title: Localized.cancel, style: .cancel, handler: nil)
        alert.addAction(cancelAction)
        
        let confirmAction = UIAlertAction(title: title, style: .destructive, handler: { _ in
            handler()
        })
        alert.addAction(confirmAction)
        
        // Present the alert
        alert.view.tintColor = PwgColor.tintColor
        alert.view.accessibilityIdentifier = "ShareAlbum"
        alert.overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? UIUserInterfaceStyle.dark : UIUserInterfaceStyle.light
        present(alert, animated: true) {
            // Bugfix: iOS9 - Tint not fully Applied without Reapplying
            alert.view.tintColor = PwgColor.tintColor
        }
    }
    
    /// Performs a request modifying the share of an album, stores its result in cache and
    /// reports a failure to the user. The completion is only called when the request succeeded,
    /// with the URL of the share as stored in cache, or nil when the album is not shared anymore.
    private func updateShare(ofAlbumWithID pwgID: Int32,
                             with request: @escaping @Sendable (Int32) async throws -> ShareAlbumGetInfo?,
                             completion: @escaping (URL?) -> Void) {
        // Display HUD during the request
        navigationController?.showHUD(withTitle: Localized.loading)
        
        Task {
            do {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                
                // Create, renew or cancel the share
                let shareData = try await request(pwgID)
                
                // Store the new share data in cache and update the UI
                await MainActor.run { [self] in
                    try? albumProvider.updateShare(shareData, ofAlbumWithID: pwgID, inContext: mainContext)
                    
                    // Rebuild the menus so that they propose the commands matching the new state
                    updateBarsInPreviewMode()
                    
                    // Retrieve the URL as stored, i.e. relative to the address used to log in
                    let shareUrl = albumProvider.getAlbum(withID: pwgID, inContext: mainContext)?.shareUrl as? URL
                    navigationController?.hideHUD {
                        completion(shareUrl)
                    }
                }
            }
            catch {
                await MainActor.run { [self] in
                    navigationController?.hideHUD { [self] in
                        let title = String(localized: "internetErrorGeneral_title", comment: "Connection Error")
                        dismissPiwigoError(withTitle: title, message: error.localizedDescription) { }
                    }
                }
            }
        }
    }
    
    /// Presents the system share sheet so that the user sends the link to people
    /// who do not have a Piwigo account.
    /// The URL is wrapped in an item source providing the link metadata: without it, the share
    /// sheet fetches the page and presents the icon of the theme of the Piwigo server.
    private func presentActivityView(with shareUrl: URL, titled title: String) {
        let itemSource = PageLinkActivityItemSource(pageUrl: shareUrl, subject: title)
        let activityVC = UIActivityViewController(activityItems: [itemSource], applicationActivities: nil)
        if let selectBarButton {
            activityVC.popoverPresentationController?.barButtonItem = selectBarButton
        } else {
            activityVC.popoverPresentationController?.sourceView = view
            activityVC.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX,
                                                                          y: view.bounds.midY,
                                                                          width: 0, height: 0)
        }
        present(activityVC, animated: true)
    }
}
