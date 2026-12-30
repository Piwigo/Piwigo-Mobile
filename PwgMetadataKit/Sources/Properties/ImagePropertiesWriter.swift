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
    /// The file could not be written, or the changes are not those read in the file written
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
    /// Copies `source` to `destination` with the changes. The destination is replaced if it exists,
    /// only by a file in which the changes are read: ImageIO may ignore some of them without reporting an error.
    public static func write(_ changes: ImageFilePropertyChanges, from source: URL, to destination: URL) throws(ImagePropertiesWriterError) {
        guard canWriteProperties(inFileWithExtension: source.pathExtension) else { throw .unsupportedFormat }

        // The location is written first, in its own copy: the GPS tags are replaced, the other tags are merged
        if let location = changes.location {
            var others = changes
            others.location = nil
            let located = others.isEmpty ? destination : temporaryURL(for: destination)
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

        // Tags to set, kCFNull for the tags to remove
        var tags = [(path: String, value: CFTypeRef)]()
        func set(_ path: String, _ value: CFTypeRef) {
            tags.append((path, value))
        }
        func text(_ value: String) -> CFTypeRef {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? kCFNull : text as CFString
        }

        if let title = changes.title {
            set("dc:title", text(title))
        }
        if let author = changes.author {
            let value = text(author)
            set("dc:creator", value === kCFNull ? value : [value] as CFArray)
            set("tiff:Artist", value)
        }
        if let caption = changes.caption {
            set("dc:description", text(caption))
            set("tiff:ImageDescription", text(caption))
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

        // Copy of the image data with the changed metadata, which replaces the destination
        let isValid: (URL) -> Bool = { areWritten(changes, in: ImageFilePropertiesReader.read(from: $0)) }
        let type = CGImageSourceGetType(imageSource).flatMap { UTType($0 as String) }
        if let type, type.conforms(to: .heif) || type.conforms(to: .heic) {
            // HEIF: ImageIO merges the XMP packet only, and removes nothing. The whole metadata is replaced.
            let metadata = try metadata(of: imageSource, without: tags.map(\.path))
            for tag in tags where tag.value !== kCFNull {
                CGImageMetadataSetValueWithPath(metadata, nil, tag.path as CFString, tag.value)
            }
            guard ImageMetadataCopier.copy(imageSource, replacingWith: metadata, to: destination, isValid: isValid)
            else { throw .writeFailed }
        } else if type == .tiff {
            /// ImageIO writes the TIFF tags of a TIFF file from the XMP ones. Given twice, it drops the keywords and the date.
            // TIFF: ImageIO does not remove the texts merged, nor always replaces them. They are removed first.
            let merged = tags.filter { $0.path.hasPrefix("tiff:") == false }
            let texts = tags.map(\.path).filter { $0.hasPrefix("dc:") || $0.hasPrefix("tiff:") }
            guard texts.isEmpty == false else {
                try merge(merged, into: imageSource, to: destination, isValid: isValid)
                return
            }
            let cleaned = temporaryURL(for: destination)
            defer { try? FileManager.default.removeItem(at: cleaned) }
            guard ImageMetadataCopier.copy(imageSource, replacingWith: try metadata(of: imageSource, without: texts), to: cleaned),
                  let cleanedSource = CGImageSourceCreateWithURL(cleaned as CFURL, options)
            else { throw .writeFailed }
            try merge(merged, into: cleanedSource, to: destination, isValid: isValid)
        } else {
            // JPEG: without TIFF data in the file, ImageIO drops the keywords when it is given TIFF tags
            let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, options) as? [String: Any]
            let hasTiffData = properties?[kCGImagePropertyTIFFDictionary as String] != nil
            try merge(tags.filter { hasTiffData || $0.path.hasPrefix("tiff:") == false },
                      into: imageSource, to: destination, isValid: isValid)
        }
    }

    /// A hidden file next to the destination, for the copies made in several steps
    private static func temporaryURL(for destination: URL) -> URL {
        return destination.deletingLastPathComponent()
            .appendingPathComponent(".properties-" + UUID().uuidString + "." + destination.pathExtension)
    }

    private static func merge(_ tags: [(path: String, value: CFTypeRef)], into imageSource: CGImageSource, to destination: URL,
                              isValid: (URL) -> Bool) throws(ImagePropertiesWriterError) {
        let metadata = CGImageMetadataCreateMutable()
        for tag in tags {
            CGImageMetadataSetValueWithPath(metadata, nil, tag.path as CFString, tag.value)
        }
        guard ImageMetadataCopier.copy(imageSource, merging: metadata, to: destination, isValid: isValid)
        else { throw .writeFailed }
    }

    /// All the metadata of an image except the tags given
    private static func metadata(of imageSource: CGImageSource,
                                 without paths: [String]) throws(ImagePropertiesWriterError) -> CGMutableImageMetadata {
        guard let current = CGImageSourceCopyMetadataAtIndex(imageSource, 0, nil) else { return CGImageMetadataCreateMutable() }
        guard let metadata = CGImageMetadataCreateMutableCopy(current) else { throw .writeFailed }
        for path in paths {
            CGImageMetadataRemoveTagWithPath(metadata, nil, path as CFString)
        }
        return metadata
    }


    // MARK: - Verification
    /// True if the values of the changes are those read in the file written. The location is not compared:
    /// it is written by ImageGpsWriter.
    static func areWritten(_ changes: ImageFilePropertyChanges, in properties: ImageFileProperties?) -> Bool {
        guard let properties else { return false }
        /// XML parsers replace the line breaks by line feeds
        func isWritten(_ value: String?, as read: String?) -> Bool {
            guard let value else { return true }
            func text(_ value: String?) -> String {
                return (ImageFilePropertiesReader.cleaned(value) ?? "").replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
            }
            return text(value) == text(read)
        }
        guard isWritten(changes.title, as: properties.title), isWritten(changes.author, as: properties.author),
              isWritten(changes.caption, as: properties.caption)
        else { return false }
        if let keywords = changes.keywords, ImageFilePropertiesReader.keywords(keywords) != properties.keywords { return false }
        if let dateTaken = changes.dateTaken {
            guard let written = properties.dateTaken, written.isSameLocalTime(as: dateTaken) else { return false }
        }
        return true
    }
}
