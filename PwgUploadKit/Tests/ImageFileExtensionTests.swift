//
//  ImageFileExtensionTests.swift
//  PwgUploadKitTests
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import PwgUploadKit

@Suite("Extension of image files")
struct ImageFileExtensionTests {
    
    /// Returns the name adopted for a file containing an image of the given type.
    /// The file has no extension, as those prepared by the upload manager.
    private func correctedName(_ fileName: String, content type: UTType) throws -> String {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-original")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let context = try #require(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(fileURL as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return ImageFileExtension.correctedName(fileName, forFileAt: fileURL)
    }
    
    @Test("Corrects the extension of photos stored in another format", arguments: [
        ("IMG_0001.PNG", UTType.jpeg, "IMG_0001.JPEG"),
        ("photo.png", .jpeg, "photo.jpeg"),
        ("photo.v2.heic", .jpeg, "photo.v2.jpeg"),
        ("IMG_0002.DNG", .jpeg, "IMG_0002.JPEG"),
        ("photo.jpg", .png, "photo.png"),
        ("IMG_0003.JPG", .heic, "IMG_0003.HEIC")
    ])
    func wrongExtension(name: String, content: UTType, expected: String) throws {
        #expect(try correctedName(name, content: content) == expected)
    }
    
    @Test("Keeps names whose extension is right", arguments: [
        ("IMG_0001.JPG", UTType.jpeg), ("photo.jpeg", .jpeg), ("photo.jpe", .jpeg), ("photo.PNG", .png),
        ("photo.heic", .heic), ("photo.heif", .heic), ("image.gif", .gif), ("scan.tif", .tiff)
    ])
    func rightExtension(name: String, content: UTType) throws {
        #expect(try correctedName(name, content: content) == name)
    }
    
    @Test("Keeps names when the content does not tell the format", arguments: [
        ("IMG_0001.DNG", UTType.tiff), ("IMG_0001.CR2", .tiff), ("stereo.mpo", .jpeg), ("no extension", .jpeg)
    ])
    func ambiguousContent(name: String, content: UTType) throws {
        #expect(try correctedName(name, content: content) == name)
    }
    
    @Test("Keeps the names of files which are not images")
    func notAnImage() throws {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try Data("%PDF-1.4".utf8).write(to: fileURL)
        #expect(ImageFileExtension.correctedName("document.pdf", forFileAt: fileURL) == "document.pdf")
        #expect(ImageFileExtension.correctedName("movie.MOV", forFileAt: fileURL) == "movie.MOV")
    }
}
