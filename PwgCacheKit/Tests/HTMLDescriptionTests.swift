//
//  HTMLDescriptionTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 31/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import PwgKit
import UIKit
import XCTest
@testable import PwgCacheKit

/**
 Checks the detection of HTML descriptions, and that they are converted on the main thread
 after having been imported in the background.
 */
final class HTMLDescriptionTests: XCTestCase {

    // MARK: - Plain Texts
    func testLineBreaksOfPlainTextsAreKept() {
        for (text, expected) in [("A\r\nB", "A\nB"), ("A\nB", "A\nB"), ("A\rB", "A\nB"),
                                 ("A\r\n\r\nB", "A\n\nB"), ("A\n\nB", "A\n\nB"),
                                 ("\r\n A \r\n B \r\n", "A\nB"), ("\r\n", "")] {
            XCTAssertEqual(text.attributedPlain.string, expected, text.debugDescription)
        }
    }

    // MARK: - Detection
    func testFragmentsAndDocumentsAreDetected() {
        for html in ["<p>Hi</p>", "<div class=\"x\">a</div>", "line one<br />\nline two", "<br/>x", "<STRONG>x</STRONG>",
                     "See <a href='https://piwigo.org' target=_blank>site</a>", "<h2>Title</h2>", "<img src=\"a.jpg\" />",
                     "<!DOCTYPE html><html><body>x</body></html>", "<html>x</html>", "Text <html>x</html>"] {
            XCTAssertTrue(html.containsHTML, html)
        }
    }

    func testPlainTextsAreNotTakenForHTML() {
        for text in ["", "Great view!", "a < b and c > d", "I <3 you", "<pierre@example.org>", "<https://piwigo.org>",
                     "temp <p5 and >p95", "<placeholder>", "x<b && c>d", "if a <b then c> d"] {
            XCTAssertFalse(text.containsHTML, text)
        }
    }

    func testOnlyCompleteDocumentsAreDocuments() {
        XCTAssertTrue("<!DOCTYPE html><html></html>".isHTMLDocument)
        XCTAssertFalse("<p>Hi</p>".isHTMLDocument)
    }

    // MARK: - Remote Resources
    func testRemoteResourcesAreRemoved() {
        XCTAssertEqual("<p>a <img src=\"https://e.test/a.jpg\"> b</p>".withoutRemoteResources, "<p>a  b</p>")
        XCTAssertEqual("<link rel=\"stylesheet\" href=\"https://e.test/a.css\"><b>x</b>".withoutRemoteResources, "<b>x</b>")
        for html in ["<p style=\"color:red;background:url('https://e.test/a.jpg')\">a</p>",
                     "<style>@import 'https://e.test/a.css'; p { color: red }</style><p>a</p>",
                     "<table background=\"https://e.test/a.jpg\"><tr><td>a</td></tr></table>"] {
            XCTAssertFalse(html.withoutRemoteResources.contains("e.test"), html)
        }
    }

    func testLinksTextsAndEmbeddedImagesAreKept() {
        for html in ["<a href=\"https://e.test/\">site</a>", "<p>url(https://e.test) in a text</p>",
                     "<img src=\"data:image/png;base64,AAAA\">", "<p style=\"color: red\">a</p>"] {
            XCTAssertEqual(html.withoutRemoteResources, html)
        }
    }

