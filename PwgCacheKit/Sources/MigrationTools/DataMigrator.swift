//
//  DataMigrator.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 28/06/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import os
import Foundation
import CoreData
import PwgKit

// MARK: - Core Data Migrator
/// See: https://williamboles.com/progressive-core-data-migration/
/**
 Responsible for handling Core Data model migrations.
 
 The default Core Data model migration approach is to go from earlier version to all possible future versions.
 
 So, if we have 4 model versions (1, 2, 3, 4), you would need to create the following mappings 1 to 4, 2 to 4 and 3 to 4.
 Then when we create model version 5, we would create mappings 1 to 5, 2 to 5, 3 to 5 and 4 to 5. You can see that for each
 new version we must create new mappings from all previous versions to the current version. This does not scale well, in the
 above example 4 new mappings have been created. For each new version you must add n-1 new mappings.
 
 Instead the solution below uses an iterative approach where we migrate mutliple times through a chain of model versions.
 
 So, if we have 4 model versions (1, 2, 3, 4), you would need to create the following mappings 1 to 2, 2 to 3 and 3 to 4.
 Then when we create model version 5, we only need to create one additional mapping 4 to 5. This greatly reduces the work
 required when adding a new version.
 */
public final class DataMigrator: NSObject, Sendable {
    
    // SQL database filename
    enum storeExtension: String, CaseIterable {
        case sqlite = "sqlite"
        case sqliteShm = "sqlite-shm"
        case sqliteWAL = "sqlite-wal"
    }
    
    let SQLfileName = "DataModel" + ".\(storeExtension.sqlite.rawValue)"
    
    // Logs migration activity
    /// sudo log collect --device --start '2023-04-07 15:00:00' --output piwigo.logarchive
    static let logger = PwgLogger(subsystem: "org.piwigo.cacheKit", category: String(describing: DataMigrator.self))
    
    // MARK: - Migration Required?
    public func requiresMigration() -> Bool {
        // URL of the store in the App Group directory
        let storeURL = DataDirectories.appGroupDirectory
            .appendingPathComponent(SQLfileName)
        
        // Move the very old store to the new folder if needed
        var oldStoreURL = DataDirectories.appDocumentsDirectory
            .appendingPathComponent(SQLfileName)
        if requiresMigration(at: oldStoreURL, toVersion: DataMigrationVersion.current) {
            return true
        }
        
        // Move the old store to the new folder if needed
        oldStoreURL = DataDirectories.appSupportDirectory
            .appendingPathComponent(SQLfileName)
        if requiresMigration(at: oldStoreURL, toVersion: DataMigrationVersion.current) {
            return true
        }
        
        // Migrate store to new data model if needed
        if requiresMigration(at: storeURL, toVersion: DataMigrationVersion.current) {
            return true
        }
        
        // Derive the uuid of the images if needed
        if requiresImageIdentityMigration(at: storeURL) {
            return true
        }
        
        // No migration required
        return false
    }
    
    /// The images of a store created before v4.5 have a random uuid
    private func requiresImageIdentityMigration(at storeURL: URL) -> Bool {
        guard CacheVars.shared.didDeriveImageUUIDs == false
        else { return false }

        // A store created by this version gives images their derived uuid from the start
        guard FileManager.default.fileExists(atPath: storeURL.path)
        else {
            CacheVars.shared.didDeriveImageUUIDs = true
            return false
        }
        return true
    }
    
    private func requiresMigration(at storeURL: URL, toVersion version: DataMigrationVersion) -> Bool {
        guard let metadata = NSPersistentStoreCoordinator.metadata(at: storeURL)
        else { return false }
        
        // A store which matches no shipped model cannot be opened: it has to go through
        // the migration, which sets it aside, rather than reach DataController and trap.
        if DataMigrationVersion.shippedVersionForStoreMetadata(metadata) == nil,
           DataMigrationVersion.compatibleVersionForStoreMetadata(metadata) == version {
            return true
        }
        
        return (DataMigrationVersion.compatibleVersionForStoreMetadata(metadata) != version)
    }
    
    
    // MARK: - Perform Migration
    public func migrateStore() throws {
        // Migrate the store to the current data model if needed
        try migrateModelIfNeeded()

        // Derive the uuid of the images if needed
        try migrateImageIdentitiesIfNeeded()
        
        // The backup is not needed anymore
        deleteUnusedBackup()
    }
    
