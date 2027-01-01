//
//  AlbumCollectionViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 14/07/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit

class AlbumCollectionViewCell: UICollectionViewCell {
    
    var album: Album?
    var imageURL: URL?

    @IBOutlet weak var albumThumbnail: UIImageView!
    @IBOutlet weak var recentlyModified: UIImageView!
    @IBOutlet weak var albumName: UILabel!
    @IBOutlet weak var numberOfImages: UILabel!
    @IBOutlet weak var legendHeight: NSLayoutConstraint!
    
    private var inReorderMode = false
    private var reorderHandle: UIView?      // Created when entering the reorder mode
    
    func config(withAlbum album: Album?) {
        // Store album data
        self.album = album

        // General settings
        applyColorPalette()
        
        // Legend
        albumName.text = Self.getName(ofAlbum: album)
        numberOfImages.text = Self.getNberOfImages(fromAlbumData: album)
        legendHeight.constant = UIFont.preferredFont(forTextStyle: .headline).lineHeight + UIFont.preferredFont(forTextStyle: .footnote).lineHeight + 8.0

        // If requested, display recent icon when images have been uploaded recently
        let timeSinceLastUpload = Date.timeIntervalSinceReferenceDate - (album?.dateLast ?? TimeInterval(-3187296000))
        var indexOfPeriod: Int = ServerVars.shared.recentPeriodIndex
        indexOfPeriod = min(indexOfPeriod, ServerVars.shared.recentPeriodList.count - 1)
        indexOfPeriod = max(0, indexOfPeriod)
        let periodInDays: Int = ServerVars.shared.recentPeriodList[indexOfPeriod]
        let isRecent = timeSinceLastUpload < TimeInterval(24*3600*periodInDays)
        self.recentlyModified.isHidden = !isRecent

        // Can we add a representative if needed?
        if album?.thumbnailUrl == nil || album?.thumbnailId == Int64.zero,
           let images = album?.images, let firstImage = images.first {
            // Set representative (case where images were uploaded recently)
            album?.thumbnailId = firstImage.pwgID
            let thumnailSize = pwgImageSize(rawValue: AlbumVars.shared.defaultAlbumThumbnailSize) ?? .medium
            album?.thumbnailUrl = firstImage.url(forMaxSize: thumnailSize) as NSURL?
        }
        
        // Retrieve image from cache or download it
        self.albumThumbnail.layoutIfNeeded()   // Ensure imageView in its final size
        let scale = max(self.albumThumbnail.traitCollection.displayScale, 1.0)
        let cellSize = CGSizeMake(self.albumThumbnail.bounds.size.width * scale, self.albumThumbnail.bounds.size.height * scale)
        let thumbSize = pwgImageSize(rawValue: AlbumVars.shared.defaultAlbumThumbnailSize) ?? .medium
        imageURL = album?.thumbnailUrl as? URL
        /// The cell identifies itself so that a new request replaces the handlers of its
        /// previous one, see ImageDownload.addHandlers().
        let requester = ObjectIdentifier(self)
        Task {
            let expectedURL = imageURL
            await ImageDownloader.shared.getImage(withID: album?.thumbnailId, ofSize: thumbSize, type: .album,
                                            atURL: imageURL, fromServer: album?.user?.server?.uuid,
                                            requestedBy: requester) { [weak self = self] cachedImageURL in
                // Downsample image in cache
                let cachedImage = ImageUtilities.downsample(imageAt: cachedImageURL, to: cellSize, for: .album)
                
                // Guard against cell reuse and set album thumbnail
                Task { @MainActor in
                    guard let self, self.imageURL == expectedURL else { return }
                    self.albumThumbnail.image = cachedImage
                }
            } failure: { @Sendable [weak self = self] _ in
                // Set album thumbnail
                Task { @MainActor in
                    guard let self else { return }
                    self.albumThumbnail.image = pwgImageType.album.placeHolder
                }
            }
        }
    }