    // MARK: - Conversion
    @MainActor
    func testFragmentsAreConverted() {
        XCTAssertEqual("Été <b>à Grenoble</b><br />2ᵉ ligne".attributedHTML.string.replacingOccurrences(of: "\u{2028}", with: "\n"),
                       "Été à Grenoble\n2ᵉ ligne")
        XCTAssertEqual("Great view!".attributedHTML.length, 0)

        let bold = "<b>x</b>".attributedHTML
        let font = bold.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.traitBold) ?? false)
    }

    /// Example of https://github.com/Piwigo/Piwigo-Mobile/issues/682
    @MainActor
    func testTagsOfRichTextEditorAreRendered() {
        let html = "<p>Example <strong>text</strong><br>with a <a href=\"https://piwigo.org/\">link</a></p>".attributedHTML
        XCTAssertEqual(html.string.components(separatedBy: CharacterSet.newlines).joined(separator: "|"),
                       "Example text|with a link")
        let text = html.string as NSString
        let font = html.attribute(.font, at: text.range(of: "text").location, effectiveRange: nil) as? UIFont
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.traitBold) ?? false)
        XCTAssertEqual(html.attribute(.link, at: text.range(of: "link").location, effectiveRange: nil) as? URL,
                       URL(string: "https://piwigo.org/"))
    }

    func testTagsAreRemoved() {
        XCTAssertEqual("<p>Example <strong>text</strong></p>".withoutHTMLTags.split(separator: " "), ["Example", "text"])
        XCTAssertEqual("<img src='https://e.test/a.jpg'>".withoutHTMLTags, "")
    }

    @MainActor
    func testImportedDescriptionIsConvertedOnceThenResetWhenModified() async throws {
        // Store
        let model = NSManagedObjectModel.managedObjectModel(forVersion: .current)
        let storeURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString).sqlite")
        let container = NSPersistentContainer(name: "DataModel", managedObjectModel: model)
        let storeDescription = NSPersistentStoreDescription(url: storeURL)
        storeDescription.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [storeDescription]
        var loadError: (any Error)?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
            }
        }
        let mainContext = container.viewContext
        mainContext.automaticallyMergesChangesFromParent = true

        // Import in the background, as AlbumProvider does
        func importAlbum(comment: String) async throws {
            let json = "{\"id\":10,\"name\":\"Album\",\"comment\":\"\(comment)\",\"status\":\"public\"}"
            let context = container.newBackgroundContext()
            try await context.perform {
                let albumData = try JSONDecoder().decode(CategoryGetInfo.self, from: Data(json.utf8))
                let request = Album.fetchRequest()
                request.predicate = NSPredicate(format: "pwgID == 10")
                let album = try context.fetch(request).first ?? Album(context: context)
                try album.update(with: albumData, userURIstr: "")
                try context.save()
            }
        }
        func cachedAlbum() throws -> Album {
            let album = try XCTUnwrap(try mainContext.fetch(Album.fetchRequest()).first)
            mainContext.refresh(album, mergeChanges: false)
            return album
        }
        func convert(_ album: Album) async {
            await withCheckedContinuation { continuation in
                HTMLDescriptionConverter.shared.convertDescription(of: album) { continuation.resume() }
            }
        }

        // The import does not convert the description
        try await importAlbum(comment: "<p>First</p>")
        var album = try cachedAlbum()
        XCTAssertEqual(album.commentHTML.length, 0)
        XCTAssertTrue(HTMLDescriptionConverter.shared.isConversionNeeded(for: album))

        // Converted then stored
        await convert(album)
        try mainContext.save()
        album = try cachedAlbum()
        XCTAssertEqual(album.commentHTML.string, "First")
        XCTAssertFalse(HTMLDescriptionConverter.shared.isConversionNeeded(for: album))

        // Importing the same description keeps the HTML version
        try await importAlbum(comment: "<p>First</p>")
        album = try cachedAlbum()
        XCTAssertEqual(album.commentHTML.string, "First")

        // Importing another one resets it
        try await importAlbum(comment: "<p>Second</p>")
        album = try cachedAlbum()
        XCTAssertEqual(album.commentHTML.length, 0)
        XCTAssertTrue(HTMLDescriptionConverter.shared.isConversionNeeded(for: album))

        // A description without text is not converted again and again
        try await importAlbum(comment: "<img src='https://e.test/a.jpg'>")
        album = try cachedAlbum()
        await convert(album)
        XCTAssertFalse(HTMLDescriptionConverter.shared.isConversionNeeded(for: album))
    }
}
