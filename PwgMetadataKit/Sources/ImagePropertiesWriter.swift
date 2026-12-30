//
//  ImagePropertiesWriter.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 26/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Writes the title, author, description, keywords, date taken and location of a photo into its file, without re-encoding
//  the image and without touching the other metadata. Each property is set in XMP, and ImageIO writes it in the
//  IPTC-IIM, EXIF and TIFF tags holding the same information, so that a server reading any of them reads the same.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImagePropertiesWriterError: Error, Sendable {
    case unreadableFile
    case unsupportedFormat
    case writeFailed
}

/// The properties to change in a file: nil leaves a property as it is, an empty value removes it
public struct ImageFilePropertyChanges: Sendable, Equatable {
    public var title: String?
    public var author: String?
    public var caption: String?
    public var keywords: [String]?
    /// The local date and time to write. The sub-seconds and the offset of the file are kept.
    public var dateTaken: ImageFileDateTime?
    /// Removing the location removes all the GPS tags
    public var location: ImageLocationChange?

    public init(title: String? = nil, author: String? = nil, caption: String? = nil,
                keywords: [String]? = nil, dateTaken: ImageFileDateTime? = nil,
                location: ImageLocationChange? = nil) {
        self.title = title
        self.author = author
        self.caption = caption
        self.keywords = keywords
        self.dateTaken = dateTaken
        self.location = location
    }

    /// True when nothing changes
    public var isEmpty: Bool {
        return title == nil && author == nil && caption == nil && keywords == nil && dateTaken == nil
            && location == nil
    }
}

public enum ImagePropertiesWriter
{
    // MARK: - Formats
    /// JPEG, TIFF and HEIF files, see ImageMetadataCopier
    public static func canWriteProperties(inFileWithExtension fileExtension: String) -> Bool {
        return ImageMetadataCopier.canWrite(inFileWithExtension: fileExtension)
    }


    // MARK: - Writing
    /// Copies `source` to `destination` with the changes. The destination is replaced if it exists.
    public static func write(_ changes: ImageFilePropertyChanges, from source: URL, to destination: URL) throws(ImagePropertiesWriterError) {
        guard canWriteProperties(inFileWithExtension: source.pathExtension) else { throw .unsupportedFormat }

        // The location is written first, in its own copy: the GPS tags are replaced, the other tags are merged
        if let location = changes.location {
            var others = changes
            others.location = nil
            let located = others.isEmpty ? destination : destination.deletingLastPathComponent()
                .appendingPathComponent(".location-" + UUID().uuidString + "." + destination.pathExtension)
            defer { if located != destination { try? FileManager.default.removeItem(at: located) } }
            do {
                switch location {
                case .set(let place):
                    try ImageGpsWriter.write(latitude: place.latitude, longitude: place.longitude, from: source, to: located)
                case .remove:
                    try ImageGpsWriter.removeLocation(from: source, to: located)
                }
            } catch .unreadableFile {
                throw .unreadableFile
            } catch .unsupportedFormat {
                throw .unsupportedFormat
            } catch {
                throw .writeFailed
            }
            if others.isEmpty == false {
                try write(others, from: located, to: destination)
            }
            return
        }

        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, options),
              CGImageSourceGetType(imageSource) != nil, CGImageSourceGetCount(imageSource) > 0
        else { throw .unreadableFile }

        // Tags to merge with the existing metadata, kCFNull for the tags to remove
        guard let metadata = CGImageMetadataCreateMutable() as CGMutableImageMetadata? else { throw .writeFailed }
        func set(_ path: String, _ value: CFTypeRef) {
            CGImageMetadataSetValueWithPath(metadata, nil, path as CFString, value)
        }
        func text(_ value: String) -> CFTypeRef {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? kCFNull : text as CFString
        }

        /// ImageIO writes the TIFF tags of a TIFF file from the XMP ones. Given twice, it drops the keywords and the date.
        let isTiff = CGImageSourceGetType(imageSource).map { UTType($0 as String) == .tiff } ?? false
        if let title = changes.title {
            set("dc:title", text(title))
        }
        if let author = changes.author {
            let value = text(author)
            set("dc:creator", value === kCFNull ? value : [value] as CFArray)
            if isTiff == false { set("tiff:Artist", value) }
        }
        if let caption = changes.caption {
            set("dc:description", text(caption))
            if isTiff == false { set("tiff:ImageDescription", text(caption)) }
        }
        if let keywords = changes.keywords {
            let values = ImageFilePropertiesReader.keywords(keywords)
            set("dc:subject", values.isEmpty ? kCFNull : values as CFArray)
        }
        if let dateTaken = changes.dateTaken {
            // The sub-seconds and offset of the file are kept: Piwigo holds neither
            let current = ImageFilePropertiesReader.read(from: source)
            /// ImageIO maps photoshop:DateCreated to the EXIF DateTimeOriginal and IPTC DateCreated/TimeCreated,
            /// and xmp:CreateDate to the EXIF DateTimeDigitized: the exif: paths do not replace existing EXIF dates.
            let taken = current?.dateTaken?.withLocalTime(of: dateTaken) ?? dateTaken
            set("exif:DateTimeOriginal", taken.xmpText as CFString)
            set("photoshop:DateCreated", taken.xmpText as CFString)
            // The date of digitization follows when it was the date taken
            if let oldTaken = current?.dateTaken, let digitized = current?.dateDigitized,
               digitized.isSameLocalTime(as: oldTaken) {
                let newDigitized = digitized.withLocalTime(of: dateTaken).xmpText as CFString
                set("exif:DateTimeDigitized", newDigitized)
                set("xmp:CreateDate", newDigitized)
            }
        }

        // Copy of the image data with the merged metadata, which replaces the destination
        guard ImageMetadataCopier.copy(imageSource, merging: metadata, to: destination) else { throw .writeFailed }
    }
}
