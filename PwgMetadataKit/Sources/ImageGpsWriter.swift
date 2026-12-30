//
//  ImageGpsWriter.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 22/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Writes the position of a photo into its file without re-encoding the image
//  and without touching the other metadata.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageGpsWriterError: Error, Sendable {
    case unreadableFile
    case unsupportedFormat
    case writeFailed
}

public enum ImageGpsWriter
{
    // MARK: - Formats
    /// Formats whose GPS tags can be rewritten by ImageIO without re-encoding the image and which the Piwigo server
    /// reads: JPEG, TIFF and HEIF. PNG is not read by the PHP of the server, WebP cannot be written by ImageIO.
    public static func canWriteLocation(inFileWithExtension fileExtension: String) -> Bool {
        return ImageMetadataCopier.canWrite(inFileWithExtension: fileExtension)
    }

    /// GPS tags which no longer describe the photo once it is moved: altitude, speed, track, positioning error.
    /// The date and time of the fix, the direction of the camera and the other GPS tags are kept.
    static let obsoleteKeys = ["GPSAltitude", "GPSAltitudeRef", "GPSSpeed", "GPSSpeedRef",
                               "GPSTrack", "GPSTrackRef", "GPSHPositioningError"]


    // MARK: - Writing
    /// Copies `source` to `destination` with the new position. The destination is replaced if it exists.
    /// - Parameters:
    ///   - latitude: degrees north, negative south
    ///   - longitude: degrees east, negative west
    public static func write(latitude: Double, longitude: Double, from source: URL, to destination: URL) throws(ImageGpsWriterError) {
        guard abs(latitude) <= 90, abs(longitude) <= 180 else { throw .writeFailed }
        try copy(source, to: destination) { metadata in
            let exif = kCGImageMetadataPrefixExif as String
            func set(_ key: String, _ value: String) {
                CGImageMetadataSetValueWithPath(metadata, nil, "\(exif):\(key)" as CFString, value as CFString)
            }
            set("GPSLatitude", xmpCoordinate(abs(latitude), positive: "N", negative: "S", isNegative: latitude < 0))
            set("GPSLongitude", xmpCoordinate(abs(longitude), positive: "E", negative: "W", isNegative: longitude < 0))
            for key in obsoleteKeys {
                CGImageMetadataRemoveTagWithPath(metadata, nil, "\(exif):\(key)" as CFString)
            }
        }
    }

    /// Copies `source` to `destination` without its GPS tags. The destination is replaced if it exists.
    /// ImageIO keeps some of the tags of the TIFF files, such as the direction of the camera, but not the position.
    public static func removeLocation(from source: URL, to destination: URL) throws(ImageGpsWriterError) {
        try copy(source, to: destination) { metadata in
            let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? []
            for tag in tags {
                guard let prefix = CGImageMetadataTagCopyPrefix(tag) as String?,
                      let name = CGImageMetadataTagCopyName(tag) as String?, name.hasPrefix("GPS")
                else { continue }
                CGImageMetadataRemoveTagWithPath(metadata, nil, "\(prefix):\(name)" as CFString)
            }
        }
    }

    /// Copies the image data with its metadata edited, which replaces the destination
    private static func copy(_ source: URL, to destination: URL,
                             editing edit: (CGMutableImageMetadata) -> Void) throws(ImageGpsWriterError) {
        guard canWriteLocation(inFileWithExtension: source.pathExtension) else { throw .unsupportedFormat }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, options),
              CGImageSourceGetType(imageSource) != nil, CGImageSourceGetCount(imageSource) > 0
        else { throw .unreadableFile }

        // All the metadata of the image, or none
        let metadata: CGMutableImageMetadata
        if let current = CGImageSourceCopyMetadataAtIndex(imageSource, 0, nil) {
            guard let copy = CGImageMetadataCreateMutableCopy(current) else { throw .writeFailed }
            metadata = copy
        } else {
            metadata = CGImageMetadataCreateMutable()
        }
        edit(metadata)
        guard ImageMetadataCopier.copy(imageSource, replacingWith: metadata, to: destination) else { throw .writeFailed }
    }

    /// Coordinate written the way XMP does: "48,51.396000N" i.e. degrees, decimal minutes and hemisphere.
    /// The 6 decimals of the minutes keep the 6 decimals of the degrees.
    static func xmpCoordinate(_ value: Double, positive: String, negative: String, isNegative: Bool) -> String {
        var degrees = Int(value)
        var minutes = ((value - Double(degrees)) * 60 * 1e6).rounded() / 1e6
        if minutes >= 60 {
            degrees += 1
            minutes = 0
        }
        return "\(degrees),\(String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), minutes))" + (isNegative ? negative : positive)
    }
}
