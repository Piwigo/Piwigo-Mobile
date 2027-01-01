//
//  AlbumViewController+FetchResults.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 06/05/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import CoreData
import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit

// MARK: NSFetchedResultsControllerDelegate Methods
extension AlbumViewController: @MainActor NSFetchedResultsControllerDelegate
{
    func controller(_ controller: NSFetchedResultsController<any NSFetchRequestResult>,
                    didChangeContentWith snapshot: NSDiffableDataSourceSnapshotReference) {
        // View loaded?
        /// An album restored in the navigation stack, or fetched in the background, has no view yet.
        /// There is nothing to update: viewDidLoad() configures the data source before performing
        /// the fetch which builds the first snapshot.
        guard isViewLoaded
        else { return }

        // Data source configured?
        guard let dataSource = collectionView?.dataSource as? DataSource
        else { preconditionFailure("The data source has not implemented snapshot support while it should.") }
        
        // A snapshot must not be applied while an album is being dragged
        /// Changes which do not affect the list of albums are ignored so that the drag is not interrupted.
        if inReorderMode, controller == albums {
            let albumIDs = (snapshot as Snapshot).itemIdentifiers
            if Set(albumIDs) == Set(presentedAlbumIDs) {
                updateVisibleAlbums()
                updateBarsInReorderMode()
                return
            }
        }
        cancelAlbumDrag()
        
        // Album or Image controller?
        let snapshot = snapshot as Snapshot
        var currentSnapshot = dataSource.snapshot() as Snapshot
        var updatedItems = Set<NSManagedObjectID>()
        if controller == albums {
            // Remove existing album section if any
            if let firstSection = currentSnapshot.sectionIdentifiers.first,
               firstSection == pwgAlbumGroup.none.sectionKey {
                // Remember old items
                updatedItems = Set(currentSnapshot.itemIdentifiers(inSection: firstSection))
                // Delete album section
                currentSnapshot.deleteSections([pwgAlbumGroup.none.sectionKey])
            }
            
            // Add new non-empty sub-album section ID
            if snapshot.itemIdentifiers.count > 0 {
                // Add album section in front position
                if let firstSection = currentSnapshot.sectionIdentifiers.first {
                    currentSnapshot.insertSections(snapshot.sectionIdentifiers, beforeSection: firstSection)
                } else {
                    currentSnapshot.appendSections(snapshot.sectionIdentifiers)
                }
                // Add sub-album IDs
                /// The order chosen by the admin is kept in reorder mode: albums deleted
                /// in the meantime are removed and new ones are added.
                let albumIDs = inReorderMode
                    ? snapshot.itemIdentifiers.reordered(following: presentedAlbumIDs)
                    : snapshot.itemIdentifiers
                currentSnapshot.appendItems(albumIDs, toSection: pwgAlbumGroup.none.sectionKey)
            }
            
            // Update non-inserted, moved or deleted visible cells
            updatedItems.formIntersection(snapshot.itemIdentifiers)
            currentSnapshot.reloadItems(visibleAlbumIDsNeedingOtherCell().filter { updatedItems.contains($0) })
            collectionView.indexPathsForVisibleItems.forEach { indexPath in
                if let objectID = diffableDataSource.itemIdentifier(for: indexPath), updatedItems.contains(objectID),
                   let album = try? self.mainContext.existingObject(with: objectID) as? Album {
                    if let cell = collectionView.cellForItem(at: indexPath) as? AlbumCollectionViewCell {
                        cell.config(withAlbum: album)
                    }
                }
            }
        }
        else if controller == images {
            // Remove existing image sections if any
            let sectionsToRemove = currentSnapshot.sectionIdentifiers.filter({ $0 != pwgAlbumGroup.none.sectionKey })
            sectionsToRemove.forEach { sectionID in
                // Remember old items
                updatedItems.formUnion(Set(currentSnapshot.itemIdentifiers(inSection: sectionID)))
            }
            currentSnapshot.deleteSections(sectionsToRemove)
            let hadNoImage = updatedItems.isEmpty
            
            // Append new non-empty image sections
            if snapshot.numberOfItems != 0 {
                currentSnapshot.appendSections(snapshot.sectionIdentifiers)
                for sectionID in snapshot.sectionIdentifiers {
                    currentSnapshot.appendItems(snapshot.itemIdentifiers(inSection: sectionID), toSection: sectionID)
                }
                
                // Update non-inserted, moved or deleted visible cells
                updatedItems.formIntersection(snapshot.itemIdentifiers)
                collectionView.indexPathsForVisibleItems.forEach { indexPath in
                    if let objectID = diffableDataSource.itemIdentifier(for: indexPath), updatedItems.contains(objectID),
                       let image = try? self.mainContext.existingObject(with: objectID) as? Image,
                       let cell = collectionView.cellForItem(at: indexPath) as? ImageCollectionViewCell {
                        cell.config(withImageData: image, size: self.imageSize, sortOption: self.sortOption)
                    }
                }
                
                // Enable Select menu if needed
                if hadNoImage {
                    self.updateBarsInPreviewMode()
                }
            }
            else {
                // Disable Select mode if needed
                if self.inSelectionMode {
                    self.inSelectionMode = false
                    self.initBarsInPreviewMode()
                    self.setTitleViewFromAlbumData()
                }
            }
        }
        
        // Update the cached snapshot before applying it so that the layout
        // and data source methods called during the update use the new one
        self.currentSnapshot = currentSnapshot

        // Animate only a non-empty UI
        let shouldAnimate = (collectionView?.numberOfSections ?? 0) != 0
        dataSource.apply(currentSnapshot as Snapshot, animatingDifferences: shouldAnimate)
        
        // Update Save button if needed
        if inReorderMode {
            updateBarsInReorderMode()
        }
        
        // Update headers if needed
        self.updateHeaders()
        
        // Update footer if needed
        self.updateNberOfImagesInFooter()
        
        // Show/hide "No album in your Piwigo" (e.g. after clearing the cache)
        // Do not show "No album in your Piwigo" in Search view
        let hasItems = (categoryId == pwgSmartAlbum.search.rawValue) || (currentSnapshot.numberOfItems != 0)
        noAlbumLabel.isHidden = hasItems
    }
    
    /// Returns the visible albums which must be presented with another type of cell,
    /// e.g. because their new name does not fit below the thumbnail anymore.
    func visibleAlbumIDsNeedingOtherCell() -> [NSManagedObjectID] {
        return collectionView.indexPathsForVisibleItems.compactMap { indexPath in
            guard let cell = collectionView.cellForItem(at: indexPath) as? AlbumCollectionViewCell,
                  let objectID = diffableDataSource.itemIdentifier(for: indexPath),
                  let album = try? mainContext.existingObject(with: objectID) as? Album,
                  cell.reuseIdentifier != getAlbumCellIdentifier(for: album)
            else { return nil }
            return objectID
        }
    }
    
    /// Updates the visible album cells, e.g. when the number of photos did change.
    /// The cells needing another type are replaced when leaving the reorder mode.
    private func updateVisibleAlbums() {
        for indexPath in collectionView.indexPathsForVisibleItems {
            if let cell = collectionView.cellForItem(at: indexPath) as? AlbumCollectionViewCell,
               let objectID = diffableDataSource.itemIdentifier(for: indexPath),
               let album = try? mainContext.existingObject(with: objectID) as? Album {
                cell.config(withAlbum: album)
            }
        }
    }
}
