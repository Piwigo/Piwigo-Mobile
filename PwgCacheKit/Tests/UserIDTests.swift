//
//  UserIDTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 24/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import PwgKit
import XCTest
@testable import PwgCacheKit

/**
 Checks that the Piwigo ID of a non-admin user, deduced from the images he/she uploads,
 is stored in cache and survives the login sequence and the session checks which ignore it.
 */
final class UserIDTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var storeURL: URL!
    private var savedServerPath = "", savedUsername = ""
    private let provider = UserProvider()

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

    /// Properties built from scratch by the login sequence, i.e. with an unknown ID
    private func loginProperties(pwgID: Int16 = 0) -> UserProperties {
        var userData = UserProperties(withStatus: .normal)
        userData.login = "user"
        userData.username = "user"
        userData.pwgID = pwgID
        return userData
    }

    /// Reads the properties with a new context, i.e. from the store
    private func storedProperties() throws -> UserProperties {
        return try provider.getPropertiesOfCurrentUser(inContext: container.newBackgroundContext())
    }

    func testUploadStoresUnknownID() throws {
        let context = container.newBackgroundContext()
        try provider.createOrUpdateAccount(withProperties: loginProperties(), inContext: context)
        let user = try storedProperties()
        XCTAssertEqual(user.pwgID, 0)

        try provider.updateID(5, ofUserWithURIstr: user.URIstr, inContext: context)
        XCTAssertEqual(try storedProperties().pwgID, 5)
    }

    func testLoginKeepsKnownID() throws {
        let context = container.newBackgroundContext()
        try provider.createOrUpdateAccount(withProperties: loginProperties(), inContext: context)
        try provider.updateID(5, ofUserWithURIstr: storedProperties().URIstr, inContext: context)

        try provider.createOrUpdateAccount(withProperties: loginProperties(), inContext: context)
        XCTAssertEqual(try storedProperties().pwgID, 5)
    }

    func testSessionCheckStartedBeforeUploadKeepsKnownID() throws {
        let context = container.newBackgroundContext()
        try provider.createOrUpdateAccount(withProperties: loginProperties(), inContext: context)
        let snapshot = try storedProperties()
        try provider.updateID(5, ofUserWithURIstr: snapshot.URIstr, inContext: context)

        try provider.updateUser(withProperties: snapshot, inContext: container.newBackgroundContext())
        XCTAssertEqual(try storedProperties().pwgID, 5)
    }

    func testLoginAdoptsIDReturnedByServer() throws {
        let context = container.newBackgroundContext()
        try provider.createOrUpdateAccount(withProperties: loginProperties(pwgID: 5), inContext: context)
        try provider.createOrUpdateAccount(withProperties: loginProperties(pwgID: 7), inContext: context)
        XCTAssertEqual(try storedProperties().pwgID, 7)
    }
}
