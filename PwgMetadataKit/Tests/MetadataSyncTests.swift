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
}
