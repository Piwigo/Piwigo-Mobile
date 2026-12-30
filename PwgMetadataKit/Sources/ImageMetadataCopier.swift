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
    /// The values set to kCFNull are removed from the JPEG files. ImageIO does not remove those of the TIFF and HEIF
    /// files, and does not change the EXIF data of the HEIF files: their metadata must be replaced.
    /// The destination is replaced if it exists, unless `isValid` refuses the copy.
    /// - Returns: false if the copy could not be written or was refused
    static func copy(_ imageSource: CGImageSource, merging metadata: CGImageMetadata, to destination: URL,
                     isValid: (URL) -> Bool = { _ in true }) -> Bool {
        return copy(imageSource, options: [kCGImageDestinationMetadata: metadata,
                                           kCGImageDestinationMergeMetadata: true], to: destination, isValid: isValid)
    }

    /// Copies `imageSource` to `destination` with `metadata` in place of its metadata: they must be those of the image,
    /// edited. ImageIO ignores the GPS tags merged into a HEIF file, but not those replaced.
    /// The tags whose value changes must be removed before being set: a tag keeps its type, and ImageIO crashes
    /// on a text set in an existing alternative of languages, such as dc:title.
    /// The destination is replaced if it exists, unless `isValid` refuses the copy.
    /// - Returns: false if the copy could not be written or was refused
    static func copy(_ imageSource: CGImageSource, replacingWith metadata: CGImageMetadata, to destination: URL,
                     isValid: (URL) -> Bool = { _ in true }) -> Bool {
        return copy(imageSource, options: [kCGImageDestinationMetadata: metadata], to: destination, isValid: isValid)
    }

    private static func copy(_ imageSource: CGImageSource, options copyOptions: [CFString: Any], to destination: URL,
                             isValid: (URL) -> Bool) -> Bool {
        guard let type = CGImageSourceGetType(imageSource) else { return false }
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".metadata-" + UUID().uuidString + "." + destination.pathExtension)
        guard let imageDestination = CGImageDestinationCreateWithURL(temporary as CFURL, type,
                                                                     CGImageSourceGetCount(imageSource), nil)
        else { return false }
        var error: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(imageDestination, imageSource, copyOptions as CFDictionary, &error),
              isValid(temporary)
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