    private func migrateImageIdentitiesIfNeeded() throws {
        guard CacheVars.shared.didDeriveImageUUIDs == false
        else { return }
        
        let startTime = CFAbsoluteTimeGetCurrent()
        DataMigrator.logger.notice("Migration of image identities started…")
        updateProgressBar(0)
        do {
            let migration = ImageIdentityMigration {
                DataController.shared.newTaskContext(autoMergingChanges: false)
            }
            /// Retrieved beforehand because the progress is reported from the queue of the Core Data context
            let operation = OperationQueue.current?.operations.first
            try migration.run { progress in
                self.updateProgressBar(progress)
                
                // Stop migration?
                if operation?.isCancelled ?? false { throw DataMigrationError.timeout }
            }
            
            // Never run it again
            CacheVars.shared.didDeriveImageUUIDs = true
            updateProgressBar(1)
            let duration = String(format: "%.3f", CFAbsoluteTimeGetCurrent() - startTime)
            DataMigrator.logger.notice("Migration of image identities completed in \(duration) s")
        }
        catch {
            let duration = String(format: "%.3f", CFAbsoluteTimeGetCurrent() - startTime)
            DataMigrator.logger.notice("Migration of image identities failed after \(duration) s: \(error.localizedDescription)")
            throw error
        }
    }
    
    private func migrateModelIfNeeded() throws {
        // Initialise time counter
        let timeCounter = CFAbsoluteTimeGetCurrent()
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 3
        formatter.minimumFractionDigits = 3
        formatter.roundingMode = .halfUp
        DataMigrator.logger.notice("Migration started…")
        
        // URL of the store in the App Group directory
        let storeURL = DataDirectories.appGroupDirectory
            .appendingPathComponent(SQLfileName)
        
        // Move the very old store to the new folder if needed
        var oldStoreURL = DataDirectories.appDocumentsDirectory
            .appendingPathComponent(SQLfileName)
        if requiresMigration(at: oldStoreURL, toVersion: DataMigrationVersion.current) {
            // Perform the migration (version after version)
            do {
                try migrateStore(at: oldStoreURL,
                                 toVersion: DataMigrationVersion.current, at: storeURL)
                // Progress bar
                updateProgressBar(1)

                // Log time needed to perform the migration
                let duration = CFAbsoluteTimeGetCurrent() - timeCounter
                let durationString = formatter.string(from: NSNumber(value: duration)) ?? "?"
                DataMigrator.logger.notice("Migration completed in \(durationString) s")
                return
            } catch {
                let duration = CFAbsoluteTimeGetCurrent() - timeCounter
                let durationString = formatter.string(from: NSNumber(value: duration)) ?? "?"
                DataMigrator.logger.notice("Migration failed after \(durationString) s")
                throw error
            }
        }
        
        // Move the old store to the new folder if needed
        oldStoreURL = DataDirectories.appSupportDirectory
            .appendingPathComponent(SQLfileName)
        if requiresMigration(at: oldStoreURL, toVersion: DataMigrationVersion.current) {
            // Perform the migration (version after version)
            do {
                try migrateStore(at: oldStoreURL,
                                 toVersion: DataMigrationVersion.current, at: storeURL)
                
                // Move Upload folder to container if needed
                self.moveFilesToUpload()
                
                // Progress bar
                updateProgressBar(1)

                // Log time needed to perform the migration
                let duration = CFAbsoluteTimeGetCurrent() - timeCounter
                let durationString = formatter.string(from: NSNumber(value: duration)) ?? "?"
                DataMigrator.logger.notice("Migration completed in \(durationString) s")
                return
            } catch {
                let duration = CFAbsoluteTimeGetCurrent() - timeCounter
                let durationString = formatter.string(from: NSNumber(value: duration)) ?? "?"
                DataMigrator.logger.notice("Migration failed after \(durationString) s")
                throw error
            }
        }
        
        // Migrate store to new data model if needed
        if requiresMigration(at: storeURL, toVersion: DataMigrationVersion.current) {
            // Perform the migration (version after version)
            do {
                try migrateStore(at: storeURL,
                                 toVersion: DataMigrationVersion.current, at: storeURL)
                // Progress bar
                updateProgressBar(1)

                // Log time needed to perform the migration
                let duration = CFAbsoluteTimeGetCurrent() - timeCounter
                let durationString = formatter.string(from: NSNumber(value: duration)) ?? "?"
                DataMigrator.logger.notice("Migration completed in \(durationString) s")
                return
            } catch {
                let duration = CFAbsoluteTimeGetCurrent() - timeCounter
                let durationString = formatter.string(from: NSNumber(value: duration)) ?? "?"
                DataMigrator.logger.notice("Migration failed after \(durationString) s")
                throw error
            }
        }
    }
    
