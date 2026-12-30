//
//  MetadataSyncTests.swift
//  PwgMetadataKitTests
//
//  Created by Eddy Lelièvre-Berna on 26/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import PwgMetadataKit

final class MetadataSyncTests: XCTestCase
{
    // MARK: - Files
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A small image file of the type given with the metadata given
    private func makeImage(properties: [String: Any], type: UTType = .jpeg, named name: String = "IMG_4821.jpg") throws -> URL {
        let url = directory.appendingPathComponent(name)
        let context = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private var cameraProperties: [String: Any] {
        return [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Apple",
                kCGImagePropertyTIFFModel as String: "iPhone 16 Pro",
                kCGImagePropertyTIFFArtist as String: "Camera Owner"],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2024:06:12 18:03:41",
                kCGImagePropertyExifSubsecTimeOriginal as String: "27",
                kCGImagePropertyExifOffsetTimeOriginal as String: "+02:00",
                kCGImagePropertyExifDateTimeDigitized as String: "2024:06:12 18:03:41",
                kCGImagePropertyExifSubsecTimeDigitized as String: "27",
                kCGImagePropertyExifOffsetTimeDigitized as String: "+02:00",
                kCGImagePropertyExifLensModel as String: "iPhone 16 Pro back camera"],
            kCGImagePropertyIPTCDictionary as String: [
                kCGImagePropertyIPTCObjectName as String: "Coucher de soleil",
                kCGImagePropertyIPTCKeywords as String: ["alps", "Places|France|Grenoble", "sky", "alps"]]
        ]
    }

    private func properties(of url: URL) -> [String: Any] {
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
    }

    private func dictionary(_ key: CFString, of url: URL) -> [String: Any] {
        return properties(of: url)[key as String] as? [String: Any] ?? [:]
    }


    // MARK: - Reading
    func testPropertiesAreReadFromIptcExifAndTiff() throws {
        let url = try makeImage(properties: cameraProperties)
        let properties = try XCTUnwrap(ImageFilePropertiesReader.read(from: url))
        XCTAssertEqual(properties.title, "Coucher de soleil")
        XCTAssertEqual(properties.author, "Camera Owner")
        XCTAssertNil(properties.caption)
        XCTAssertEqual(properties.keywords, ["alps", "Grenoble", "sky"])
        XCTAssertEqual(properties.dateTaken,
                       ImageFileDateTime(year: 2024, month: 6, day: 12, hour: 18, minute: 3, second: 41,
                                         fraction: "27", offset: "+02:00"))
        XCTAssertEqual(properties.dateTaken?.xmpText, "2024-06-12T18:03:41.27+02:00")
    }

    func testPiwigoDatesAreParsed() {
        let date = ImageFileDateTime(piwigo: "2024-06-12 20:03:41")
        XCTAssertEqual(date?.piwigoText, "2024-06-12 20:03:41")
        XCTAssertNil(date?.offset)
        XCTAssertNil(ImageFileDateTime(piwigo: ""))
        XCTAssertNil(ImageFileDateTime(piwigo: "0000-00-00 00:00:00"))
        XCTAssertNil(ImageFileDateTime(piwigo: "2024-13-12 20:03:41"))
    }


    // MARK: - Writing
    func testWrittenPropertiesAreReadInEveryDirectory() throws {
        let source = try makeImage(properties: cameraProperties)
        let destination = directory.appendingPathComponent("modified.jpg")
        var changes = ImageFilePropertyChanges(title: "Sunset at Grenoble", author: "E. Lelièvre-Berna",
                                               caption: "View from the Bastille", keywords: ["Alps", "Grenoble", "Sunset"])
        changes.dateTaken = ImageFileDateTime(piwigo: "2024-06-12 20:03:41")
        try ImagePropertiesWriter.write(changes, from: source, to: destination)

        // XMP, read first
        let read = try XCTUnwrap(ImageFilePropertiesReader.read(from: destination))
        XCTAssertEqual(read.title, "Sunset at Grenoble")
        XCTAssertEqual(read.author, "E. Lelièvre-Berna")
        XCTAssertEqual(read.caption, "View from the Bastille")
        XCTAssertEqual(read.keywords, ["Alps", "Grenoble", "Sunset"])

        // IPTC-IIM
        let iptc = dictionary(kCGImagePropertyIPTCDictionary, of: destination)
        XCTAssertEqual(iptc[kCGImagePropertyIPTCObjectName as String] as? String, "Sunset at Grenoble")
        XCTAssertEqual(iptc[kCGImagePropertyIPTCByline as String] as? [String], ["E. Lelièvre-Berna"])
        XCTAssertEqual(iptc[kCGImagePropertyIPTCCaptionAbstract as String] as? String, "View from the Bastille")
        XCTAssertEqual(iptc[kCGImagePropertyIPTCKeywords as String] as? [String], ["Alps", "Grenoble", "Sunset"])

        // EXIF and TIFF: the sub-seconds and the offset of the file are kept, the date digitized follows
        let exif = dictionary(kCGImagePropertyExifDictionary, of: destination)
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String, "2024:06:12 20:03:41")
        XCTAssertEqual(exif[kCGImagePropertyExifSubsecTimeOriginal as String] as? String, "27")
        XCTAssertEqual(exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String, "+02:00")
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeDigitized as String] as? String, "2024:06:12 20:03:41")
        XCTAssertEqual(exif[kCGImagePropertyExifLensModel as String] as? String, "iPhone 16 Pro back camera")
        let tiff = dictionary(kCGImagePropertyTIFFDictionary, of: destination)
        XCTAssertEqual(tiff[kCGImagePropertyTIFFArtist as String] as? String, "E. Lelièvre-Berna")
        XCTAssertEqual(tiff[kCGImagePropertyTIFFImageDescription as String] as? String, "View from the Bastille")
        XCTAssertEqual(tiff[kCGImagePropertyTIFFModel as String] as? String, "iPhone 16 Pro")
        XCTAssertEqual(read.dateTaken?.xmpText, "2024-06-12T20:03:41.27+02:00")
    }

    func testOnlyTheChangedPropertiesAreWritten() throws {
        let source = try makeImage(properties: cameraProperties)
        let destination = directory.appendingPathComponent("modified.jpg")
        try ImagePropertiesWriter.write(ImageFilePropertyChanges(caption: "Storm"), from: source, to: destination)
        let read = try XCTUnwrap(ImageFilePropertiesReader.read(from: destination))
        XCTAssertEqual(read.title, "Coucher de soleil")
        XCTAssertEqual(read.author, "Camera Owner")
        XCTAssertEqual(read.caption, "Storm")
        XCTAssertEqual(read.keywords, ["alps", "Grenoble", "sky"])
        XCTAssertEqual(read.dateTaken?.piwigoText, "2024-06-12 18:03:41")
    }

    func testEmptyValuesRemoveProperties() throws {
        let source = try makeImage(properties: cameraProperties)
        let destination = directory.appendingPathComponent("modified.jpg")
        try ImagePropertiesWriter.write(ImageFilePropertyChanges(title: "", keywords: []), from: source, to: destination)
        let read = try XCTUnwrap(ImageFilePropertiesReader.read(from: destination))
        XCTAssertNil(read.title)
        XCTAssertEqual(read.keywords, [])
        let iptc = dictionary(kCGImagePropertyIPTCDictionary, of: destination)
        XCTAssertNil(iptc[kCGImagePropertyIPTCObjectName as String])
        XCTAssertNil(iptc[kCGImagePropertyIPTCKeywords as String])
    }

    func testDateWithoutOffsetIsWrittenWithoutOffset() throws {
        var camera = cameraProperties
        camera[kCGImagePropertyExifDictionary as String] = [kCGImagePropertyExifDateTimeOriginal as String: "2024:06:12 18:03:41"]
        let source = try makeImage(properties: camera)
        let destination = directory.appendingPathComponent("modified.jpg")
        try ImagePropertiesWriter.write(ImageFilePropertyChanges(dateTaken: ImageFileDateTime(piwigo: "2024-06-13 09:00:00")),
                                        from: source, to: destination)
        let exif = dictionary(kCGImagePropertyExifDictionary, of: destination)
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String, "2024:06:13 09:00:00")
        XCTAssertNil(exif[kCGImagePropertyExifOffsetTimeOriginal as String])
        XCTAssertNil(exif[kCGImagePropertyExifDateTimeDigitized as String])
    }

    /// Files whose texts are written in every directory, only in EXIF, or missing
    private func makeImagesWithTexts() throws -> [URL] {
        var urls = [URL]()
        for (type, ext) in [(UTType.jpeg, "jpg"), (.heic, "heic"), (.tiff, "tif")] {
            var full = cameraProperties
            var tiff = full[kCGImagePropertyTIFFDictionary as String] as! [String: Any]
            tiff[kCGImagePropertyTIFFImageDescription as String] = "Old description"
            full[kCGImagePropertyTIFFDictionary as String] = tiff
            full[kCGImagePropertyGPSDictionary as String] = [
                kCGImagePropertyGPSLatitude as String: 52.0001, kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 4.354, kCGImagePropertyGPSLongitudeRef as String: "E"]
            full[kCGImagePropertyMakerAppleDictionary as String] = ["1": 14, "17": "ABCDEF"]
            urls.append(try makeImage(properties: full, type: type, named: "full." + ext))
            full[kCGImagePropertyIPTCDictionary as String] = nil
            urls.append(try makeImage(properties: full, type: type, named: "exif." + ext))
            urls.append(try makeImage(properties: [:], type: type, named: "bare." + ext))
            urls.append(try makeImage(properties: [kCGImagePropertyOrientation as String: 6], type: type, named: "rotated." + ext))
        }
        return urls
    }

    /// The metadata which a change of the texts must keep
    private func otherMetadata(of url: URL) -> [String: NSDictionary] {
        var others = [String: NSDictionary]()
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary,
                    kCGImagePropertyMakerAppleDictionary, kCGImagePropertyTIFFDictionary] {
            var values = dictionary(key, of: url)
            values[kCGImagePropertyTIFFArtist as String] = nil
            values[kCGImagePropertyTIFFImageDescription as String] = nil
            /// ImageIO drops the offset from UTC of the TIFF files, and adds the size of the tiles to the HEIF files
            if url.pathExtension == "tif" { values[kCGImagePropertyExifOffsetTimeOriginal as String] = nil }
            values[kCGImagePropertyTIFFTileWidth as String] = nil
            values[kCGImagePropertyTIFFTileLength as String] = nil
            others[key as String] = values as NSDictionary
        }
        others["Orientation"] = ["value": properties(of: url)[kCGImagePropertyOrientation as String] as? Int ?? 1]
        return others
    }

    private func pixels(of url: URL) -> Data? {
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
        return CGImageSourceCreateImageAtIndex(source, 0, nil)?.dataProvider?.data as Data?
    }

    func testTextsAreReplacedThenRemovedInEveryFormat() throws {
        let steps: [ImageFilePropertyChanges] = [
            ImageFilePropertyChanges(author: "Author B"),
            ImageFilePropertyChanges(title: "Été à Grenoble 😀", caption: "Two lines\nand a longer description"),
            ImageFilePropertyChanges(title: "Title C", author: "Author C", caption: "Description C"),
            ImageFilePropertyChanges(author: ""),
            ImageFilePropertyChanges(title: "", caption: ""),
            ImageFilePropertyChanges(title: "Title D", author: "Author D", caption: "Description D", keywords: ["one", "two"]),
            ImageFilePropertyChanges(keywords: []),
            ImageFilePropertyChanges(title: "", author: "", caption: "")]
        for source in try makeImagesWithTexts() {
            var expected = try XCTUnwrap(ImageFilePropertiesReader.read(from: source))
            let others = otherMetadata(of: source), image = pixels(of: source)
            XCTAssertNotNil(image)
            var current = source
            for (index, changes) in steps.enumerated() {
                let name = "\(source.lastPathComponent), step \(index)"
                let destination = directory.appendingPathComponent("step\(index)-" + source.lastPathComponent)
                try ImagePropertiesWriter.write(changes, from: current, to: destination)
                if let title = changes.title { expected.title = title.isEmpty ? nil : title }
                if let author = changes.author { expected.author = author.isEmpty ? nil : author }
                if let caption = changes.caption { expected.caption = caption.isEmpty ? nil : caption }
                if let keywords = changes.keywords { expected.keywords = keywords }
                let read = try XCTUnwrap(ImageFilePropertiesReader.read(from: destination))
                XCTAssertEqual(read.title, expected.title, name)
                XCTAssertEqual(read.author, expected.author, name)
                XCTAssertEqual(read.caption, expected.caption, name)
                XCTAssertEqual(read.keywords, expected.keywords, name)
                XCTAssertEqual(read.dateTaken?.piwigoText, expected.dateTaken?.piwigoText, name)
                XCTAssertEqual(read.location, expected.location, name)

                // No directory keeps an old value
                let tiff = dictionary(kCGImagePropertyTIFFDictionary, of: destination)
                if let artist = tiff[kCGImagePropertyTIFFArtist as String] as? String {
                    XCTAssertEqual(artist, expected.author, name)
                }
                if let description = tiff[kCGImagePropertyTIFFImageDescription as String] as? String {
                    XCTAssertEqual(description, expected.caption, name)
                }
                if source.lastPathComponent.hasPrefix("bare") == false, source.lastPathComponent.hasPrefix("rotated") == false {
                    let before = others, after = otherMetadata(of: destination)
                    for key in before.keys { XCTAssertEqual(after[key], before[key], "\(name), \(key)") }
                }
                XCTAssertEqual(properties(of: destination)[kCGImagePropertyOrientation as String] as? Int ?? 1,
                               properties(of: source)[kCGImagePropertyOrientation as String] as? Int ?? 1, name)
                XCTAssertEqual(pixels(of: destination), image, name)
                current = destination
            }
        }
        // No intermediate file is left
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertFalse(names.contains { $0.hasPrefix(".") })
    }

    func testDateIsReplacedWithTheTextsInEveryFormat() throws {
        for (type, name) in [(UTType.jpeg, "photo.jpg"), (.heic, "photo.heic"), (.tiff, "photo.tif")] {
            let source = try makeImage(properties: cameraProperties, type: type, named: name)
            let dated = directory.appendingPathComponent("dated-" + name)
            try ImagePropertiesWriter.write(ImageFilePropertyChanges(dateTaken: ImageFileDateTime(piwigo: "2024-06-12 20:03:41")),
                                            from: source, to: dated)
            XCTAssertEqual(ImageFilePropertiesReader.read(from: dated)?.dateTaken?.piwigoText, "2024-06-12 20:03:41", name)
            let all = directory.appendingPathComponent("all-" + name)
            try ImagePropertiesWriter.write(ImageFilePropertyChanges(title: "T", author: "A", caption: "C", keywords: ["K"],
                                                                     dateTaken: ImageFileDateTime(piwigo: "2025-01-02 03:04:05")),
                                            from: dated, to: all)
            let read = try XCTUnwrap(ImageFilePropertiesReader.read(from: all))
            XCTAssertEqual([read.title, read.author, read.caption, read.keywords.first], ["T", "A", "C", "K"], name)
            XCTAssertEqual(read.dateTaken?.piwigoText, "2025-01-02 03:04:05", name)
            XCTAssertEqual(read.dateDigitized?.piwigoText, "2025-01-02 03:04:05", name)
            let exif = dictionary(kCGImagePropertyExifDictionary, of: all)
            XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String, "2025:01:02 03:04:05", name)
        }
    }

    func testFileIsNotReplacedWhenTheChangesAreNotRead() throws {
        let changes = ImageFilePropertyChanges(title: "T", author: "", keywords: ["K"],
                                               dateTaken: ImageFileDateTime(piwigo: "2025-01-02 03:04:05"))
        var written = ImageFileProperties(title: "T", keywords: ["K"], dateTaken: ImageFileDateTime(piwigo: "2025-01-02 03:04:05"))
        XCTAssertTrue(ImagePropertiesWriter.areWritten(changes, in: written))
        written.author = "Camera Owner"
        XCTAssertFalse(ImagePropertiesWriter.areWritten(changes, in: written))
        written.author = nil
        written.title = "Old title"
        XCTAssertFalse(ImagePropertiesWriter.areWritten(changes, in: written))
        XCTAssertFalse(ImagePropertiesWriter.areWritten(changes, in: nil))

        // The destination is left as it is when the copy is refused
        let source = try makeImage(properties: cameraProperties)
        let destination = directory.appendingPathComponent("existing.jpg")
        try Data("existing".utf8).write(to: destination)
        let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil)!
        XCTAssertFalse(ImageMetadataCopier.copy(imageSource, merging: CGImageMetadataCreateMutable(), to: destination) { _ in false })
        XCTAssertEqual(try Data(contentsOf: destination), Data("existing".utf8))
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertFalse(names.contains { $0.hasPrefix(".") })
    }

    func testTiffFilesAreWrittenAndOtherFormatsRefused() throws {
        let source = try makeImage(properties: cameraProperties, type: .tiff, named: "scan.tif")
        let destination = directory.appendingPathComponent("modified.tif")
        try ImagePropertiesWriter.write(ImageFilePropertyChanges(title: "Scan"), from: source, to: destination)
        XCTAssertEqual(ImageFilePropertiesReader.read(from: destination)?.title, "Scan")

        let png = try makeImage(properties: [:], type: .png, named: "screen.png")
        XCTAssertThrowsError(try ImagePropertiesWriter.write(ImageFilePropertyChanges(title: "Screen"), from: png,
                                                            to: directory.appendingPathComponent("modified.png")))
    }


    // MARK: - Comparison
    private let piwigo = PiwigoImageProperties(title: "Sunset at Grenoble", author: "",
                                               comment: "View from the <b>Bastille</b><br>after the storm &amp; rain",
                                               dateCreated: "2024-06-12 20:03:41", tags: ["Alps", "2024", "Grenoble", "Sunset"],
                                               fileName: "IMG_4821.jpg")
    private let file = ImageFileProperties(title: "Coucher de soleil", author: "E. Lelièvre-Berna", caption: nil,
                                           keywords: ["alps", "2024", "sky", "storm"],
                                           dateTaken: ImageFileDateTime(year: 2024, month: 6, day: 12, hour: 18, minute: 3,
                                                                        second: 41, fraction: "27", offset: "+02:00"))
    private let existingTags = ["Alps", "2024", "Grenoble", "Sunset", "Bastille"]

    func testDefaultChoices() {
        let comparison = MetadataSyncComparison(file: file, piwigo: piwigo, existingTags: existingTags, canCreateTags: true)
        XCTAssertEqual(comparison.row(.title).defaultChoice, .piwigo)
        XCTAssertEqual(comparison.row(.author).defaultChoice, .file)
        XCTAssertEqual(comparison.row(.caption).defaultChoice, .piwigo)
        XCTAssertEqual(comparison.row(.caption).piwigoValue, "View from the Bastille\nafter the storm & rain")
        XCTAssertEqual(comparison.row(.dateTaken).defaultChoice, .piwigo)
        XCTAssertEqual(comparison.row(.tags).defaultChoice, .both)
        XCTAssertEqual(comparison.fileTags, ["Alps", "2024", "sky", "storm"])
        XCTAssertEqual(comparison.unknownKeywords, ["sky", "storm"])
        XCTAssertTrue(comparison.hasDifferences)
    }

    func testDefaultTitleIsNoTitle() {
        var piwigo = piwigo
        piwigo.title = "IMG_4821"
        let comparison = MetadataSyncComparison(file: ImageFileProperties(), piwigo: piwigo, existingTags: [], canCreateTags: true)
        XCTAssertNil(comparison.row(.title).piwigoValue)
        XCTAssertTrue(comparison.row(.title).isIdentical)
    }

    func testChangesOfTheDefaultChoices() {
        let comparison = MetadataSyncComparison(file: file, piwigo: piwigo, existingTags: existingTags, canCreateTags: true)
        let choices = Dictionary(uniqueKeysWithValues: comparison.rows.map { ($0.property, $0.defaultChoice) })

        let fileChanges = comparison.fileChanges(for: choices)
        XCTAssertEqual(fileChanges.title, "Sunset at Grenoble")
        XCTAssertNil(fileChanges.author)
        XCTAssertEqual(fileChanges.caption, "View from the Bastille\nafter the storm & rain")
        XCTAssertEqual(fileChanges.dateTaken?.piwigoText, "2024-06-12 20:03:41")
        XCTAssertEqual(fileChanges.keywords, ["Alps", "2024", "Grenoble", "Sunset", "sky", "storm"])

        let piwigoChanges = comparison.piwigoChanges(for: choices)
        XCTAssertNil(piwigoChanges.title)
        XCTAssertEqual(piwigoChanges.author, "E. Lelièvre-Berna")
        XCTAssertNil(piwigoChanges.dateCreated)
        XCTAssertEqual(piwigoChanges.tags, ["Alps", "2024", "Grenoble", "Sunset", "sky", "storm"])
        XCTAssertEqual(piwigoChanges.tagsToCreate, ["sky", "storm"])
    }

    func testFileWithoutDateRemovesTheDateOfPiwigo() {
        var file = file
        file.dateTaken = nil
        let comparison = MetadataSyncComparison(file: file, piwigo: piwigo, existingTags: existingTags, canCreateTags: true)
        XCTAssertFalse(comparison.row(.dateTaken).isIdentical)
        XCTAssertEqual(comparison.row(.dateTaken).defaultChoice, .piwigo)
        // Keeping the empty date of the file: Piwigo's is removed, the file is not changed
        let choices: [MetadataSyncComparison.Property: MetadataSyncComparison.Choice] = [.dateTaken: .file]
        XCTAssertEqual(comparison.piwigoChanges(for: choices).dateCreated, "")
        XCTAssertNil(comparison.fileChanges(for: choices).dateTaken)
    }

    func testKeywordsWhichCannotBeCreatedStayInTheFile() {
        let comparison = MetadataSyncComparison(file: file, piwigo: piwigo, existingTags: existingTags, canCreateTags: false)
        XCTAssertEqual(comparison.lockedKeywords, ["sky", "storm"])
        let choices: [MetadataSyncComparison.Property: MetadataSyncComparison.Choice] = [.tags: .both]
        XCTAssertEqual(comparison.fileChanges(for: choices).keywords, ["Alps", "2024", "Grenoble", "Sunset", "sky", "storm"])
        XCTAssertNil(comparison.piwigoChanges(for: choices).tags)
        XCTAssertTrue(comparison.removesLockedKeywords(with: .piwigo))
        XCTAssertFalse(comparison.removesLockedKeywords(with: .both))

        // Only locked keywords differ: nothing to do
        var piwigo = piwigo
        piwigo.tags = ["Alps", "2024"]
        let onlyLocked = MetadataSyncComparison(file: file, piwigo: piwigo, existingTags: existingTags, canCreateTags: false)
        XCTAssertTrue(onlyLocked.row(.tags).isIdentical)
    }

    func testBatchRules() {
        let comparison = MetadataSyncComparison(file: file, piwigo: piwigo, existingTags: existingTags, canCreateTags: true)
        XCTAssertEqual(comparison.choice(for: .author, applying: .fillEmpty), .file)
        XCTAssertEqual(comparison.choice(for: .caption, applying: .fillEmpty), .piwigo)
        XCTAssertEqual(comparison.choice(for: .title, applying: .fillEmpty), .skip)
        XCTAssertEqual(comparison.choice(for: .title, applying: .file), .file)
        XCTAssertEqual(comparison.choice(for: .tags, applying: .both), .both)
        XCTAssertEqual(comparison.choice(for: .title, applying: .both), .skip)
    }


    // MARK: - Location
    private let grenoble = ImageLocation(latitude: 45.198765, longitude: 5.725432)!
    private let santiago = ImageLocation(latitude: -33.8688, longitude: -70.6693)!

    private func comparison(fileLocation: ImageLocation?, piwigoLocation: ImageLocation?) -> MetadataSyncComparison {
        var file = file, piwigo = piwigo
        file.location = fileLocation
        piwigo.location = piwigoLocation
        return MetadataSyncComparison(file: file, piwigo: piwigo, existingTags: existingTags, canCreateTags: true,
                                      comparesLocation: true)
    }

    func testLocationIsKnownWithTwoValidCoordinates() {
        XCTAssertNil(ImageLocation(latitude: 0, longitude: 0))
        XCTAssertNil(ImageLocation(latitude: nil, longitude: 5))
        XCTAssertNil(ImageLocation(latitude: 91, longitude: 5))
        XCTAssertNotNil(ImageLocation(latitude: 0, longitude: 5))
        XCTAssertTrue(ImageLocation(latitude: 1, longitude: 180)!.isSame(as: ImageLocation(latitude: 1, longitude: -180)!))
        XCTAssertFalse(grenoble.isSame(as: santiago))
    }

    func testLocationIsComparedOnlyIfTheServerCanChangeIt() {
        var file = file
        file.location = grenoble
        let comparison = MetadataSyncComparison(file: file, piwigo: piwigo, existingTags: existingTags, canCreateTags: true)
        XCTAssertFalse(comparison.rows.contains(where: { $0.property == .location }))
        XCTAssertNil(comparison.piwigoChanges(for: [.location: .file]).location)
    }

    func testDefaultChoicesOfTheLocation() {
        XCTAssertEqual(comparison(fileLocation: grenoble, piwigoLocation: santiago).row(.location).defaultChoice, .piwigo)
        XCTAssertEqual(comparison(fileLocation: nil, piwigoLocation: santiago).row(.location).defaultChoice, .piwigo)
        // Removed from Piwigo on purpose?
        let removed = comparison(fileLocation: grenoble, piwigoLocation: nil).row(.location)
        XCTAssertFalse(removed.isIdentical)
        XCTAssertEqual(removed.defaultChoice, .skip)
        // Same place within 0.00001°, another one beyond
        let close = ImageLocation(latitude: 45.198775, longitude: 5.725422)
        XCTAssertTrue(comparison(fileLocation: close, piwigoLocation: grenoble).row(.location).isIdentical)
        let shifted = ImageLocation(latitude: 45.198776, longitude: 5.725432)
        XCTAssertFalse(comparison(fileLocation: shifted, piwigoLocation: grenoble).row(.location).isIdentical)
        // The value of a file and the same value rounded to 6 decimals by the server
        let precise = ImageLocation(latitude: 45.12345499, longitude: -5.72543499)
        let stored = ImageLocation(latitude: 45.123455, longitude: -5.725435)
        XCTAssertTrue(comparison(fileLocation: precise, piwigoLocation: stored).row(.location).isIdentical)
        // The change of the last decimal is still a change for the server
        XCTAssertFalse(grenoble.isSame(as: ImageLocation(latitude: 45.198766, longitude: 5.725432)!))
        // Both sides of the 180th meridian
        XCTAssertTrue(comparison(fileLocation: ImageLocation(latitude: 1, longitude: 180),
                                 piwigoLocation: ImageLocation(latitude: 1, longitude: -179.999999)).row(.location).isIdentical)
        XCTAssertTrue(comparison(fileLocation: nil, piwigoLocation: nil).row(.location).isIdentical)
    }

    func testChangesOfTheLocation() {
        let both = comparison(fileLocation: grenoble, piwigoLocation: santiago)
        XCTAssertEqual(both.piwigoChanges(for: [.location: .file]).location, .set(grenoble))
        XCTAssertNil(both.fileChanges(for: [.location: .file]).location)
        XCTAssertEqual(both.fileChanges(for: [.location: .piwigo]).location, .set(santiago))
        XCTAssertNil(both.piwigoChanges(for: [.location: .piwigo]).location)
        XCTAssertEqual(comparison(fileLocation: nil, piwigoLocation: santiago).piwigoChanges(for: [.location: .file]).location, .remove)
        XCTAssertEqual(comparison(fileLocation: grenoble, piwigoLocation: nil).fileChanges(for: [.location: .piwigo]).location, .remove)
        XCTAssertFalse(both.fileChanges(for: [.location: .piwigo]).isEmpty)
    }

    /// ImageIO shifts the coordinates slightly: no difference must remain once the location is written in the file
    func testLocationWrittenInAFileIsIdentical() throws {
        for (type, name) in [(UTType.jpeg, "photo.jpg"), (.heic, "photo.heic"), (.tiff, "photo.tif")] {
            let source = try makeImage(properties: cameraProperties, type: type, named: name)
            for (index, location) in [grenoble, santiago, ImageLocation(latitude: 45.123455, longitude: -5.725435)!,
                                      ImageLocation(latitude: -0.000015, longitude: 179.999995)!].enumerated() {
                let written = directory.appendingPathComponent("written-\(index)-" + name)
                try ImagePropertiesWriter.write(ImageFilePropertyChanges(location: .set(location)), from: source, to: written)
                let read = try XCTUnwrap(ImageFilePropertiesReader.read(from: written))
                XCTAssertTrue(comparison(fileLocation: read.location, piwigoLocation: location).row(.location).isIdentical,
                              "\(name): \(location) read as \(String(describing: read.location))")
            }
        }
    }

    func testLocationIsWrittenThenRemoved() throws {
        for (type, name) in [(UTType.jpeg, "photo.jpg"), (.heic, "photo.heic"), (.tiff, "photo.tif")] {
            var camera = cameraProperties
            camera[kCGImagePropertyGPSDictionary as String] = [
                kCGImagePropertyGPSLatitude as String: 52.0001, kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 4.354, kCGImagePropertyGPSLongitudeRef as String: "E",
                kCGImagePropertyGPSAltitude as String: 12.5, kCGImagePropertyGPSAltitudeRef as String: 0,
                kCGImagePropertyGPSDateStamp as String: "2024:06:12", kCGImagePropertyGPSImgDirection as String: 45.0]
            let source = try makeImage(properties: camera, type: type, named: name)
            let moved = directory.appendingPathComponent("moved-" + name)
            try ImagePropertiesWriter.write(ImageFilePropertyChanges(title: "Moved", location: .set(santiago)), from: source, to: moved)
            let read = try XCTUnwrap(ImageFilePropertiesReader.read(from: moved))
            XCTAssertEqual(read.title, "Moved", name)
            XCTAssertTrue(try XCTUnwrap(read.location).isSame(as: santiago), name)

            // All the GPS tags are removed, the other metadata are kept
            let cleaned = directory.appendingPathComponent("cleaned-" + name)
            try ImagePropertiesWriter.write(ImageFilePropertyChanges(author: "Eddy", location: .remove), from: moved, to: cleaned)
            let result = try XCTUnwrap(ImageFilePropertiesReader.read(from: cleaned))
            XCTAssertNil(result.location, name)
            /// ImageIO keeps the direction in TIFF files
            if type != .tiff {
                XCTAssertTrue(dictionary(kCGImagePropertyGPSDictionary, of: cleaned).isEmpty, name)
                let metadata = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(CGImageSourceCreateWithURL(cleaned as CFURL, nil)!, 0, nil))
                let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? []
                XCTAssertFalse(tags.contains { (CGImageMetadataTagCopyName($0) as String?)?.hasPrefix("GPS") ?? false }, name)
            }
            XCTAssertEqual(result.title, "Moved", name)
            XCTAssertEqual(result.author, "Eddy", name)
            XCTAssertEqual(result.keywords, read.keywords, name)
            XCTAssertEqual(result.dateTaken, read.dateTaken, name)
        }
    }

    func testChangingTheAuthorOfATiffKeepsTheOtherProperties() throws {
        let source = try makeImage(properties: cameraProperties, type: .tiff, named: "scan.tif")
        let destination = directory.appendingPathComponent("modified.tif")
        let before = try XCTUnwrap(ImageFilePropertiesReader.read(from: source))
        try ImagePropertiesWriter.write(ImageFilePropertyChanges(author: "Eddy", caption: "Storm"), from: source, to: destination)
        let after = try XCTUnwrap(ImageFilePropertiesReader.read(from: destination))
        XCTAssertEqual(after.author, "Eddy")
        XCTAssertEqual(after.caption, "Storm")
        let tiff = dictionary(kCGImagePropertyTIFFDictionary, of: destination)
        XCTAssertEqual(tiff[kCGImagePropertyTIFFArtist as String] as? String, "Eddy")
        XCTAssertEqual(tiff[kCGImagePropertyTIFFImageDescription as String] as? String, "Storm")
        XCTAssertEqual(after.title, before.title)
        XCTAssertEqual(after.keywords, before.keywords)
        /// ImageIO drops the offset from UTC, but keeps the local time
        XCTAssertEqual(after.dateTaken?.piwigoText, before.dateTaken?.piwigoText)
    }
}
