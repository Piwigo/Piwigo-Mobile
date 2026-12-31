//
//  AlbumViewController+DataSource.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 06/05/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit

// MARK: UICollectionView - Diffable Data Source
extension AlbumViewController
{
    func configDataSource() -> DataSource {
        // Cell provider
        /// The data source is retained by this view controller, so its providers must not
        /// retain it in return — an album view controller would otherwise never be released
        /// and its thumbnails would remain in memory after leaving the album.
        let dataSource = DataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, objectID in
            guard let self
            else { return nil }

            // Is this item an album or an image?
            if let album = try? self.mainContext.existingObject(with: objectID) as? Album {
                // Configure album cell with or w/o album description
                /// AlbumDescCollectionViewCell is a subclass of AlbumCollectionViewCell
                let identifier = AlbumVars.shared.displayAlbumDescriptions ? "AlbumDescCollectionViewCell" : "AlbumCollectionViewCell"
                guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: identifier, for: indexPath) as? AlbumCollectionViewCell
                else { preconditionFailure("Could not load \(identifier)") }
                
                // Configure cell with album data
                if let descCell = cell as? AlbumDescCollectionViewCell {
                    descCell.config(withAlbum: album, thumbnailWidth: self.getAlbumWidth())
                } else {
                    cell.config(withAlbum: album)
                }
                
                // Disable album cells in Image selection mode
                cell.contentView.alpha = self.inSelectionMode ? 0.5 : 1.0
                cell.isUserInteractionEnabled = !self.inSelectionMode
                
                // Shrink album cells and show handles in album reorder mode
                cell.setReorderMode(self.inReorderMode, animated: false)
                return cell
            }
            else if let image = try? self.mainContext.existingObject(with: objectID) as? Image {
                // Configure image cell
                guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "ImageCollectionViewCell", for: indexPath) as? ImageCollectionViewCell
                else { preconditionFailure("Could not load ImageCollectionViewCell") }
                
                // Is this cell selected?
                cell.isSelection = self.selectedImages.keys.contains(image.pwgID)
                
                // pwg.users.favorites… methods available from Piwigo version 2.10
                if self.userData.canManageFavorites() {
                    cell.isFavorite = self.favAlbum?.images.contains(image.pwgID) ?? false
                }
                
                // The image being retrieved in a background task,
                // config() must be called after setting all other parameters
                cell.config(withImageData: image, size: self.imageSize, sortOption: self.sortOption)
                
