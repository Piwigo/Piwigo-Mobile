//
//  AlbumImportTests.swift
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
 Checks what remains in the cache after importing the albums returned by the server.
 */
final class AlbumImportTests: XCTestCase {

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

    /// Album at the root, or in the given one, as returned by the server
    private func serverAlbum(_ id: Int32, rank: String, parent: Int32? = nil, nbSubAlbums: Int = 0) throws -> CategoryGetInfo {
        var json: [String : Any] = ["id": id, "name": "\(id)", "comment": "", "status": "public",
                                    "global_rank": rank, "uppercats": parent == nil ? "\(id)" : "\(parent!),\(id)",
                                    "nb_images": 0, "total_nb_images": 0, "nb_categories": nbSubAlbums]
        if let parent { json["id_uppercat"] = "\(parent)" }
        return try JSONDecoder().decode(CategoryGetInfo.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func importAlbums(_ albums: [CategoryGetInfo], recursively: Bool) async throws {
        let container = self.container!
        _ = try await AlbumProvider().importAlbums(albums, recursively: recursively, inParent: 0,
                                                   makeContext: { container.newBackgroundContext() })
    }

    /// One album was deleted on the server, which returns the others in one or several batches of 256 albums
    private func checkDeletion(whenServerReturns count: Int32) async throws {
        let cached = (1...(count + 1)).map { (id: $0, parents: [Int32](), rank: "\($0)") }
        try insertAlbums(cached, ofUser: "user", into: container.newBackgroundContext())
        try await importAlbums((1...count).map { try serverAlbum($0, rank: "\($0)") }, recursively: true)
        XCTAssertEqual(try sortedRanks(in: container.newBackgroundContext()), (1...count).map { "\($0):\($0)" })
    }

    func testDeletesAlbumAfterPartialBatch() async throws {
        try await checkDeletion(whenServerReturns: 255)
    }

    func testDeletesAlbumAfterFullBatch() async throws {
        try await checkDeletion(whenServerReturns: 256)
    }

    func testDeletesAlbumAfterSeveralBatches() async throws {
        try await checkDeletion(whenServerReturns: 300)
    }

    func testDeletesAlbumAfterSeveralFullBatches() async throws {
        try await checkDeletion(whenServerReturns: 512)
    }

    func testDeletesLastAlbum() async throws {
        try insertAlbums([(1, [], "1")], ofUser: "user", into: container.newBackgroundContext())
        try await importAlbums([], recursively: true)
        XCTAssertEqual(try sortedRanks(in: container.newBackgroundContext()), [])
    }

    /// The first root album was deleted on the server: a fetch of the root album
    /// does not return the new rank of the sub-albums of the second one
    func testNonRecursiveImportUpdatesRanksOfSubAlbums() async throws {
        try insertAlbums([(1, [], "1"), (2, [], "2"), (3, [2], "2.1"), (4, [], "3")],
                         ofUser: "user", into: container.newBackgroundContext())
        try await importAlbums([serverAlbum(2, rank: "1", nbSubAlbums: 1), serverAlbum(4, rank: "2")], recursively: false)
        XCTAssertEqual(try sortedRanks(in: container.newBackgroundContext()), ["2:1", "3:1.1", "4:2"])
    }
}
