//
//  ImageMetadataCopier.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 26/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Copies an image file with some of its metadata changed, without re-encoding the image.
//  The XMP properties given are merged with those of the file: ImageIO writes them in the XMP packet
//  and in the EXIF, TIFF and IPTC-IIM data which hold the same information.
//

import Foundation
import ImageIO

enum ImageMetadataCopier
{
    /// Formats whose metadata ImageIO rewrites without re-encoding the image and which the Piwigo server reads:
    /// JPEG, TIFF and HEIF. PNG is not read by the PHP of the server, WebP cannot be written by ImageIO.
    static let writableExtensions: Set<String> = ["jpg", "jpeg", "jpe", "tif", "tiff", "heic", "heif"]

    static func canWrite(inFileWithExtension fileExtension: String) -> Bool {
        return writableExtensions.contains(fileExtension.lowercased())
    }

    /// Copies `imageSource` to `destination` with `metadata` merged into its metadata.
    /// The values set to kCFNull are removed. The destination is replaced if it exists.
    /// - Returns: false if the copy could not be written
    static func copy(_ imageSource: CGImageSource, merging metadata: CGImageMetadata, to destination: URL) -> Bool {
        guard let type = CGImageSourceGetType(imageSource) else { return false }
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".metadata-" + UUID().uuidString + "." + destination.pathExtension)
        guard let imageDestination = CGImageDestinationCreateWithURL(temporary as CFURL, type,
                                                                     CGImageSourceGetCount(imageSource), nil)
        else { return false }
        let copyOptions: [CFString: Any] = [kCGImageDestinationMetadata: metadata,
                                            kCGImageDestinationMergeMetadata: true]
        var error: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(imageDestination, imageSource, copyOptions as CFDictionary, &error)
        else {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }

        // The copy replaces the destination
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }
        return true
    }
}