    func migrateStore(at oldStoreURL: URL, toVersion version: DataMigrationVersion, at newStoreURL: URL) throws {
        // A store which matches no shipped model (written by a newer build, or by a model
        // which was never shipped) cannot be migrated: set it aside, the app creates a new one.
        if let metadata = NSPersistentStoreCoordinator.metadata(at: oldStoreURL),
           DataMigrationVersion.shippedVersionForStoreMetadata(metadata) == nil,
           DataMigrationVersion.compatibleVersionForStoreMetadata(metadata) == version {
            DataMigrator.logger.error("The data store matches no known data model: moved to the incompatible stores")
            moveIncompatibleStore(storeURL: oldStoreURL)
            return
        }
        
        // Backup the store so that we can restore it if the migration could not be completed
        backupStore(storeURL: oldStoreURL)
        
        // Force WAL checkpoint
        do {
            try forceWALCheckpointingForStore(at: oldStoreURL)
        } catch {
            restoreStore(storeURL: oldStoreURL)
            throw error
        }
        
        // Backup the checkpointed store so that we can restore a checkpointed version
        // if the migration could not be completed
        backupStore(storeURL: oldStoreURL)
        
        // Initialisation
        var currentURL = oldStoreURL
        let migrationSteps = self.migrationStepsForStore(at: oldStoreURL, toVersion: version)
        if migrationSteps.isEmpty {
            DataMigrator.logger.notice("No migration steps found.")
            return
        }
        
        // Loop over the migration steps
        for (index, migrationStep) in migrationSteps.enumerated() {
            // Stop migration between two steps?
            /// The policies check it during the steps, but those with an inferred mapping model have none.
            if index > 0, isMigrationCancelled {
                NSPersistentStoreCoordinator.destroyStore(at: currentURL)
                throw DataMigrationError.timeout
            }
            
            DataMigrator.logger.notice("Migration step \(index + 1)/\(migrationSteps.count): Starting…")
            do {
                let manager = NSMigrationManager(sourceModel: migrationStep.sourceModel,
                                                 destinationModel: migrationStep.destinationModel)
                var tempStoreURL: URL
                if newStoreURL != oldStoreURL, index + 1 == migrationSteps.count {
                    tempStoreURL = newStoreURL
                } else {
                    tempStoreURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent(UUID().uuidString)
                }
                
                // Perform a migration
                /// A step with an inferred mapping model reports no progress: the progress bar advances
                /// according to the time this step should take, deduced from the size of the store.
                if migrationStep.isInferred {
                    announceStepWithoutProgress(forStoreAt: currentURL)
                }
                do {
                    try manager.migrateStore(from: currentURL, type: .sqlite, options: nil,
                                             mapping: migrationStep.mappingModel,
                                             to: tempStoreURL, type: .sqlite, options: nil)
                } catch let error {
                    // Timeout?
                    if let error = error as? DataMigrationError, error == .timeout {
                        // Delete the incomplete store, so that the next attempt does not add rows to it,
                        // and the one of the previous step, so that attempts do not fill the disk.
                        for url in Set([tempStoreURL, currentURL])
                        where url != oldStoreURL && FileManager.default.fileExists(atPath: url.path) {
                            NSPersistentStoreCoordinator.destroyStore(at: url)
                        }
                        restoreStore(storeURL: oldStoreURL)
                        throw error
                    }
                    
                    // Move store to directory of incompatible stores
                    moveIncompatibleStore(storeURL: currentURL)
                    DataMigrator.logger.notice("Failed attempting to migrate from \(migrationStep.sourceModel) to \(migrationStep.destinationModel), error: \(error)")
                    throw error
                }
                
                // Destroy intermediate step's store
                if ![oldStoreURL, newStoreURL].contains(currentURL) {
                    NSPersistentStoreCoordinator.destroyStore(at: currentURL)
                }
                
                // Use URL of migrated store for next step
                currentURL = tempStoreURL
            }
            
            DataMigrator.logger.notice("Migration step \(index + 1)/\(migrationSteps.count): Completed")
            updateProgressBar(1)
        }
        
        // Replace original store with new store if old and new URLs are identical
        if newStoreURL == oldStoreURL {
            NSPersistentStoreCoordinator.replaceStore(at: oldStoreURL, withStoreAt: currentURL)
            if (currentURL != oldStoreURL) {
                NSPersistentStoreCoordinator.destroyStore(at: currentURL)
            }
        } else {
            NSPersistentStoreCoordinator.destroyStore(at: oldStoreURL)
        }
    }
    
