//
//  ImageDetailsImportTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 23/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import PwgKit
import XCTest
@testable import PwgCacheKit

/**
 Checks that importing the details returned by `pwg.images.getList` only modifies the requested
 properties: the title, dates and URLs of the images, which are not returned, must be kept.
 */
final class ImageDetailsImportTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var storeURL: URL!
    private var savedServerPath = "", savedUsername = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedServerPath = ServerVars.shared.serverPath
        savedUsername = ServerVars.shared.username
        ServerVars.shared.serverPath = "https://example.test"
        ServerVars.shared.username = "user"

        let model = NSManagedObjectModel.managedObjectModel(forVersion: .current)
        storeURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString).sqlite")
        container = NSPersistentContainer(name: "DataModel", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: storeURL)
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
    }

    override func tearDownWithError() throws {
        ServerVars.shared.serverPath = savedServerPath
        ServerVars.shared.username = savedUsername
        if let coordinator = container?.persistentStoreCoordinator {
            for store in coordinator.persistentStores { try coordinator.remove(store) }
        }
        for suffix in ["", "-shm", "-wal"] {
            try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
        }
        container = nil
        try super.tearDownWithError()
    }

    /// Inserts an object whose required attributes without default value get a placeholder
    private static func insert(_ entityName: String, into context: NSManagedObjectContext) -> NSManagedObject {
        /// Static, with the model of the context, so that the perform blocks calling it do not capture the test case
        let entity = context.persistentStoreCoordinator!.managedObjectModel.entitiesByName[entityName]!
        let object = NSManagedObject(entity: entity, insertInto: context)
        for (name, attribute) in entity.attributesByName
        where attribute.isOptional == false && attribute.defaultValue == nil {
            switch attribute.attributeType {
            case .stringAttributeType:
                object.setValue(UUID().uuidString, forKey: name)
            case .dateAttributeType:
                object.setValue(Date(timeIntervalSinceReferenceDate: 0), forKey: name)
            case .transformableAttributeType where attribute.attributeValueClassName == "NSAttributedString":
                object.setValue(NSAttributedString(string: name), forKey: name)
            default:
                break
            }
        }
        // The uuid is unique and has the same default value for all objects
        if entity.attributesByName["uuid"]?.attributeType == .stringAttributeType {
            object.setValue(UUID().uuidString, forKey: "uuid")
        } else if entity.attributesByName["uuid"]?.attributeType == .UUIDAttributeType {
            object.setValue(UUID(), forKey: "uuid")
        }
        return object
    }

    private static let details = #"""
    {"id":1,"comment_raw":"Raw","author":"Eddy","filesize":2,"rating_score":"4.50","latitude":"42.5","longitude":"0.5",
     "added_by":3,"level":8,"md5sum":"abc","categories":[{"id":10},{"id":11},{"id":99}],
     "tags":[{"id":7,"name":"mountain","url_name":"mountain","lastmodified":"2021-05-03 06:38:21"}]}
    """#

    /// The cache only stores the URLs of the server, see RelativeURLValueTransformer.
    /// Stores image 1 as pwg.categories.getImages would, in album 10 of the user who also owns album 11
    private func storeImage() throws {
        let context = container.newBackgroundContext()
        try context.performAndWait {
            let server = Self.insert("Server", into: context)
            server.setValue("https://example.test", forKey: "path")
            let user = Self.insert("User", into: context)
            user.setValue("user", forKey: "username")
            user.setValue(server, forKey: "server")
            let image = Self.insert("Image", into: context)
            image.setValue(Int64(1), forKey: "pwgID")
            image.setValue("Title", forKey: "titleStr")
            image.setValue("Comment", forKey: "commentStr")
            image.setValue("photo.jpg", forKey: "fileName")
            image.setValue(Int32(5), forKey: "visits")
            image.setValue(Date(timeIntervalSinceReferenceDate: 1000), forKey: "datePosted")
            image.setValue(Date(timeIntervalSinceReferenceDate: 2000), forKey: "dateCreated")
            image.setValue(NSURL(string: ServerVars.shared.service + "/picture.php?/1"), forKey: "pageUrl")
            image.setValue(Resolution(imageWidth: 400, imageHeight: 300, imageURL: NSURL(string: ServerVars.shared.service + "/upload/1.jpg")),
                           forKey: "fullRes")
            let sizes = Self.insert("Sizes", into: context)
            sizes.setValue(Resolution(imageWidth: 120, imageHeight: 120, imageURL: NSURL(string: ServerVars.shared.service + "/i/1-sq.jpg")),
                           forKey: "square")
            image.setValue(sizes, forKey: "sizes")
            image.setValue(server, forKey: "server")
            image.mutableSetValue(forKey: "users").add(user)
            for albumID in [Int32(10), 11] {
                let album = Self.insert("Album", into: context)
                album.setValue(albumID, forKey: "pwgID")
                album.setValue(user, forKey: "user")
                if albumID == 10 { image.mutableSetValue(forKey: "albums").add(album) }
            }
            try context.save()
        }
    }

    /// Imports the details and returns the number of images found in cache
    private func importDetails(_ json: String) throws -> Int {
        let imageData = try JSONDecoder().decode(ImageGetInfo.self, from: Data(json.utf8))
        let context = container.newBackgroundContext()
        return try context.performAndWait {
            let count = try ImageProvider.updateDetails([imageData], inContext: context)
            try context.save()
            return count
        }
    }

    /// Updates the stored image as the import of the images of an album does
    private func importImage(_ json: String) throws {
        let imageData = try JSONDecoder().decode(ImageGetInfo.self, from: Data(json.utf8))
        try importImage(imageData)
    }

    private func importImage(_ imageData: ImageGetInfo) throws {
        let context = container.newBackgroundContext()
        try context.performAndWait {
            let user = try UserProvider().getCurrentUser(inContext: context)
            _ = try TagProvider().importOneBatch(imageData.tags ?? [], tagIDs: Set<Int32>(), inContext: context)
            let request = ImageProvider().fetchRequestOfImage(inContext: context, withIds: [1])
            let image = try XCTUnwrap(try context.fetch(request).first)
            try image.update(with: imageData, sort: .albumDefault, rank: Int64.min, user: user, albums: [])
            try context.save()
        }
    }

    /// Checks the stored image with a fresh context
    private func checkImage(_ check: @Sendable (Image) throws -> Void) throws {
        let context = container.newBackgroundContext()
        try context.performAndWait {
            let images = try context.fetch(ImageProvider().fetchRequestOfImage(inContext: context, withIds: [1, 2]))
            XCTAssertEqual(images.count, 1)
            try check(try XCTUnwrap(images.first))
        }
    }

    func testDetailsAreStored() throws {
        try storeImage()
        XCTAssertEqual(try importDetails(Self.details), 1)
        try checkImage { image in
            XCTAssertEqual(image.commentRaw, "Raw")
            XCTAssertEqual(image.author, "Eddy")
            XCTAssertEqual(image.fileSize, 2048)
            XCTAssertGreaterThan(image.dateGetInfos, 0)
            XCTAssertEqual(image.ratingScore, 4.5)
            XCTAssertEqual(image.latitude, 42.5)
            XCTAssertEqual(image.longitude, 0.5)
            XCTAssertEqual(image.addedBy, 3)
            XCTAssertEqual(image.privacyLevel, 8)
            XCTAssertEqual(image.md5sum, "abc")
            XCTAssertEqual(image.tags?.map(\.pwgID), [7])
            /// Album 99 is not in cache
            XCTAssertEqual(Set((image.albums ?? []).map(\.pwgID)), [10, 11])
        }
    }

    func testOtherPropertiesAreKept() throws {
        try storeImage()
        _ = try importDetails(Self.details)
        try checkImage { image in
            XCTAssertEqual(image.titleStr, "Title")
            XCTAssertEqual(image.commentStr, "Comment")
            XCTAssertEqual(image.fileName, "photo.jpg")
            XCTAssertEqual(image.visits, 5)
            XCTAssertEqual(image.datePosted, 1000)
            XCTAssertEqual(image.dateCreated, 2000)
            XCTAssertEqual(image.pageUrl?.absoluteString, ServerVars.shared.service + "/picture.php?/1")
            XCTAssertEqual(image.fullRes?.url?.absoluteString, ServerVars.shared.service + "/upload/1.jpg")
            XCTAssertEqual(image.sizes.square?.url?.absoluteString, ServerVars.shared.service + "/i/1-sq.jpg")
        }
    }

    /// Piwigo 17.0.0RC1 returns neither the privacy level, the owner nor the checksum
    func testUnknownPropertiesAreKept() throws {
        try storeImage()
        _ = try importDetails(Self.details)
        _ = try importDetails(#"{"id":1,"filesize":3}"#)
        try checkImage { image in
            XCTAssertEqual(image.fileSize, 3072)
            XCTAssertEqual(image.privacyLevel, 8)
            XCTAssertEqual(image.addedBy, 3)
            XCTAssertEqual(image.md5sum, "abc")
            XCTAssertEqual(image.tags?.count, 1)
            XCTAssertEqual(image.albums?.count, 2)
        }
    }

    func testTagsAndLocationRemovedOnServer() throws {
        try storeImage()
        _ = try importDetails(Self.details)
        _ = try importDetails(#"{"id":1,"filesize":2,"tags":[],"latitude":null,"longitude":null}"#)
        try checkImage { image in
            XCTAssertEqual(image.tags?.isEmpty ?? true, true)
            XCTAssertEqual(image.latitude, 0)
            XCTAssertEqual(image.longitude, 0)
        }
    }

    func testImagesNotInCacheAreIgnored() throws {
        try storeImage()
        XCTAssertEqual(try importDetails(#"{"id":2,"filesize":2}"#), 0)
        try checkImage { XCTAssertEqual($0.pwgID, 1) }
    }

    /// pwg.categories.getImages returns neither the tags nor the raw description
    func testAlbumRefreshKeepsTagsAndRawDescription() throws {
        try storeImage()
        _ = try importDetails(Self.details)
        try importImage(#"{"id":1,"name":"New title","comment":"New","file":"photo.jpg"}"#)
        try checkImage { image in
            XCTAssertEqual(image.titleStr, "New title")
            XCTAssertEqual(image.commentStr, "New")
            XCTAssertEqual(image.commentRaw, "Raw")
            XCTAssertEqual(image.tags?.map(\.pwgID), [7])
        }
    }

    /// Since Piwigo 17, pwg.categories.getImages also returns the raw description, empty if there is none
    func testAlbumRefreshUpdatesRawDescription() throws {
        try storeImage()
        _ = try importDetails(Self.details)
        try importImage(#"{"id":1,"name":"Title","comment":"New","comment_raw":"New raw","file":"photo.jpg"}"#)
        try checkImage { XCTAssertEqual($0.commentRaw, "New raw") }
        try importImage(#"{"id":1,"name":"Title","comment":"","comment_raw":"","file":"photo.jpg"}"#)
        try checkImage { XCTAssertEqual($0.commentRaw, "") }
    }

    /// pwg.tags.getImages only returns the requested tags
    func testTagRefreshKeepsOtherTags() throws {
        try storeImage()
        _ = try importDetails(Self.details)
        try importImage(#"{"id":1,"name":"Title","file":"photo.jpg","tags":[{"id":8,"name":"lake","url_name":"lake"}]}"#)
        try checkImage { image in
            XCTAssertEqual(Set((image.tags ?? []).map(\.pwgID)), [7, 8])
        }
    }

    /// pwg.images.getInfo returns all properties: what is missing was removed on the server
    func testTagsAndRawDescriptionRemovedOnServer() throws {
        try storeImage()
        _ = try importDetails(Self.details)
        var imageData = try JSONDecoder().decode(ImageGetInfo.self, from: Data(#"""
            {"id":1,"name":"Title","file":"photo.jpg","filesize":2,"comment_raw":null,"tags":[]}
            """#.utf8))
        imageData.fixingUnknowns()
        try importImage(imageData)
        try checkImage { image in
            XCTAssertEqual(image.commentRaw, "")
            XCTAssertEqual(image.tags?.isEmpty ?? true, true)
        }
    }

    /// Details which were just fetched are refreshed when the maximum age is null, e.g. for testing the background task
    func testFetchedDetailsBecomeOutdated() throws {
        try storeImage()
        _ = try importDetails(Self.details)
        let provider = ImageProvider(), context = container.newBackgroundContext()
        let now = provider.getIDsOfImagesMissingDetails(refreshingDetailsOlderThan: 0, limit: 10, inContext: context)
        XCTAssertEqual(now.unknown, [])
        XCTAssertEqual(now.outdated, [1])
        let later = provider.getIDsOfImagesMissingDetails(refreshingDetailsOlderThan: 3600, limit: 10, inContext: context)
        XCTAssertEqual(later.outdated, [])
    }
}