                // Dim image cells in album reorder mode
                cell.contentView.alpha = self.inReorderMode ? 0.5 : 1.0
                //                debugPrint("••> Adds image cell at \(indexPath.item): \(cell.bounds.size)")
                return cell
            } else {
                preconditionFailure("Item of uknown type!")
            }
        }
        
        // Header / footer provider
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard let self
            else { return nil }

            let emptyView = UICollectionReusableView(frame: CGRect.zero)
            // Album or image?
            if let index = self.currentSnapshot.indexOfSection(pwgAlbumGroup.none.sectionKey),
               index == indexPath.section {       /* Album collection */
                switch kind {
                case UICollectionView.elementKindSectionHeader:
                    guard let header = collectionView.dequeueReusableSupplementaryView(ofKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "AlbumHeaderReusableView", for: indexPath) as? AlbumHeaderReusableView else { preconditionFailure("Could not load AlbumHeaderReusableView")}
                    header.config(withDescription: self.attributedComment(), size: self.getAlbumDescriptionSize())
                    return header
                case UICollectionView.elementKindSectionFooter:
                    guard let footer = collectionView.dequeueReusableSupplementaryView(ofKind: UICollectionView.elementKindSectionFooter, withReuseIdentifier: "ImageFooterReusableView", for: indexPath) as? ImageFooterReusableView
                    else { preconditionFailure("Could not load ImageFooterReusableView")}
                    if self.categoryId == Int64.zero {
                        footer.nberImagesLabel?.textColor = PwgColor.header
                        footer.nberImagesLabel?.text = self.getImageCount()
                    } else {
                        footer.nberImagesLabel?.text = " "
                    }
                    return footer
                default:
                    break
                }
            } else {                    /* Image collection */
                switch kind {
                case UICollectionView.elementKindSectionHeader:
                    // Retrieve up to 20 images in that section
                    let imagesInSection = self.getImagesInSection(at: indexPath)
                    
                    // Determine state of Select button
                    let selectState = self.updateSelectButton(ofSection: indexPath.section)
                    
                    // Images are grouped by day, week or month ► Only display date and location
                    let hasAlbumSection = self.currentSnapshot.sectionIdentifiers.contains(pwgAlbumGroup.none.sectionKey)
                    guard let header = collectionView.dequeueReusableSupplementaryView(ofKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "ImageHeaderReusableView", for: indexPath) as? ImageHeaderReusableView,
                          let sortKey = self.images.fetchRequest.sortDescriptors?.first?.key
                    else { preconditionFailure("Could not load ImageHeaderReusableView") }
                    
                    if indexPath.section == 0, hasAlbumSection == false {
                        header.config(with: imagesInSection, sortKey: sortKey, section: indexPath.section, selectState: selectState,
                                      album: self.attributedComment(), size: self.getAlbumDescriptionSize())
                    } else {
                        header.config(with: imagesInSection, sortKey: sortKey, section: indexPath.section, selectState: selectState)
                    }
                    header.imageHeaderDelegate = self
                    
                    // Images cannot be selected in album reorder mode
                    header.selectButton.isHidden = self.inReorderMode
                    return header
                case UICollectionView.elementKindSectionFooter:
                    guard let footer = collectionView.dequeueReusableSupplementaryView(ofKind: UICollectionView.elementKindSectionFooter, withReuseIdentifier: "ImageFooterReusableView", for: indexPath) as? ImageFooterReusableView
                    else { preconditionFailure("Could not load ImageFooterReusableView")}
                    footer.nberImagesLabel?.textColor = PwgColor.header
                    footer.nberImagesLabel?.text = self.getImageCount()
                    return footer
                default:
                    break
                }
            }
            return emptyView
        }
        
        // Albums can be moved by admins in reorder mode
        dataSource.reorderingHandlers.canReorderItem = { [weak self] objectID in
            guard let self, self.inReorderMode else { return false }
            return self.presentedAlbumIDs.contains(objectID)
        }
        dataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            guard let self else { return }
            self.currentSnapshot = transaction.finalSnapshot
            self.updateBarsInReorderMode()
        }
        return dataSource
    }
    
    
    // MARK: - Headers
    func attributedComment() -> NSAttributedString {
        // Return an empty string if the user prefers not to see album descriptions
        guard AlbumVars.shared.displayAlbumDescriptionHeader
        else { return NSAttributedString() }
        
        // Return the HTML version when available
        guard albumData.commentHTML.characters.isEmpty
        else {
            convertedDescription = nil
            return NSAttributedString(albumData.commentHTML).withAlignment(.center)
        }
        
        // HTML description not converted yet?
        let plainDescription = String(albumData.comment.characters)
        if plainDescription.containsHTML {
            if convertedDescription != plainDescription {
                convertedDescription = plainDescription
                isConvertingDescription = true
                Task { [weak self] in self?.convertDescription() }
            }
            /// The plain version is presented if the conversion failed
            if isConvertingDescription { return NSAttributedString() }
        } else {
            convertedDescription = nil
        }
        
        // Present the plain version with the header style
        let desc = NSMutableAttributedString(albumData.comment)
        let wholeRange = NSRange(location: 0, length: albumData.comment.characters.count)
        let style = NSMutableParagraphStyle()
        style.alignment = NSTextAlignment.center
        let attributes = [
            NSAttributedString.Key.foregroundColor: PwgColor.header,
            NSAttributedString.Key.font: UIFont.preferredFont(forTextStyle: .subheadline),
            NSAttributedString.Key.paragraphStyle: style
        ]
        desc.addAttributes(attributes, range: wholeRange)
        return desc
    }
    
    /// Converts the description of the album, then updates the header presenting it
    private func convertDescription() {
        guard let album = albumProvider.getAlbum(withID: categoryId, inContext: mainContext)
        else {
            isConvertingDescription = false
            return
        }
        HTMLDescriptionConverter.shared.convertDescription(of: album) { [weak self] in
            guard let self else { return }
            self.isConvertingDescription = false
            // Another album may be presented now, e.g. after a change of default album
            guard album.pwgID == self.categoryId else { return }
            self.albumData.comment = AttributedString(album.comment)
            self.albumData.commentHTML = AttributedString(album.commentHTML)
            self.updateDescriptionInHeader()
        }
    }
    
    private func updateDescriptionInHeader() {
        guard isViewLoaded, let collectionView else { return }
        let description = attributedComment()
        let size = getAlbumDescriptionSize()
        let headerKind = UICollectionView.elementKindSectionHeader
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: headerKind) where indexPath.section == 0 {
            let header = collectionView.supplementaryView(forElementKind: headerKind, at: indexPath)
            if let header = header as? AlbumHeaderReusableView {
                header.config(withDescription: description, size: size)
            }
            else if let header = header as? ImageHeaderReusableView {
                header.albumDescHeight?.constant = size.height
                header.applyColorPalette(withDescription: description)
            }
        }
        // The height of the header did change
        collectionView.collectionViewLayout.invalidateLayout()
    }
    
    func updateHeaders() {
        // Are images sorted by date?
        guard let sortKey = images.fetchRequest.sortDescriptors?.first?.key,
              [#keyPath(Image.dateCreated), #keyPath(Image.datePosted)].contains(sortKey),
              let collectionView = collectionView
        else { return }

        // Images are grouped by day, week or month: section header visible?
        let indexPaths = collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader)
        indexPaths.forEach { indexPath in
            // Retrieve up to 20 images in that section
            let imagesInSection = getImagesInSection(at: indexPath)
            
            // Retrieve the appropriate section header
            let selectState = updateSelectButton(ofSection: indexPath.section)
            let hasAlbumSection = self.currentSnapshot.sectionIdentifiers.contains(pwgAlbumGroup.none.sectionKey)
            if let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? ImageHeaderReusableView {
                if indexPath.section == 0, hasAlbumSection == false {
                    header.config(with: imagesInSection, sortKey: sortKey, section: indexPath.section, selectState: selectState,
                                  album: self.attributedComment(), size: self.getAlbumDescriptionSize())
                } else {
                    header.config(with: imagesInSection, sortKey: sortKey, section: indexPath.section, selectState: selectState)
                }
            }
        }
    }
    
    
    // MARK: - Footers
    private func getImagesInSection(at indexPath: IndexPath) -> [Image] {
        var imagesInSection = [Image]()
        let snapshot = self.currentSnapshot
        let sectionID = snapshot.sectionIdentifiers[indexPath.section]
        let sectionItems = snapshot.itemIdentifiers(inSection: sectionID)
        let nberOfImageInSection = sectionItems.count
        if nberOfImageInSection <= 20 {
            // Collect all images
            for index in 0..<min(nberOfImageInSection, 20) {
                autoreleasepool {
                    if let image = try? self.mainContext.existingObject(with: sectionItems[index]) as? Image {
                        imagesInSection.append(image)
                    }
                }
            }
        } else {
            // Collect first 10 images
            for index in 0..<10 {
                autoreleasepool {
                    if let image = try? self.mainContext.existingObject(with: sectionItems[index]) as? Image {
                        imagesInSection.append(image)
                    }
                }
            }
            // Collect last 10 images
            for index in (nberOfImageInSection - 10)..<nberOfImageInSection {
                autoreleasepool {
                    if let image = try? self.mainContext.existingObject(with: sectionItems[index]) as? Image {
                        imagesInSection.append(image)
                    }
                }
            }
        }
        return imagesInSection
    }

    func getImageCount() -> String {
        // Get total number of images
        var totalCount = Int64.zero
        if albumData.pwgID == 0 {
            // Root Album only contains albums  => calculate total number of images
            let snapshot = currentSnapshot
            if let albumSection = snapshot.sectionIdentifiers.first {
                snapshot.itemIdentifiers(inSection: albumSection).forEach { objectID in
                    guard let album = try? self.mainContext.existingObject(with: objectID) as? Album
                    else { return }
                    totalCount += album.totalNbImages
                }
            }
        } else {
            // Number of images in current album
            totalCount = albumData.nbImages
        }
        
        // Build footer content
        var legend = " "
        if totalCount == Int64.min {
            // Is loading…
            legend = Localized.loading
        }
        else if totalCount == Int64.zero {
            // Not loading and no images
            if albumData.pwgID == Int64.zero {
                legend = String(localized: "categoryMainEmtpy", comment: "No albums in your Piwigo yet. You may pull down to refresh or re-login.")
            } else {
                legend = String(localized: "noImages", comment:"No Images")
            }
        }
        else {
            // Display number of images…
            legend = Localized.imageCount(Int(totalCount))

            // Show/hide "No album in your Piwigo"
            let hasItems = (categoryId == pwgSmartAlbum.search.rawValue) || (totalCount != 0)
            noAlbumLabel.isHidden = hasItems
        }
        return legend
    }
    
    @MainActor
    func updateNberOfImagesInFooter() {
        // Determine index path
        var indexPath: IndexPath?
        if categoryId == Int32.zero {
            // Number of images in footer of album collection
            let snapShot = self.currentSnapshot
            if let section = snapShot.indexOfSection(pwgAlbumGroup.none.sectionKey) {
                indexPath = IndexPath(item: 0, section: section)
            }
        }
        else {
            // Number of images in footer of image collection
            let snapShot = self.currentSnapshot
            if let sectionID = snapShot.sectionIdentifiers.last,
               let section = snapShot.indexOfSection(sectionID) {
                indexPath = IndexPath(item: 0, section: section)
            }
        }
        
        // Update footer if needed
        guard let indexPath = indexPath else { return }
        let footer = collectionView?.supplementaryView(forElementKind: UICollectionView.elementKindSectionFooter,
                                                       at: indexPath) as? ImageFooterReusableView
        let legend = getImageCount()
        if footer?.nberImagesLabel?.text == legend { return }
        footer?.nberImagesLabel?.text = legend
        
        // Ask the layout for the height of the footer again
        /// The footer is as tall as the text it presents, and that text changes with the number of
        /// images. Invalidated only when the text changed, because a series of
        /// uploads calls this for every batch.
        if let layout = collectionView?.collectionViewLayout as? UICollectionViewFlowLayout {
            let context = UICollectionViewFlowLayoutInvalidationContext()
            context.invalidateFlowLayoutDelegateMetrics = true
            layout.invalidateLayout(with: context)
        }
    }
}