    private func migrationStepsForStore(at storeURL: URL, toVersion destinationVersion: DataMigrationVersion) -> [DataMigrationStep] {
        guard let metadata = NSPersistentStoreCoordinator.metadata(at: storeURL),
              let sourceVersion = DataMigrationVersion.compatibleVersionForStoreMetadata(metadata) else {
            return [DataMigrationStep]()
        }
        
        return migrationSteps(fromSourceVersion: sourceVersion, toDestinationVersion: destinationVersion)
    }
    
    private func migrationSteps(fromSourceVersion sourceVersion: DataMigrationVersion,
                                toDestinationVersion destinationVersion: DataMigrationVersion) -> [DataMigrationStep] {
        var sourceVersion = sourceVersion
        var migrationSteps = [DataMigrationStep]()
        
        while sourceVersion != destinationVersion, let nextVersion = sourceVersion.nextVersion() {
            let migrationStep = DataMigrationStep(sourceVersion: sourceVersion,
                                                  destinationVersion: nextVersion)
            migrationSteps.append(migrationStep)
            
            sourceVersion = nextVersion
        }
        
        return migrationSteps
    }
    
    
    // MARK: - File Management
    private func backupStore(storeURL: URL) {
        let fm = FileManager.default
        let appBackupStoresDirectory = DataDirectories.appBackupDirectory
        
        // Delete old backup files so that we won't restore files from mixed versions
        deleteBackup(ofStoreAt: storeURL)
        
        // Loop over all files of the data store
        storeExtension.allCases.forEach { ext in
            // URL of the file to backup
            let fileURL = storeURL.deletingPathExtension().appendingPathExtension(ext.rawValue)
            
            // Backup the file if it exists
            if fm.fileExists(atPath: fileURL.path) {
                let backupURL = appBackupStoresDirectory
                    .appendingPathComponent(fileURL.lastPathComponent)
                do {
                    try fm.copyItem(at: fileURL, to: backupURL)
                }
                catch let error {
                    DataMigrator.logger.notice("Unable to backup data store: \(error.localizedDescription)")
                }
            }
        }
    }
    
    private func deleteBackup(ofStoreAt storeURL: URL) {
        storeExtension.allCases.forEach { ext in
            let backupURL = DataDirectories.appBackupDirectory
                .appendingPathComponent(storeURL.lastPathComponent)
                .deletingPathExtension().appendingPathExtension(ext.rawValue)
            try? FileManager.default.removeItem(at: backupURL)
        }
    }
    
    /// Deletes the backup made by the last migration, which is as large as the store before that migration.
    /// To be called by the app only, when no migration is required, because extensions have their own directory.
    public func deleteUnusedBackup() {
        deleteUnusedBackup(ofStoreAt: DataDirectories.appGroupDirectory.appendingPathComponent(SQLfileName))
    }
    
    /// The backup is kept as long as the store cannot be read or does not match the current data model.
    func deleteUnusedBackup(ofStoreAt storeURL: URL) {
        guard let metadata = NSPersistentStoreCoordinator.metadata(at: storeURL),
              DataMigrationVersion.shippedVersionForStoreMetadata(metadata) == .current
        else { return }
        deleteBackup(ofStoreAt: storeURL)
    }
    
