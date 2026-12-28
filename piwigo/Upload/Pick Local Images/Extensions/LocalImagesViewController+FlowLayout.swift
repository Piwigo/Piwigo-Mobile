//
//  LocalImagesViewController+FlowLayout.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 01/08/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit

// MARK: UICollectionViewDelegateFlowLayout Methods
extension LocalImagesViewController: UICollectionViewDelegateFlowLayout
{
    // MARK: - Headers
    func collectionView(_ collectionView: UICollectionView, willDisplaySupplementaryView view: UICollectionReusableView, forElementKind elementKind: String, at indexPath: IndexPath) {
        if (elementKind == UICollectionView.elementKindSectionHeader) ||
            (elementKind == UICollectionView.elementKindSectionFooter) {
            view.layer.zPosition = 0 // Below scroll indicator
        }
        // The header may have been prepared before the last change of the selection, see below
        if let header = view as? LocalImagesHeaderReusableView {
            header.selectButton.setTitle(forState: updateSelectButton(ofSection: indexPath.section))
        }
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> CGSize
    {
        return CGSize(width: collectionView.frame.size.width, height: imageHeaderHeight)
    }
    

    // MARK: - Cells
    /// The collection view prepares cells ahead of their display and does not list them among the visible cells.
    /// The selection or the upload state may therefore have changed since such a cell was configured.
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? LocalImageCollectionViewCell else { return }
        let index = getImageIndex(for: indexPath)
        cell.update(selected: selection.contains(index), state: getUploadStateOfImage(at: index, for: cell))
    }

    func getImageCellSize() -> CGSize {
        // Get safe area width
        let safeAreaSize = AlbumUtilities.getSafeAreaSize(ofNavigationViewController: navigationController?.topViewController)
        
        // Calculate image cell width
        let nbImages = AlbumVars.shared.thumbnailsPerRowInPortrait  // from Settings
        let size = AlbumUtilities.imageSize(forSafeAreaSize: safeAreaSize, imagesPerRowInPortrait: nbImages, collectionType: .popup)
//        debugPrint("••> getImageCellSize: \(size) x \(size) points")
        return CGSize(width: size, height: size)
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        return imageCellSize
    }


    // MARK: - Inset & Spacing for Sections
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, insetForSectionAt section: Int) -> UIEdgeInsets {
        return UIEdgeInsets.zero
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumLineSpacingForSectionAt section: Int) -> CGFloat {
        return CGFloat(AlbumUtilities.imageCellVerticalSpacing(forCollectionType: .popup))
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, minimumInteritemSpacingForSectionAt section: Int) -> CGFloat {
        return CGFloat(AlbumUtilities.imageCellHorizontalSpacing(forCollectionType: .popup))
    }
}
