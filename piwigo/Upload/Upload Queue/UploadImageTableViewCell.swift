//
//  UploadImageTableViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 17/05/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import CoreData
import PDFKit
import Photos
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

final class UploadImageTableViewCell: UITableViewCell {
    
    // MARK: - Variables
    var fileKey = ""
    var objectID: NSManagedObjectID? = nil
    private let offset: CGFloat = 1.0
    private let playScale: CGFloat = 0.20
    private lazy var scale = CGFloat(fmax(1.0, self.traitCollection.displayScale))

    @IBOutlet weak var cellImage: UIImageView!
    @IBOutlet weak var playIcon: UIImageView!
    @IBOutlet weak var uploadInfoLabel: UILabel!
    @IBOutlet weak var uploadingProgress: UIProgressView!
    @IBOutlet weak var imageInfoLabel: UILabel!
    
    // MARK: - Cell Configuration & Update
    func configure(with upload: Upload, availableWidth: Int, maskedCorner: CACornerMask) {

        // Background color and aspect
        backgroundColor = PwgColor.cellBackground
        playIcon?.layer.shadowColor = UIColor.black.cgColor
        fileKey = upload.fileKey
        objectID = upload.objectID
        
        // Upload info label
        uploadInfoLabel.textColor = PwgColor.leftLabel
        uploadInfoLabel.text = upload.stateLabel
        
        // Uploading progress bar
        switch upload.state {
        case .waiting,
             .preparing, .preparingError, .preparingFail, .formatError, .prepared,
             .uploadingError, .uploadingFail:
            uploadingProgress?.setProgress(0.0, animated: false)
        case .uploaded, .finishing, .finishingError, .finishingFail, .finished, .moderated:
            uploadingProgress?.setProgress(1.0, animated: false)
        case .uploading:
            break
        }

        // Image info label
        imageInfoLabel.textColor = PwgColor.rightLabel
        
        // Prepare image view
        if #available(iOS 26.0, *) {
            // Apply large corner radius to first and last cells.
            // Always clear any CAShapeLayer mask left by a previous roundCorners() call before
            // applying new corner geometry; otherwise a reused cell keeps the old mask and the
            // new cornerRadius / new mask is composited incorrectly, producing wrong corners.
            cellImage.layer.mask = nil
            
            // Apply large corner radius to first and last cells
            let oldCornerRadius: CGFloat = TableViewUtilities.defaultOldRCornerRadius - 2.0
            let newCornerRadius: CGFloat = TableViewUtilities.rowCornerRadius - 2.0
            if maskedCorner.isEmpty {
                cellImage.layer.cornerRadius = oldCornerRadius
                cellImage.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                                 .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            }
            else if maskedCorner.contains(.layerMinXMinYCorner) {
                cellImage.roundCorners(topLeft: newCornerRadius, topRight: oldCornerRadius,
                                       bottomLeft: oldCornerRadius, bottomRight: oldCornerRadius)
            }
            else if maskedCorner.contains(.layerMinXMaxYCorner) {
                cellImage.roundCorners(topLeft: oldCornerRadius, topRight: oldCornerRadius,
                                       bottomLeft: newCornerRadius, bottomRight: oldCornerRadius)
            }
        } else {
            // Fallback on previous version
            cellImage.layer.cornerRadius = TableViewUtilities.rowCornerRadius - 2.0
        }
        