    @MainActor
    func applyColorPalette() {
        backgroundColor = PwgColor.background
        contentView.backgroundColor = PwgColor.cellBackground
        albumName.textColor = PwgColor.gray
        numberOfImages.textColor = PwgColor.rightLabel
        recentlyModified?.tintColor = UIColor.white
        recentlyModified?.layer.shadowColor = UIColor.black.cgColor
        recentlyModified?.layer.shadowOpacity = 1.0
        applyColorPaletteToReorderHandle()
    }
    
    static func getName(ofAlbum albumData: Album?) -> String {
        return albumData?.name ?? "—?—"
    }
    
    static func getNberOfImages(fromAlbumData albumData: Album?) -> String {
        // Determine string
        var text = ""
        if albumData?.nbSubAlbums ?? Int32.zero == Int32.zero {
            // There are no sub-albums
            text = Localized.imageCount(Int(albumData?.nbImages ?? 0))
        }
        else if albumData?.totalNbImages ?? Int64.zero == Int64.zero {
            // There are no images but sub-albums
            text = Localized.subAlbumCount(Int(albumData?.nbSubAlbums ?? 0))
        }
        else {
            // There are images and sub-albums
            text = Localized.imageCount(Int(albumData?.totalNbImages ?? 0))
            text += ", "
            text += Localized.subAlbumCount(Int(albumData?.nbSubAlbums ?? 0))
        }
        return text
    }

    override func prepareForReuse() {
        super.prepareForReuse()

        // Pause the ongoing image download if needed
//        if let imageURL = self.imageURL {
//            Task { await ImageDownloader.shared.pauseDownload(atURL: imageURL) }
//        }
        
        // Reset cell
        setLifted(false, animated: false)
        contentView.layer.removeAnimation(forKey: "shake")
        self.imageURL = nil
        self.albumName.text = Localized.loading
        self.numberOfImages.text = ""
        self.recentlyModified.isHidden = true
        self.albumThumbnail.image = pwgImageType.album.placeHolder
    }
}


// MARK: - Album Reorder Mode
extension AlbumCollectionViewCell
{
    /// Scale of the cells in reorder mode
    private static let reorderScale: CGFloat = 0.95
    
    /// Handle showing that the album can be dragged, in the corner opposite to the icon of recent albums
    private func getReorderHandle() -> UIView {
        // Round background
        let handle = UIView()
        handle.isUserInteractionEnabled = false
        handle.layer.cornerRadius = 15
        handle.alpha = 0
        handle.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(handle)
        
        // Symbol
        let config = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        let symbol = UIImageView(image: UIImage(systemName: "line.3.horizontal", withConfiguration: config))
        symbol.translatesAutoresizingMaskIntoConstraints = false
        handle.addSubview(symbol)
        
        NSLayoutConstraint.activate([
            handle.widthAnchor.constraint(equalToConstant: 30),
            handle.heightAnchor.constraint(equalToConstant: 30),
            handle.topAnchor.constraint(equalTo: albumThumbnail.topAnchor, constant: 8),
            handle.trailingAnchor.constraint(equalTo: albumThumbnail.trailingAnchor, constant: -8),
            symbol.centerXAnchor.constraint(equalTo: handle.centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: handle.centerYAnchor)
        ])
        return handle
    }
    
    /// The handle adopts the colours of the banner. The symbol inherits the tint colour of the handle.
    private func applyColorPaletteToReorderHandle() {
        reorderHandle?.backgroundColor = PwgColor.cellBackground
        reorderHandle?.tintColor = PwgColor.gray
    }
    