    public func restoreStore(storeURL: URL) {
        let fm = FileManager.default
        let appBackupStoresDirectory = DataDirectories.appBackupDirectory
        
        // Loop over all files of the data store
        storeExtension.allCases.forEach { ext in
            // URL of the file to restore
            let fileURL = storeURL.deletingPathExtension().appendingPathExtension(ext.rawValue)
            
            // Check if the backup file exists
            let restoreURL = appBackupStoresDirectory
                .appendingPathComponent(fileURL.lastPathComponent)
            if fm.fileExists(atPath: restoreURL.path) {
                // Restore the data store from the Piwigo/Backup directory
                try? fm.removeItem(at: fileURL)
                do {
                    try fm.copyItem(at: restoreURL, to: fileURL)
                }
                catch let error {
                    DataMigrator.logger.notice("Unable to restore data store: \(error.localizedDescription)")
                }
             }
        }
    }
    
    private func moveIncompatibleStore(storeURL: URL) {
        let fm = FileManager.default
        let appIncompatibleStoresDirectory = DataDirectories.appIncompatibleDirectory
                
        // Rename files with current date
        let dateFormatter = DateFormatter()
        dateFormatter.formatterBehavior = .behavior10_4
        dateFormatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        let nameForIncompatibleStore = "\(dateFormatter.string(from: Date()))"
        
        // Loop over all files of the data store
        storeExtension.allCases.forEach { ext in
            // URL of the file to move
            let fileURL = storeURL.deletingPathExtension().appendingPathExtension(ext.rawValue)
            
            // Move this file if it exists
            if fm.fileExists(atPath: fileURL.path) {
                let corruptURL = appIncompatibleStoresDirectory
                    .appendingPathComponent(nameForIncompatibleStore)
                    .appendingPathExtension(ext.rawValue)
                
                // Move all files of the corrupt data store
                try? fm.removeItem(at: corruptURL)
                do {
                    try fm.moveItem(at: fileURL, to: corruptURL)
                } catch let error {
                    DataMigrator.logger.notice("Unable to move a corrupted data store: \(error.localizedDescription)")
                }
            }
        }
    }
    
    private func moveFilesToUpload() {
        let fm = FileManager.default
        let oldURL = DataDirectories.appSupportDirectory
            .appendingPathComponent("Uploads")
        let newURL = DataDirectories.appUploadsDirectory
                
        // Move Uploads directory
        do {
            // Get list of files
            let filesToMove = try fm.contentsOfDirectory(at: oldURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
            
            // Move files
            for fileToMove in filesToMove {
                let newFileURL = newURL.appendingPathComponent(fileToMove.lastPathComponent)
                try fm.moveItem(at: fileToMove, to: newFileURL)
            }
            
            // Delete old Uploads directory
            try fm.removeItem(at: oldURL)
        }
        catch let error {
            DataMigrator.logger.notice("Unable to move content of Uploads directory: \(error.localizedDescription)")
        }
    }
    
    
    // MARK: - WAL Checkpointing
    private func forceWALCheckpointingForStore(at storeURL: URL) throws {
        guard let metadata = NSPersistentStoreCoordinator.metadata(at: storeURL),
              let currentModel = NSManagedObjectModel.compatibleModelForStoreMetadata(metadata)
        else { return }
        
        DataMigrator.logger.notice("WAL checkpointing: Starting…")
        let timeCounter = CFAbsoluteTimeGetCurrent()
        do {
            let persistentStoreCoordinator = NSPersistentStoreCoordinator(managedObjectModel: currentModel)
            let options = [NSSQLitePragmasOption: ["journal_mode": "DELETE"]]
            let store = persistentStoreCoordinator.addPersistentStore(at: storeURL, options: options)
            try persistentStoreCoordinator.remove(store)

            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 3
            formatter.minimumFractionDigits = 3
            formatter.roundingMode = .halfUp
            let duration = CFAbsoluteTimeGetCurrent() - timeCounter
            let durationString = formatter.string(from: NSNumber(value: duration)) ?? "?"
            DataMigrator.logger.notice("WAL checkpointing: Completed in \(durationString) s")
        }
        catch let error {
            DataMigrator.logger.notice("WAL checkpointing failed: \(error.localizedDescription)")
            throw error
        }
    }
}


// MARK: - Model Version Compatibility
private extension DataMigrationVersion {
    /// The shipped model the store metadata matches exactly, nil if it matches none.
    static func shippedVersionForStoreMetadata(_ metadata: [String : Any]) -> DataMigrationVersion? {
        DataMigrationVersion.allCases.first {
            NSManagedObjectModel.managedObjectModel(forVersion: $0)
                .isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        }
    }
    