        // Determine from where the file comes from:
        // => Photo Library: use PHAsset local identifier
        // => UIPasteboard, share extension, in-app intent: use identifier of type
        /// - "pwgClipboard" is a header telling that the image/video comes from the pasteboard (see kClipboardPrefix)
        /// - "yyyyMMdd-HHmmssSSSS" is the date at which the objects were retrieved
        /// - "typ" is "-img-", "-mov-", "-pdf-", "-eps-" or "-gif-" depending on the nature of the object (see kImageSuffix, kMovieSuffix, kPdfSuffix, kEpsSuffix, kGifSuffix)
        /// - "#" is the index of the object in the pasteboard
        if upload.localIdentifier.hasPrefix(kClipboardPrefix) ||
           upload.localIdentifier.hasPrefix(kSharedPrefix) ||
           upload.localIdentifier.hasPrefix(kIntentPrefix) {
            // Case of an image stored in the Uploads directory
            prepareThumbnailFromFile(for: upload, availableWidth: availableWidth)
        } else {
            // Case of an image from the local Photo Library
            prepareThumbnailFromAsset(for: upload, availableWidth: availableWidth)
        }
    }
    
    override func prepareForReuse() {
        super.prepareForReuse()

        // Clear any CAShapeLayer mask applied by roundCorners() so that a reused cell
        // never inherits corner geometry from its previous position in the list.
        // Without this, a cell that was once a top/bottom row and is reused as a middle
        // row (or vice-versa) keeps the stale mask, producing incorrect corner rendering.
        cellImage.layer.mask = nil
        cellImage.layer.cornerRadius = 0

        // Forget which request this cell was displaying and empty the progress bar.
        // configure(with:) leaves the bar untouched for a request being uploaded — the
        // notifications drive it — so without this reset a recycled cell would keep showing
        // the progress of the request it displayed before, until the next notification.
        /// Noticeable when both halves of a Live Photo are uploaded, since that doubles the
        /// number of rows and puts the two halves of a same asset next to each other.
        fileKey = ""
        objectID = nil
        uploadingProgress?.setProgress(0.0, animated: false)
    }


    // MARK: - Thumbnail Preparation
    /// Case of an image from the pasteboard
    private func prepareThumbnailFromFile(for upload:Upload, availableWidth:Int) {
        // Get file URL from identifier
        let fileURL = DataDirectories.appUploadsDirectory
            .appendingPathComponent(upload.localIdentifier)
        
        // Task depends on file type
        var image: UIImage!
        if upload.localIdentifier.contains(kImageSuffix) ||
           upload.localIdentifier.contains(kGifSuffix) {
            // Case of a photo (the first frame of an animated GIF)
            playIcon.isHidden = true

            // Retrieve image data from file stored in the Uploads directory
            var fullResImageData: Data = Data()
            do {
                try fullResImageData = NSData (contentsOf: fileURL) as Data

                // Retrieve UIImage from imageData
                image = UIImage(data: fullResImageData) ?? pwgImageType.image.placeHolder

                // Fix orientation if needed
                image = image.fixOrientation()
            }
            catch let error {
                // Could not find the file to upload!
                #if DEBUG
                debugPrint(error.localizedDescription)
                #endif
                image = pwgImageType.image.placeHolder
            }
        }
        else if upload.localIdentifier.contains(kMovieSuffix) {
            // Case of a movie
            let asset = AVURLAsset(url: fileURL, options: nil)
            let imageGenerator = AVAssetImageGenerator(asset: asset)
            imageGenerator.appliesPreferredTrackTransform = true
            do {
                image = unsafe UIImage(cgImage: try imageGenerator.copyCGImage(at: CMTimeMake(value: 0, timescale: 1), actualTime: nil))
            } catch {
                image = pwgImageType.image.placeHolder
            }
            
            // Add movie icon
            playIcon.isHidden = false
        }
        else if upload.localIdentifier.contains(kPdfSuffix) {
            // Case of a PDF file
            playIcon.isHidden = true
            image = PDFDocument(url: fileURL)?.extractedImage() ?? pwgImageType.image.placeHolder
        }
        else if upload.localIdentifier.contains(kEpsSuffix) {
            // Case of an EPS file — render its embedded preview if present, else a placeholder
            playIcon.isHidden = true
            image = (try? Data(contentsOf: fileURL))?.epsPreviewImage() ?? pwgImageType.image.placeHolder
        }
        else {
            // Unknown type
            playIcon.isHidden = true
            image = pwgImageType.image.placeHolder
        }

        // Scale/crop image
        let finalImage = image.crop(width: 1.0, height: 1.0)?.resize(to: 58.0, opaque: true, scale: scale)
        changeCellImageIfNeeded(withImage: finalImage ?? pwgImageType.image.placeHolder)

        // Image available
        var text = ""
        if [.preparingError, .preparingFail, .formatError,
            .uploadingError, .uploadingFail, .finishingError].contains(upload.state) {
            // Display error message
            text = upload.requestError
        } else if image != pwgImageType.image.placeHolder {
            // Display image information
            let maxSize = upload.resizeImageOnUpload ? upload.photoMaxSize : Int16.max
            text = getImageInfo(from: image ?? pwgImageType.image.placeHolder,
                                for: availableWidth - 2*Int(indentationWidth),
                                maxSize: maxSize)
        }
        imageInfoLabel.text = text
    }

    /// Case of an image from the Photo Library
    private func prepareThumbnailFromAsset(for upload:Upload, availableWidth:Int) {
        // Get corresponding image asset
        guard let imageAsset = PHAsset.fetchAssets(withLocalIdentifiers: [upload.localIdentifier], options: nil).firstObject else {
            cellImage.image = pwgImageType.image.placeHolder
            imageInfoLabel.text = upload.requestError
            uploadingProgress?.setProgress(0.0, animated: false)
            playIcon.isHidden = true
            return
        }
        
        // Image asset available
        var text = ""
        if [.preparingError, .preparingFail, .formatError,
            .uploadingError, .uploadingFail, .finishingError].contains(upload.state) {
            // Display error message
            text = upload.requestError
        } else {
            // Display image information
            let maxSize = upload.resizeImageOnUpload ? upload.photoMaxSize : Int16.max
            text = getImageInfo(from: imageAsset, for: availableWidth - 2*Int(indentationWidth),
                                maxSize: maxSize)
        }
        imageInfoLabel.text = text

        // Cell image: retrieve data of right size and crop image
        let squareSize = CGSize(width: 58.0 * scale, height: 58.0 * scale)
        let cropToSquare = PHImageRequestOptions()
        cropToSquare.resizeMode = .exact
        let cropSideLength = min(imageAsset.pixelWidth, imageAsset.pixelHeight)
        let square = CGRect(x: 0, y: 0, width: cropSideLength, height: cropSideLength)
        let cropRect = square.applying(CGAffineTransform(scaleX: CGFloat(1.0 / Float(imageAsset.pixelWidth)), y: CGFloat(1.0 / Float(imageAsset.pixelHeight))))
        cropToSquare.normalizedCropRect = cropRect

        PHImageManager.default().requestImage(for: imageAsset, targetSize: squareSize, contentMode: .aspectFill, options: cropToSquare, resultHandler: { result, info in
            DispatchQueue.main.async {
                guard let image = result else {
                    if let error = info?[PHImageErrorKey] as? (any Error) {
                        #if DEBUG
                        debugPrint("••> Error : \(error.localizedDescription)")
                        #endif
                    }
                    self.changeCellImageIfNeeded(withImage: pwgImageType.image.placeHolder)
                    return
                }

                self.changeCellImageIfNeeded(withImage: image)
            }
        })
        
        // Video icon?
        // A Live Photo is an image asset, but this request may carry its video half
        playIcon.isHidden = (imageAsset.mediaType != .video) && (upload.part != .pairedVideo)
    }
    
    private func getImageInfo(from imageAsset: PHAsset, for availableWidth: Int, maxSize: Int16) -> String {
        var pixelWidth = Float(imageAsset.pixelWidth)
        var pixelHeight = Float(imageAsset.pixelHeight)
        let imageSize = max(pixelWidth, pixelHeight)
        let maxPhotoSize = pwgPhotoMaxSizes(rawValue: maxSize)?.pixels ?? Int.max
        if imageSize > Float(maxPhotoSize) {
            // Will be downsized
            pixelWidth *= Float(maxPhotoSize) / imageSize
            pixelHeight *= Float(maxPhotoSize) / imageSize
        }
        switch imageAsset.mediaType {
        case .image:
            return imageInfo(for: availableWidth, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                             creationDate: imageAsset.creationDate)
        case .video:
            return videoInfo(for: availableWidth, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                             duration: imageAsset.duration, creationDate: imageAsset.creationDate)
        default:
            if let creationDate = imageAsset.creationDate {
                return DateFormatter.localizedString(from: creationDate, dateStyle: .full, timeStyle: .none)
            }
        }
        return ""
    }

    private func getImageInfo(from image: UIImage, for availableWidth: Int, maxSize: Int16) -> String {
        var pixelWidth = Float(image.size.width)
        var pixelHeight = Float(image.size.height)
        let imageSize = max(pixelWidth, pixelHeight)
        let maxPhotoSize = pwgPhotoMaxSizes(rawValue: maxSize)?.pixels ?? Int.max
        if imageSize > Float(maxPhotoSize) {
            // Will be downsized
            pixelWidth *= Float(maxPhotoSize) / imageSize
            pixelHeight *= Float(maxPhotoSize) / imageSize
        }
        return imageInfo(for: availableWidth, pixelWidth: pixelWidth, pixelHeight: pixelHeight, creationDate: Date())
    }

    private func changeCellImageIfNeeded(withImage image: UIImage) {
        if let oldImage = self.cellImage.image {
            if oldImage.isEqual(image) == false {
                self.cellImage.image = image
            }
        } else {
            self.cellImage.image = image
        }
    }
    

    // MARK: - Utilities
    private func imageInfo(for availableWidth:Int,
                           pixelWidth: Float, pixelHeight: Float, creationDate: Date?) -> String {
        // Check date
        guard let creationDate = creationDate else {
            return unsafe String(format: "%.0fx%.0f", pixelWidth, pixelHeight)
        }
        
        // Info depends on content size
        var dateString: String = ""
        let preferredContenSize = traitCollection.preferredContentSizeCategory
        switch preferredContenSize {
        case .extraSmall, .small, .medium, .large, .extraLarge:
            dateString = creationDate.formatted(.dateTime
                .day(.defaultDigits) .month(.wide) .year(.twoDigits) .hour() .minute())
        
        case .extraExtraLarge, .extraExtraExtraLarge:
            switch availableWidth {
            case ...375:
                dateString = creationDate.formatted(.dateTime
                    .day(.defaultDigits) .month(.abbreviated) .year(.defaultDigits))
            case 376...402:
                fallthrough
            default:
                dateString = creationDate.formatted(.dateTime
                    .day(.defaultDigits) .month(.wide) .year(.defaultDigits))
            }

        case .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge:
            dateString = creationDate.formatted(.dateTime
                .day(.twoDigits) .month(.abbreviated) .year(.twoDigits))

        case .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge:
            dateString = creationDate.formatted(.dateTime
                .day(.twoDigits) .month(.twoDigits) .year(.twoDigits))

        default:
            break
        }
        return unsafe String(format: "%.0fx%.0f • %@", pixelWidth, pixelHeight, dateString)
    }
    
    private func videoInfo(for availableWidth:Int,
                           pixelWidth: Float, pixelHeight: Float,
                           duration: TimeInterval, creationDate: Date?) -> String {
        // Duration
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [ .minute, .second ]
        formatter.zeroFormattingBehavior = [ .pad ]
        let formattedDuration = formatter.string(from: duration)!

        // Check date
        guard let creationDate = creationDate else {
            return unsafe String(format: "%.0fx%.0f • %@", pixelWidth, pixelHeight, formattedDuration)
        }

        // Info depends on content size
        var dateString: String = ""
        let preferredContenSize = traitCollection.preferredContentSizeCategory
        switch preferredContenSize {
        case .extraSmall, .small, .medium, .large, .extraLarge:
            dateString = creationDate.formatted(.dateTime
                .day(.twoDigits) .month(.abbreviated) .year(.twoDigits) .hour() .minute())
        
        case .extraExtraLarge, .extraExtraExtraLarge:
            switch availableWidth {
            case ...375:
                dateString = creationDate.formatted(.dateTime
                    .day(.defaultDigits) .month(.abbreviated) .year(.defaultDigits))
            case 376...402:
                fallthrough
            default:
                dateString = creationDate.formatted(.dateTime
                    .day(.defaultDigits) .month(.wide) .year(.defaultDigits))
            }

        case .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge:
            dateString = creationDate.formatted(.dateTime
                .day(.twoDigits) .month(.abbreviated) .year(.twoDigits))

        case .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge:
            dateString = creationDate.formatted(.dateTime
                .day(.twoDigits) .month(.twoDigits) .year(.twoDigits))

        default:
            break
        }
        return unsafe String(format: "%.0fx%.0f • %@ • %@", pixelWidth, pixelHeight, formattedDuration, dateString)
    }
}
