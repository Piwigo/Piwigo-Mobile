//
//  PendingUploadStatesTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import PwgKit
import XCTest
@testable import PwgCacheKit

/**
 Checks the states of the pending upload requests from which the progress
 of the continued background task is deduced.
 */
final class PendingUploadStatesTests: XCTestCase {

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

    func testStatesOfPendingUploadsOfCurrentAccount() throws {
        let context = container.newBackgroundContext()
        try context.performAndWait {
            let server = Self.insert("Server", into: context)
            server.setValue("https://example.test", forKey: "path")
            var uploads: [String : [pwgUploadState : NSManagedObject]] = [:]
            for username in ["user", "other"] {
                let user = Self.insert("User", into: context)
                user.setValue(username, forKey: "username")
                user.setValue(server, forKey: "server")
                for state in pwgUploadState.allCases {
                    let upload = Self.insert("Upload", into: context)
                    upload.setValue(state.rawValue, forKey: "requestState")
                    upload.setValue(Int64.zero, forKey: "imageId")
                    upload.setValue(user, forKey: "user")
                    uploads[username, default: [:]][state] = upload
                }
            }
            try context.save()
            
            // Only the pending requests of the current account are returned
            let expected = uploads["user"]!.filter({ [.finished, .moderated].contains($0.key) == false })
            var states = UploadProvider().getStatesOfPendingUploads(inContext: context)
            XCTAssertEqual(states.count, expected.count)
            for (state, upload) in expected {
                XCTAssertEqual(states[upload.objectID], state)
            }
            
            // A saved change of state is visible at once in the same context
            let upload = uploads["user"]![.uploading]!
            upload.setValue(pwgUploadState.finished.rawValue, forKey: "requestState")
            try context.save()
            states = UploadProvider().getStatesOfPendingUploads(inContext: context)
            XCTAssertNil(states[upload.objectID])
            XCTAssertEqual(states.count, expected.count - 1)
        }
    }
}
