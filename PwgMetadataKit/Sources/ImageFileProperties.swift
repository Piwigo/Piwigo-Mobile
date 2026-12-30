//
//  ImageFileProperties.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 26/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  The properties of a photo which Piwigo also holds, as written in its file: title, author, description,
//  keywords and date of creation. They are compared with the ones of the server by the Sync Metadata command.
//  Each property is read from XMP first, then from the IPTC-IIM data, then from EXIF/TIFF.
//

import Foundation
import ImageIO

// MARK: - Date and Time
/// The date and time at which a photo was taken, as written in its file: the numbers are not converted.
public struct ImageFileDateTime: Sendable, Equatable {
    public var year: Int, month: Int, day: Int
    public var hour: Int, minute: Int, second: Int
    /// Digits after the seconds, e.g. "27"
    public var fraction: String?
    /// Offset from UTC, e.g. "+02:00" or "UTC"
    public var offset: String?

    public init(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int,
                fraction: String? = nil, offset: String? = nil) {
        (self.year, self.month, self.day) = (year, month, day)
        (self.hour, self.minute, self.second) = (hour, minute, second)
        self.fraction = fraction
        self.offset = offset
    }

    /// The date of the Piwigo database, "yyyy-MM-dd HH:mm:ss", which has neither sub-seconds nor offset
    public init?(piwigo text: String) {
        let numbers = text.split(whereSeparator: { "- :T".contains($0) }).compactMap { Int($0) }
        guard numbers.count == 6, numbers[0] > 1000, (1...12).contains(numbers[1]), (1...31).contains(numbers[2]),
              (0...23).contains(numbers[3]), (0...59).contains(numbers[4]), (0...60).contains(numbers[5])
        else { return nil }
        self.init(year: numbers[0], month: numbers[1], day: numbers[2],
                  hour: numbers[3], minute: numbers[4], second: numbers[5])
    }

    init?(_ moment: ImageDatesReader.Moment) {
        guard let hour = moment.hour, let minute = moment.minute else { return nil }
        self.init(year: moment.year, month: moment.month, day: moment.day,
                  hour: hour, minute: minute, second: moment.second ?? 0,
                  fraction: moment.fraction, offset: moment.offset)
    }

    /// "yyyy-MM-dd HH:mm:ss", the format of the Piwigo database
    public var piwigoText: String {
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d", year, month, day, hour, minute, second)
    }

    /// "2024-06-12T20:03:41.27+02:00", the format of XMP, with the sub-seconds and offset if known
    public var xmpText: String {
        var text = String(format: "%04d-%02d-%02dT%02d:%02d:%02d", year, month, day, hour, minute, second)
        if let fraction, fraction.isEmpty == false { text += "." + fraction }
        if let offset { text += offset == "UTC" ? "Z" : offset }
        return text
    }

    /// Same date and time to the second, whatever the sub-seconds and the offset
    public func isSameLocalTime(as other: ImageFileDateTime) -> Bool {
        return (year, month, day, hour, minute, second) == (other.year, other.month, other.day,
                                                            other.hour, other.minute, other.second)
    }

    /// The date and time of another moment, with the sub-seconds and the offset of this one, which Piwigo does not hold
    public func withLocalTime(of other: ImageFileDateTime) -> ImageFileDateTime {
        var moment = other
        moment.fraction = fraction
        moment.offset = offset
        return moment
    }
}


// MARK: - Properties
public struct ImageFileProperties: Sendable, Equatable {
    public var title: String?
    public var author: String?
    public var caption: String?
    /// Keywords without duplicates, the last level only of the hierarchical ones ("Places|France|Grenoble" → "Grenoble")
    public var keywords: [String]
    public var dateTaken: ImageFileDateTime?
    /// The date and time of digitization, which follows the date taken when both are the same
    public var dateDigitized: ImageFileDateTime?
    /// Position given by the GPS tags
    public var location: ImageLocation?

    public init(title: String? = nil, author: String? = nil, caption: String? = nil, keywords: [String] = [],
                dateTaken: ImageFileDateTime? = nil, dateDigitized: ImageFileDateTime? = nil,
                location: ImageLocation? = nil) {
        self.title = title
        self.author = author
        self.caption = caption
        self.keywords = keywords
        self.dateTaken = dateTaken
        self.dateDigitized = dateDigitized
        self.location = location
    }

    /// True when the file holds none of the properties
    public var isEmpty: Bool {
        return title == nil && author == nil && caption == nil && keywords.isEmpty && dateTaken == nil
            && location == nil
    }
}