    /// Names the entities whose version hashes differ from the current model, and logs the
    /// hashes of the store, so that a store written by an edited or unreleased model can be
    /// traced to the model that wrote it (compare with `ModelHashFixtures`).
    static func logHashesOfUnrecognisedStore(_ metadata: [String : Any]) {
        let storeHashes = metadata[NSStoreModelVersionHashesKey] as? [String : Data] ?? [:]
        let currentHashes = NSManagedObjectModel.managedObjectModel(forVersion: .current).entityVersionHashesByName
        let differing = Set(storeHashes.keys).union(currentHashes.keys)
            .filter { storeHashes[$0] != currentHashes[$0] }
            .sorted()
        let hashes = storeHashes.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.base64EncodedString())" }
            .joined(separator: " ")
        DataMigrator.logger.error("Data store matches no known data model; differs from \(DataMigrationVersion.current.rawValue) in: \(differing.joined(separator: ", ")); hashes: \(hashes)")
    }
    
    static func compatibleVersionForStoreMetadata(_ metadata: [String : Any]) -> DataMigrationVersion? {
        let compatibleVersion = DataMigrationVersion.allCases.first {
            let model = NSManagedObjectModel.managedObjectModel(forVersion: $0)
            
            // For debugging
//            #if DEBUG
//            let modelEntities = model.entityVersionHashesByName.mapValues({ $0 })
//            debugPrint("\($0.rawValue)")
//            debugPrint("••> Album (model)    : \(Array(arrayLiteral: modelEntities["Album"]?.base64EncodedString()))")
//            debugPrint("••> Image (model)    : \(Array(arrayLiteral: modelEntities["Image"]?.base64EncodedString()))")
//            debugPrint("••> Location (model) : \(Array(arrayLiteral: modelEntities["Location"]?.base64EncodedString()))")
//            debugPrint("••> Server (model)   : \(Array(arrayLiteral: modelEntities["Server"]?.base64EncodedString()))")
//            debugPrint("••> Size (model)     : \(Array(arrayLiteral: modelEntities["Size"]?.base64EncodedString()))")
//            debugPrint("••> Tag (model)      : \(Array(arrayLiteral: modelEntities["Tag"]?.base64EncodedString()))")
//            debugPrint("••> Upload (model)   : \(Array(arrayLiteral: modelEntities["Upload"]?.base64EncodedString()))")
//            debugPrint("••> User (model)     : \(Array(arrayLiteral: modelEntities["User"]?.base64EncodedString()))")
//            debugPrint("••> UserGroup (model): \(Array(arrayLiteral: modelEntities["UserGroup"]?.base64EncodedString()))")
//
//            let metadataEntities = metadata[NSStoreModelVersionHashesKey] as! [String : Data]
//            let metaEntities = metadataEntities.mapValues({ $0 })
//            debugPrint("••> Album (meta)    : \(Array(arrayLiteral: metaEntities["Album"]?.base64EncodedString()))")
//            debugPrint("••> Image (meta)    : \(Array(arrayLiteral: metaEntities["Image"]?.base64EncodedString()))")
//            debugPrint("••> Location (meta) : \(Array(arrayLiteral: metaEntities["Location"]?.base64EncodedString()))")
//            debugPrint("••> Server (meta)   : \(Array(arrayLiteral: metaEntities["Server"]?.base64EncodedString()))")
//            debugPrint("••> Size (meta)     : \(Array(arrayLiteral: metaEntities["Size"]?.base64EncodedString()))")
//            debugPrint("••> Tag (meta)      : \(Array(arrayLiteral: metaEntities["Tag"]?.base64EncodedString()))")
//            debugPrint("••> Upload (meta)   : \(Array(arrayLiteral: metaEntities["Upload"]?.base64EncodedString()))")
//            debugPrint("••> User (meta)     : \(Array(arrayLiteral: metaEntities["User"]?.base64EncodedString()))")
//            debugPrint("••> UserGroup (meta): \(Array(arrayLiteral: metaEntities["UserGroup"]?.base64EncodedString()))")
//            #endif
            
            return model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        }
        
        // In case where the data model is not found, try to guess the current data model…
        if compatibleVersion == nil {
            logHashesOfUnrecognisedStore(metadata)
            if let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                let logPrefix = "Trying to guess data model from app version \(appVersion) smaller than "
                if appVersion.compare("2.5", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 2.5.")
                    return .version01
                }
                else if appVersion.compare("2.5.2", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 2.5.2")
                    return .version03
                }
                else if appVersion.compare("2.6", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 2.6")
                    return .version04
                }
                else if appVersion.compare("2.6.2", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 2.6.2")
                    return .version06
                }
                else if appVersion.compare("2.7", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 2.7")
                    return .version07
                }
                else if appVersion.compare("2.12", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 2.12")
                    return .version08
                }
                else if appVersion.compare("3.0", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 3.0")
                    return .version09
                }
                else if appVersion.compare("3.2", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 3.2")
                    return .version0C
                }
                else if appVersion.compare("3.3", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 3.3")
                    return .version0F
                }
                else if appVersion.compare("3.4", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 3.4")
                    return .version0H
                }
                else if appVersion.compare("3.5", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 3.5")
                    return .version0J
                }
                else if appVersion.compare("4.1.3", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 4.1.3")
                    return .version0L
                }
                else if appVersion.compare("4.3", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 4.3")
                    return .version0N
                }
                else if appVersion.compare("4.4", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 4.4")
                    return .version0O
                }
                else if appVersion.compare("4.5", options: .numeric) == .orderedAscending {
                    DataMigrator.logger.error("\(logPrefix) 4.5")
                    return .version0P
                }
                return .version0Q
            }
        }
        return compatibleVersion
    }
}