    /// Shrinks the cell and shows its handle in reorder mode.
    func setReorderMode(_ isActive: Bool, animated: Bool) {
        guard inReorderMode != isActive else { return }
        inReorderMode = isActive
        
        // The rounded corners belong to the cell, not to its content which is shrunk
        contentView.layer.cornerRadius = layer.cornerRadius
        setContentScale(isActive ? Self.reorderScale : 1.0, animated: animated)
        
        // The shadow of a lifted album is drawn outside the cell
        clipsToBounds = !isActive
        
        // Show or hide handle
        if isActive, reorderHandle == nil {
            reorderHandle = getReorderHandle()
            applyColorPaletteToReorderHandle()
            contentView.layoutIfNeeded()
        }
        UIView.animate(withDuration: animated ? 0.25 : 0) { [self] in
            reorderHandle?.alpha = isActive ? 1 : 0
        }
    }
    
    /// The album being dragged recovers its full size and casts a shadow as if it were lifted.
    func setLifted(_ isLifted: Bool, animated: Bool) {
        setContentScale(inReorderMode && !isLifted ? Self.reorderScale : 1.0, animated: animated)
        setShadow(isLifted, animated: animated)
    }
    
    private func setShadow(_ isVisible: Bool, animated: Bool) {
        // Shadows are less visible above dark cells
        let opacity: Float = isVisible ? (UIVars.shared.isDarkPaletteActive ? 0.9 : 0.4) : 0
        guard layer.shadowOpacity != opacity else { return }
        
        if isVisible {
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowRadius = 12
            layer.shadowOffset = CGSize(width: 0, height: 6)
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 14).cgPath
        }
        if animated {
            let animation = CABasicAnimation(keyPath: "shadowOpacity")
            animation.fromValue = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
            animation.toValue = opacity
            animation.duration = 0.25
            layer.add(animation, forKey: "shadowOpacity")
        } else {
            layer.removeAnimation(forKey: "shadowOpacity")
        }
        layer.shadowOpacity = opacity
    }
    
    /// The collection view manages the transform of the cell and the frame of its content view,
    /// so the content is scaled with the transform applied to the sublayers of the cell.
    private func setContentScale(_ scale: CGFloat, animated: Bool) {
        let newTransform = CATransform3DMakeScale(scale, scale, 1)
        guard CATransform3DEqualToTransform(layer.sublayerTransform, newTransform) == false else { return }
        
        if animated, unsafe UIAccessibility.isReduceMotionEnabled == false {
            let animation = CABasicAnimation(keyPath: "sublayerTransform")
            animation.fromValue = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
            animation.toValue = newTransform
            animation.duration = 0.25
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(animation, forKey: "contentScale")
        } else {
            layer.removeAnimation(forKey: "contentScale")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = newTransform
        CATransaction.commit()
    }
    
    /// Shakes the cell until stopShaking() is called to draw attention to the reorder mode.
    func startShaking(afterDelay delay: TimeInterval = 0) {
        guard unsafe UIAccessibility.isReduceMotionEnabled == false,
              contentView.layer.animation(forKey: "shake") == nil
        else { return }
        
        // One degree at most, less for wide cells whose edges would move too much
        let angle = min(CGFloat.pi / 180, 4 / max(bounds.width, 1))
        let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        animation.values = [0, angle, 0, -angle, 0]
        animation.duration = 0.28
        animation.repeatCount = .infinity
        // Continue shaking when the app returns to the foreground
        animation.isRemovedOnCompletion = false
        // Neighbouring cells are out of step
        animation.beginTime = contentView.layer.convertTime(CACurrentMediaTime(), from: nil)
            + delay + Double.random(in: 0...animation.duration)
        contentView.layer.add(animation, forKey: "shake")
    }
    
    /// Brings the cell back to its upright position.
    func stopShaking() {
        guard contentView.layer.animation(forKey: "shake") != nil else { return }
        let angle = contentView.layer.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat
        contentView.layer.removeAnimation(forKey: "shake")
        
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        animation.fromValue = angle ?? 0
        animation.toValue = 0
        animation.duration = 0.1
        contentView.layer.add(animation, forKey: "stopShaking")
    }
}
