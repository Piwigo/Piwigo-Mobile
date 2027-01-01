//
//  AlbumViewController+Reorder.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 27/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit

// MARK: - Album Reordering
/// Admins can change the order of the albums belonging to the presented album as on the web UI.
/// The new order is only sent to the server when the admin taps the Save button.
extension AlbumViewController
{
    // MARK: - Bar Buttons & Gesture
    func getCancelReorderBarButton() -> UIBarButtonItem {
        let button = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelReorder))
        button.accessibilityIdentifier = "cancelReorder"
        return button
    }
    
    func getSaveReorderBarButton() -> UIBarButtonItem {
        let button = UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(saveAlbumOrder))
        button.accessibilityIdentifier = "saveReorder"
        return button
    }
    
    /// Starts dragging an album after a short delay so that the collection view can still be scrolled.
    func getDragAlbumRecognizer() -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(dragAlbum(_:)))
        recognizer.minimumPressDuration = 0.15
        recognizer.isEnabled = false
        return recognizer
    }
    
    @MainActor
    func initBarsInReorderMode(animated: Bool = true) {
        // Cancel and Save buttons in navigation bar
        navigationItem.hidesBackButton = true
        navigationItem.setLeftBarButtonItems([cancelReorderBarButton], animated: animated)
        navigationItem.setRightBarButtonItems([saveReorderBarButton], animated: animated)
        updateBarsInReorderMode()

        // No toolbar
        navigationController?.setToolbarHidden(true, animated: animated)
        setToolbarItems(nil, animated: false)
    }
    
    @MainActor
    func updateBarsInReorderMode() {
        cancelReorderBarButton.isEnabled = !isSavingAlbumOrder
        saveReorderBarButton.isEnabled = !isSavingAlbumOrder && presentedAlbumIDs != storedAlbumIDs
    }
    
    
    // MARK: - Album Order
    /// Albums in the order chosen by the admin
    var presentedAlbumIDs: [NSManagedObjectID] {
        guard currentSnapshot.indexOfSection(pwgAlbumGroup.none.sectionKey) != nil
        else { return [] }
        return currentSnapshot.itemIdentifiers(inSection: pwgAlbumGroup.none.sectionKey)
    }
    
    /// Albums in the order of the web UI stored in cache
    private var storedAlbumIDs: [NSManagedObjectID] {
        return (albums.fetchedObjects ?? []).map(\.objectID)
    }
    
    /// Only admins can change the order of albums, and there must be something to sort.
    var canReorderAlbums: Bool {
        return userData.hasAdminRights && categoryId >= Int32.zero && presentedAlbumIDs.count > 1
    }
    
    
    // MARK: - Reorder Mode
    @MainActor
    func startReorderingAlbums() {
        guard canReorderAlbums, inReorderMode == false, inSelectionMode == false
        else { return }
        inReorderMode = true
        dragAlbumRecognizer.isEnabled = true
        
        // Hide buttons and search bar
        if #unavailable(iOS 26.0) {
            hideButtons()
            uploadQueueButton.isHidden = true
        }
        navigationItem.searchController = nil
        
        // Update navigation bar and cells
        initBarsInReorderMode()
        setTitleViewFromAlbumData()
        updateCellsForReorderMode()
        
        // Draw attention to the mode until an album is touched
        isShakingAlbums = true
        for case let cell as AlbumCollectionViewCell in collectionView.visibleCells {
            // Wait until the contextual menu is dismissed
            cell.startShaking(afterDelay: 0.4)
        }
    }
    
    @MainActor
    func stopShakingAlbums() {
        guard isShakingAlbums else { return }
        isShakingAlbums = false
        for case let cell as AlbumCollectionViewCell in collectionView.visibleCells {
            cell.stopShaking()
        }
    }
    
    @MainActor
    @objc func cancelReorder() {
        guard isSavingAlbumOrder == false else { return }
        stopReorderingAlbums()
    }
    
    /// Leaves the reorder mode and presents the albums in the order stored in cache.
    @MainActor
    private func stopReorderingAlbums() {
        cancelAlbumDrag()
        stopShakingAlbums()
        dragAlbumRecognizer.isEnabled = false
        inReorderMode = false
        
        // Present albums in the order stored in cache
        try? albums.performFetch()
        let albumIDs = storedAlbumIDs
        let albumIDsToReload = visibleAlbumIDsNeedingOtherCell()
        let isOrderToRestore = albumIDs != presentedAlbumIDs && Set(albumIDs) == Set(presentedAlbumIDs)
        if isOrderToRestore || albumIDsToReload.isEmpty == false {
            var snapshot = diffableDataSource.snapshot()
            if isOrderToRestore {
                snapshot.deleteItems(albumIDs)
                snapshot.appendItems(albumIDs, toSection: pwgAlbumGroup.none.sectionKey)
            }
            // Some albums may have been updated in the meantime
            snapshot.reloadItems(albumIDsToReload)
            currentSnapshot = snapshot
            diffableDataSource.apply(snapshot, animatingDifferences: true)
        }
        
        // Show search bar and buttons again
        if categoryId == pwgSmartAlbum.root.rawValue {
            navigationItem.searchController = searchController
        }
        initBarsInPreviewMode()
        setTitleViewFromAlbumData()
        if #unavailable(iOS 26.0) {
            updateButtons()
        }
        updateCellsForReorderMode()
    }
    
    /// Albums are shrunk and present a handle while they are being reordered.
    /// Photos are dimmed and cannot be selected.
    @MainActor
    private func updateCellsForReorderMode() {
        for cell in collectionView.visibleCells {
            updateCellForReorderMode(cell, animated: true)
        }
        for case let header as ImageHeaderReusableView in
            collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader) {
            header.selectButton.isHidden = inReorderMode
        }
    }
    
    @MainActor
    private func updateCellForReorderMode(_ cell: UICollectionViewCell, animated: Bool) {
        if let albumCell = cell as? AlbumCollectionViewCell {
            albumCell.setReorderMode(inReorderMode, animated: animated)
        }
        else if let imageCell = cell as? ImageCollectionViewCell {
            imageCell.contentView.alpha = inReorderMode ? 0.5 : 1.0
        }
    }
    
    /// Cells may have been prepared in advance, before entering or leaving the reorder mode.
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        updateCellForReorderMode(cell, animated: false)
        if let albumCell = cell as? AlbumCollectionViewCell {
            if isShakingAlbums {
                albumCell.startShaking()
            } else {
                albumCell.stopShaking()
            }
        }
    }
    
    @MainActor
    private func dropLiftedAlbum() {
        for case let cell as AlbumCollectionViewCell in collectionView.visibleCells {
            cell.setLifted(false, animated: true)
        }
    }
    
    
    // MARK: - Drag Album
    @MainActor
    @objc func dragAlbum(_ recognizer: UILongPressGestureRecognizer) {
        let location = recognizer.location(in: collectionView)
        switch recognizer.state {
        case .began:
            guard inReorderMode, isSavingAlbumOrder == false,
                  let indexPath = collectionView.indexPathForItem(at: location),
                  let cell = collectionView.cellForItem(at: indexPath) as? AlbumCollectionViewCell,
                  collectionView.beginInteractiveMovementForItem(at: indexPath)
            else { return }
            stopShakingAlbums()
            isDraggingAlbum = true
            cell.setLifted(true, animated: true)
            // Remember where the cell is held so that its centre does not jump below the finger
            dragAlbumOffset = CGPoint(x: cell.center.x - location.x, y: cell.center.y - location.y)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            
        case .changed:
            guard isDraggingAlbum else { return }
            collectionView.updateInteractiveMovementTargetPosition(
                CGPoint(x: location.x + dragAlbumOffset.x, y: location.y + dragAlbumOffset.y))
            
        case .ended:
            guard isDraggingAlbum else { return }
            isDraggingAlbum = false
            collectionView.endInteractiveMovement()
            dropLiftedAlbum()
            
        case .cancelled, .failed:
            cancelAlbumDrag()
            
        default:
            break
        }
    }
    
    /// A snapshot must not be applied while an album is being dragged.
    @MainActor
    func cancelAlbumDrag() {
        guard isDraggingAlbum else { return }
        isDraggingAlbum = false
        collectionView.cancelInteractiveMovement()
        dropLiftedAlbum()
        // Ignore the current touch
        dragAlbumRecognizer.isEnabled = false
        dragAlbumRecognizer.isEnabled = inReorderMode
    }
    
    /// Albums must remain in their section, above the photos.
    func collectionView(_ collectionView: UICollectionView,
                        targetIndexPathForMoveOfItemFromOriginalIndexPath originalIndexPath: IndexPath,
                        atCurrentIndexPath currentIndexPath: IndexPath,
                        toProposedIndexPath proposedIndexPath: IndexPath) -> IndexPath {
        return proposedIndexPath.section == originalIndexPath.section ? proposedIndexPath : currentIndexPath
    }
    
    
    // MARK: - Save Album Order
    @MainActor
    @objc func saveAlbumOrder() {
        guard inReorderMode, isSavingAlbumOrder == false else { return }
        cancelAlbumDrag()
        
        // Collect album IDs in the new order
        let parentId = categoryId
        let albumIds = presentedAlbumIDs
            .compactMap({ (try? mainContext.existingObject(with: $0) as? Album)?.pwgID })
        
        // Prevent changes and display HUD during the update
        isSavingAlbumOrder = true
        dragAlbumRecognizer.isEnabled = false
        updateBarsInReorderMode()
        navigationController?.showHUD(withTitle: String(localized: "reorderAlbumsHUD_saving", comment: "Saving Album Order…"))
        
        Task { @MainActor in
            // Send the new order to the server
            do throws(PwgKitError) {
                try await LoginUtilities().checkSessionOfCurrentUser()
                try await JSONManager.shared.setRank(ofAlbumsWithIds: albumIds, inParentWithId: parentId)
            }
            catch {
                // Stay in reorder mode so that the new order is not lost
                isSavingAlbumOrder = false
                dragAlbumRecognizer.isEnabled = true
                updateBarsInReorderMode()
                await navigationController?.hideHUD()
                reportReorderError(error, message: String(localized: "reorderAlbumsError_message", comment: "Failed to save the order of your albums"))
                return
            }
            
            // Refresh the rank of all albums
            /// The rank of an album includes those of its parent albums,
            /// so the rank of the sub-albums of the moved albums did change too.
            do throws(PwgKitError) {
                try await refreshAllAlbums()
                isSavingAlbumOrder = false
                stopReorderingAlbums()
                navigationController?.updateHUDwithSuccess { [self] in
                    navigationController?.hideHUD(afterDelay: pwgDelayHUD) { }
                }
            }
            catch {
                isSavingAlbumOrder = false
                stopReorderingAlbums()
                await navigationController?.hideHUD()
                reportReorderError(error, message: String(localized: "reorderAlbumsError_refresh", comment: "The new order was saved but your albums could not be refreshed. Pull down to refresh them."))
            }
        }
    }
    
    @MainActor
    private func refreshAllAlbums() async throws(PwgKitError) {
        // Remember that the app is fetching all album data
        AlbumVars.shared.isFetchingAlbumData.insert(pwgSmartAlbum.root.rawValue)
        defer { AlbumVars.shared.isFetchingAlbumData.remove(pwgSmartAlbum.root.rawValue) }
        
        // Fetch album data recursively and update the cache
        let thumbnailSize = pwgImageSize(rawValue: AlbumVars.shared.defaultAlbumThumbnailSize) ?? .medium
        let pwgData = try await JSONManager.shared.fetchAlbums(forUserWithAdminRights: userData.hasAdminRights,
                                                               inParentWithId: pwgSmartAlbum.root.rawValue,
                                                               recursively: true, thumbnailSize: thumbnailSize)
        userData = try await albumProvider.importAlbums(pwgData, recursively: true,
                                                        inParent: pwgSmartAlbum.root.rawValue)
        
        // Remember when album data was fetched recursively
        AppVars.shared.dateOfLatestRecursiveAlbumDataFetch = Date()
        CacheVars.shared.dateOfLastAlbumRefresh = Date.timeIntervalSinceReferenceDate
    }
    
    @MainActor
    private func reportReorderError(_ error: PwgKitError, message: String) {
        // Session logout required?
        if error.requiresLogout {
            ClearCache.closeSessionWithPwgError(from: self, error: error)
            return
        }
        
        // Report error
        let title = String(localized: "reorderAlbumsError_title", comment: "Reordering Failed")
        dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) { }
    }
}