// MARK: - Utilities
extension DataMigrator {
    /// Whether the operation performing the migration was cancelled, i.e. the app is about to be suspended
    var isMigrationCancelled: Bool {
        OperationQueue.current?.operations.first?.isCancelled ?? false
    }
    
    /// Tells the DataMigrationViewController that a step reporting no progress begins, with the size of the store
    /// in bytes, from which it estimates the time the step takes. The progress bar is reset to 0.
    func announceStepWithoutProgress(forStoreAt storeURL: URL) {
        let storeSize = (try? storeURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        DispatchQueue.main.async {
            let userInfo: [String : Any] = ["progress" : NSNumber(value: Float(0)),
                                            "storeSize" : NSNumber(value: Int64(storeSize))]
            NotificationCenter.default.post(name: Notification.Name.pwgMigrationProgressUpdated,
                                            object: nil, userInfo: userInfo)
        }
    }

    // Updates the progress bar of the DataMigrationViewController
    func updateProgressBar(_ progress: Float) {
        DispatchQueue.main.async {
            let userInfo = ["progress" : NSNumber.init(value: progress)]
            NotificationCenter.default.post(name: Notification.Name.pwgMigrationProgressUpdated,
                                            object: nil, userInfo: userInfo)
        }
    }
        
    func queueName() -> String {
        if let currentOperationQueue = OperationQueue.current {
            if let currentDispatchQueue = currentOperationQueue.underlyingQueue {
                return "dispatch queue: \(currentDispatchQueue.label.nonEmpty ?? currentDispatchQueue.description)"
            }
            else {
                return "operation queue: \(currentOperationQueue.name?.nonEmpty ?? currentOperationQueue.description)"
            }
        }
        else {
            let currentThread = Thread.current
            return "thread: \(currentThread.name?.nonEmpty ?? currentThread.description)"
        }
    }
}

extension String {
    /// Returns this string if it is not empty, else `nil`.
    var nonEmpty: String? {
        if self.isEmpty {
            return nil
        }
        else {
            return self
        }
    }
}