public enum ImageFilePropertiesReader
{
    /// Reads the properties of an image file. Returns nil if the file cannot be read.
    public static func read(from url: URL) -> ImageFileProperties? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options), CGImageSourceGetCount(source) > 0
        else { return nil }
        let values = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [String: Any] ?? [:]
        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, options)
        let iptc = values[kCGImagePropertyIPTCDictionary as String] as? [String: Any] ?? [:]
        let exif = values[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let tiff = values[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]

        var properties = ImageFileProperties()
        properties.title = cleaned(xmpStrings(metadata, "dc:title").first)
            ?? cleaned(iptc[kCGImagePropertyIPTCObjectName as String])
        properties.author = cleaned(xmpStrings(metadata, "dc:creator").joined(separator: ", "))
            ?? cleaned(strings(iptc[kCGImagePropertyIPTCByline as String]).joined(separator: ", "))
            ?? cleaned(tiff[kCGImagePropertyTIFFArtist as String])
        properties.caption = cleaned(xmpStrings(metadata, "dc:description").first)
            ?? cleaned(iptc[kCGImagePropertyIPTCCaptionAbstract as String])
            ?? cleaned(tiff[kCGImagePropertyTIFFImageDescription as String])
        let xmpKeywords = xmpStrings(metadata, "dc:subject")
        properties.keywords = keywords(xmpKeywords.isEmpty ? strings(iptc[kCGImagePropertyIPTCKeywords as String]) : xmpKeywords)

        // Date taken: EXIF, then XMP, then IPTC
        func text(_ values: [String: Any], _ key: CFString) -> String? { values[key as String] as? String }
        let exifTaken = ImageDatesReader.Moment(exif: text(exif, kCGImagePropertyExifDateTimeOriginal),
                                                subsec: text(exif, kCGImagePropertyExifSubsecTimeOriginal),
                                                offset: text(exif, kCGImagePropertyExifOffsetTimeOriginal))
        let xmpTaken = ImageDatesReader.Moment(iso: xmpStrings(metadata, "photoshop:DateCreated").first)
        let iptcTaken = ImageDatesReader.Moment(iptcDate: text(iptc, kCGImagePropertyIPTCDateCreated),
                                                time: text(iptc, kCGImagePropertyIPTCTimeCreated))
        properties.dateTaken = [exifTaken, xmpTaken, iptcTaken].lazy.compactMap { $0.flatMap(ImageFileDateTime.init) }.first
        let exifDigitized = ImageDatesReader.Moment(exif: text(exif, kCGImagePropertyExifDateTimeDigitized),
                                                    subsec: text(exif, kCGImagePropertyExifSubsecTimeDigitized),
                                                    offset: text(exif, kCGImagePropertyExifOffsetTimeDigitized))
        properties.dateDigitized = exifDigitized.flatMap(ImageFileDateTime.init)

        // Location
        let gps = values[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]
        properties.location = ImageLocation(
            latitude: ImageGpsReader.signed(gps, "Latitude", "LatitudeRef", negative: "S"),
            longitude: ImageGpsReader.signed(gps, "Longitude", "LongitudeRef", negative: "W"))
        return properties
    }


    // MARK: - Values
    /// The strings of an XMP property: the text of a simple property, the items of an array or alternative
    static func xmpStrings(_ metadata: CGImageMetadata?, _ path: String) -> [String] {
        guard let metadata, let tag = CGImageMetadataCopyTagWithPath(metadata, nil, path as CFString),
              let value = CGImageMetadataTagCopyValue(tag)
        else { return [] }
        if let text = value as? String { return [text] }
        guard let items = value as? [CGImageMetadataTag] else { return [] }
        return items.compactMap { CGImageMetadataTagCopyValue($0) as? String }
    }

    /// A string or the strings of an array
    static func strings(_ value: Any?) -> [String] {
        if let text = value as? String { return [text] }
        return (value as? [Any])?.compactMap { $0 as? String } ?? []
    }

    /// The text without the spaces around it, nil if empty
    static func cleaned(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), text.isEmpty == false
        else { return nil }
        return text
    }

    /// Keywords cleaned, the last level of the hierarchical ones, without duplicates
    static func keywords(_ values: [String]) -> [String] {
        var keywords = [String]()
        for value in values {
            let leaf = value.split(separator: "|").last.map(String.init) ?? value
            guard let keyword = cleaned(leaf), keywords.contains(keyword) == false else { continue }
            keywords.append(keyword)
        }
        return keywords
    }
}
