//
//  AlbumRanksTests.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 02/01/2027.
//  © 2027 Pigolabs
//

import CoreData
import PwgKit
import XCTest
@testable import PwgCacheKit

/**
 Checks that the global ranks of cached sub-albums follow the ones of their parent albums,
 which a non-recursive fetch updates alone.
 */
final class AlbumRanksTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var savedServerPath = "", savedUsername = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedServerPath = ServerVars.shared.serverPath
        savedUsername = ServerVars.shared.username
        ServerVars.shared.serverPath = "https://example.test"

        let model = NSManagedObjectModel.managedObjectModel(forVersion: .current)
        container = NSPersistentContainer(name: "DataModel", managedObjectModel: model)
        let storeURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString).sqlite")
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
            for store in coordinator.persistentStores {
                let path = store.url?.path ?? ""
                try coordinator.remove(store)
                for suffix in ["", "-shm", "-wal"] {
                    try? FileManager.default.removeItem(atPath: path + suffix)
                }
            }
        }
        container = nil
        try super.tearDownWithError()
    }

    /// Adds the albums of an account to the cache, which becomes the current one
    private func insertAlbums(_ albums: [(id: Int32, parents: [Int32], rank: String)], ofUser username: String,
                              into context: NSManagedObjectContext) throws {
        ServerVars.shared.username = username
        var userData = UserProperties(withStatus: .normal)
        userData.login = username
        userData.username = username
        let provider = UserProvider()
        try provider.createOrUpdateAccount(withProperties: userData, inContext: context)
        let userURI = try provider.getPropertiesOfCurrentUser(inContext: context).URIstr
        try context.performAndWait {
            for (id, parents, rank) in albums {
                let album = Album(context: context)
                let data = CategoryGetInfo(withId: id, albumName: "\(id)",
                                           parentId: "\(parents.last ?? 0)",
                                           parentIds: (parents + [id]).map(String.init).joined(separator: ","))
                try album.update(with: data, userURIstr: userURI)
                album.globalRank = rank
            }
            try context.save()
        }
    }

    /// Returns the ranks of the albums of the current account, sorted as in the album lists
    private func sortedRanks(in context: NSManagedObjectContext) throws -> [String] {
        try context.performAndWait {
            let request = Album.fetchRequest()
            request.predicate = NSPredicate(format: "user.username == %@ AND pwgID > 0", ServerVars.shared.username)
            return try context.fetch(request)
                .sorted(by: { $0.globalRank.localizedStandardCompare($1.globalRank) == .orderedAscending })
                .map({ "\($0.pwgID):\($0.globalRank)" })
        }
    }

    private func updateRanks(inside albumIDs: [Int32], in context: NSManagedObjectContext) throws {
        try context.performAndWait {
            try AlbumProvider.updateRanks(ofAlbumsInside: albumIDs, inContext: context)
        }
    }

    /// Situation met on an iPad: three root albums were removed since the last recursive fetch
    func testSubAlbumsFollowTheirParents() throws {
        let context = container.newBackgroundContext()
        try insertAlbums([(26, [], "2"), (1111, [26], "5.1"),
                          (41, [], "3"), (51, [41], "6.1"), (52, [41], "6.2"), (46, [41], "6.10"),
                          (28, [], "4"), (38, [], "5")], ofUser: "user", into: context)
        try updateRanks(inside: [26, 41], in: context)
        XCTAssertEqual(try sortedRanks(in: context),
                       ["26:2", "1111:2.1", "41:3", "51:3.1", "52:3.2", "46:3.10", "28:4", "38:5"])
    }

    func testAllLevelsAreUpdated() throws {
        let context = container.newBackgroundContext()
        try insertAlbums([(3, [1, 2], "9.4.7"), (4, [1, 2, 3], "9.4.7.1"),
                          (1, [], "2"), (2, [1], "9.4")], ofUser: "user", into: context)
        try updateRanks(inside: [1], in: context)
        XCTAssertEqual(try sortedRanks(in: context), ["1:2", "2:2.4", "3:2.4.7", "4:2.4.7.1"])
    }

    func testOtherAlbumsAndAccountsAreNotChanged() throws {
        let context = container.newBackgroundContext()
        try insertAlbums([(1, [], "2"), (2, [1], "5.1")], ofUser: "other", into: context)
        try insertAlbums([(1, [], "2"), (2, [1], "5.1"),
                          (3, [], "3"), (4, [3], "6.1")], ofUser: "user", into: context)
        try updateRanks(inside: [1], in: context)
        XCTAssertEqual(try sortedRanks(in: context), ["1:2", "2:2.1", "3:3", "4:6.1"])
        ServerVars.shared.username = "other"
        XCTAssertEqual(try sortedRanks(in: context), ["1:2", "2:5.1"])
    }

    func testCorrectAndUnknownRanksAreKept() throws {
        let context = container.newBackgroundContext()
        try insertAlbums([(1, [], "2"), (2, [1], "2.1"), (3, [1], ""),
                          (4, [], ""), (5, [4], "7.1")], ofUser: "user", into: context)
        try updateRanks(inside: [1, 4], in: context)
        XCTAssertEqual(Set(try sortedRanks(in: context)), ["1:2", "2:2.1", "3:", "4:", "5:7.1"])
        XCTAssertFalse(context.performAndWait { context.hasChanges })
    }
}
