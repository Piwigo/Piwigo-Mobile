//
//  EditImageThumbTableViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 02/01/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//
//  Converted to Swift 5.3 by Eddy Lelièvre-Berna on 30/08/2021.
//

import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

@objc protocol EditImageThumbnailCellDelegate: NSObjectProtocol {
    func didDeselectImage(withID imageID: Int64)
    func didRenameFileOfImage(_ imageData: Image)
    /// The first photo fully visible changed after the user scrolled the collection
    @objc optional func didShowImage(withID imageID: Int64)
}

final class EditImageThumbTableViewCell: UITableViewCell, UICollectionViewDelegate
{
    weak var delegate: (any EditImageThumbnailCellDelegate)?
    
    @IBOutlet private var editImageThumbCollectionView: UICollectionView!

    private var images: [Image]?
    private var hasRenameOption = true
    private var hasClearBackground = false
    private var startingScrollingOffset = CGPoint.zero
    /// The first photo fully visible, reported to the delegate when it changes
    private var shownImageID: Int64?

    override func awakeFromNib() {
        super.awakeFromNib()

        // Register thumbnail collection view cell
        editImageThumbCollectionView.register(UINib(nibName: "EditImageThumbCollectionViewCell",
            bundle: nil), forCellWithReuseIdentifier: "EditImageThumbCollectionViewCell")
    }

    /// - Parameter hasRename: false hides the buttons renaming the files, e.g. in Sync Metadata
    /// - Parameter clearBackground: true shows the photos on the table background, e.g. in Sync Metadata
    func config(withImages imageSelection: [Image]?, renameOption hasRename: Bool = true,
                clearBackground: Bool = false) {
        // Data
        images = imageSelection
        shownImageID = nil
        hasRenameOption = hasRename
        hasClearBackground = clearBackground

        // Collection of images
        backgroundColor = clearBackground ? .clear : PwgColor.cellBackground
        if editImageThumbCollectionView == nil {
            editImageThumbCollectionView = UICollectionView(frame: CGRect.zero,
                                                            collectionViewLayout: UICollectionViewFlowLayout())
            editImageThumbCollectionView.reloadData()
        } else {
            editImageThumbCollectionView.collectionViewLayout.invalidateLayout()
        }
    }
}

    
// MARK: - UICollectionViewDataSource Methods
extension EditImageThumbTableViewCell: UICollectionViewDataSource
{
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        return 1
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        // Returns number of images or albums
        return images?.count ?? 0
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "EditImageThumbCollectionViewCell", for: indexPath) as? EditImageThumbCollectionViewCell else {
            #if DEBUG
            debugPrint("Error: collectionView.dequeueReusableCell does not return a EditImageThumbCollectionViewCell!")
            #endif
            return EditImageThumbCollectionViewCell()
        }
        cell.config(withImage: images?[indexPath.row], removeOption: ((images?.count ?? 0) > 1),
                    renameOption: hasRenameOption, clearBackground: hasClearBackground)
        cell.delegate = self
        return cell
    }
}


// MARK: - UICollectionViewDelegateFlowLayout Methods
extension EditImageThumbTableViewCell: UICollectionViewDelegateFlowLayout
{
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, insetForSectionAt section: Int) -> UIEdgeInsets {
        // Avoid unwanted spaces
        return UIEdgeInsets(top: 0, left: AlbumVars.shared.kImageDetailsMarginsSpacing,
                            bottom: 0, right: AlbumVars.shared.kImageDetailsMarginsSpacing)
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumLineSpacingForSectionAt section: Int) -> CGFloat {
        return AlbumVars.shared.kImageDetailsCellSpacing
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        return CGSize(width: AlbumUtilities.imageDetailsSize(forView: self), height: 152.0)
    }
}


// MARK: - EditImageThumbnailDelegate Methods
extension EditImageThumbTableViewCell: EditImageThumbnailDelegate
{
    @objc func didDeselectImage(withID imageID: Int64) {
        // Update data source
        let newImages = images?.filter({ $0.pwgID != imageID })
        images = newImages
        editImageThumbCollectionView.reloadData()

        // Deselect image in parent view
        delegate?.didDeselectImage(withID: imageID)
    }

    @objc func didRenameFileOfImage(withId imageID: Int64, andFilename fileName: String) {
        // Retrieve image data from cache
        guard let imageToUpdate = images?.first(where: {$0.pwgID == imageID}) else { return }
        
        // Update image in cache
        imageToUpdate.fileName = fileName

        // Update parent image view
        delegate?.didRenameFileOfImage(imageToUpdate)
    }
}


// MARK: - UIScrollViewDelegate Methods
extension EditImageThumbTableViewCell: UIScrollViewDelegate
{
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // Report the first photo fully visible, or the first one partially visible if none is
        guard let images, images.isEmpty == false else { return }
        let bounds = editImageThumbCollectionView.bounds
        let visibleItems = editImageThumbCollectionView.indexPathsForVisibleItems.sorted()
        let item = visibleItems.first(where: {
            guard let frame = editImageThumbCollectionView.layoutAttributesForItem(at: $0)?.frame else { return false }
            return frame.minX >= bounds.minX - 0.5 && frame.maxX <= bounds.maxX + 0.5
        }) ?? visibleItems.first
        guard let item, images.indices.contains(item.item) else { return }
        let imageID = images[item.item].pwgID
        guard imageID != shownImageID else { return }
        shownImageID = imageID
        delegate?.didShowImage?(withID: imageID)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        startingScrollingOffset = scrollView.contentOffset
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>)
    {
        let cellWidth: CGFloat = collectionView(editImageThumbCollectionView, layout: editImageThumbCollectionView.collectionViewLayout, sizeForItemAt: IndexPath(row: 0, section: 0)).width + AlbumVars.shared.kImageDetailsMarginsSpacing / 2.0
        let offset:CGFloat = scrollView.contentOffset.x + scrollView.contentInset.left
        let proposedPage: CGFloat = offset / fmax(1.0, cellWidth)
        let floorProposedPage: CGFloat = floor(proposedPage)
        let snapPoint: CGFloat = 0.1
        let snapDelta: CGFloat = offset > startingScrollingOffset.x ? (1 - snapPoint) : snapPoint

        var page: CGFloat
        if floor(proposedPage + snapDelta) == floorProposedPage {
            page = floorProposedPage
        } else {
            page = floor(proposedPage + 1)
        }

        targetContentOffset.pointee = CGPoint(x: cellWidth * page,
                                              y: targetContentOffset.pointee.y)
    }
}
