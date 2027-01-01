//
//  AlbumDescWideCollectionViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 01/01/2027.
//  Copyright © 2027 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgCacheKit
import PwgUIKit

/// Variant of AlbumDescCollectionViewCell for albums whose name, or numbers of photos and
/// sub-albums, do not fit below the thumbnail: the banner covers the whole width of the cell,
/// below both pages of the notebook. Both cells share the same size and thumbnail.
final class AlbumDescWideCollectionViewCell: AlbumDescCollectionViewCell {

    @IBOutlet weak var banner: UIView!

    override func awakeFromNib() {
        super.awakeFromNib()
        
        // Nibs are loaded on the main thread, but awakeFromNib() is not isolated
        MainActor.assumeIsolated {
            // Only the outer corners of the notebook are rounded
            leftPage.layer.maskedCorners = [.layerMinXMinYCorner]
            rightPage.layer.maskedCorners = [.layerMaxXMinYCorner]
            banner.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
    }

    @MainActor
    override func applyColorPalette() {
        super.applyColorPalette()
        banner.backgroundColor = PwgColor.cellBackground
    }

    /// Returns true when the name or the numbers of photos and sub-albums of the album
    /// would be truncated in the banner of an AlbumDescCollectionViewCell cell.
    /// - Parameter width: width of the thumbnail, i.e. of the banner of that cell
    static func isNeeded(for album: Album, thumbnailWidth width: CGFloat) -> Bool {
        // Margins of the labels, see AlbumDescCollectionViewCell.xib
        return textWidth(getName(ofAlbum: album), style: .headline) > width - 2 * 5
            || textWidth(getNberOfImages(fromAlbumData: album), style: .footnote) > width - 2 * 8
    }

    private static func textWidth(_ text: String, style: UIFont.TextStyle) -> CGFloat {
        let font = UIFont.preferredFont(forTextStyle: style)
        return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }
}
