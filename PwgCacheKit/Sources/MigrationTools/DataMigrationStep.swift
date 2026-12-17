//
//  DataMigrationStep.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 28/06/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import Foundation
import CoreData

// MARK: - Core Data Migration Step
/// See: https://williamboles.com/progressive-core-data-migration/
struct DataMigrationStep {
    
    let sourceModel: NSManagedObjectModel
    let destinationModel: NSManagedObjectModel
    let mappingModel: NSMappingModel
    /// Whether the mapping model is inferred: such a step reports no progress (no migration policy is called)
    let isInferred: Bool
    

    // MARK: - Initialisation
    init(sourceVersion: DataMigrationVersion, destinationVersion: DataMigrationVersion) {
        let sourceModel = NSManagedObjectModel.managedObjectModel(forVersion: sourceVersion)
        let destinationModel = NSManagedObjectModel.managedObjectModel(forVersion: destinationVersion)
        
        // First, search for a custom migration mapping existing in the bundle (Standard migration),
        // then try and infer a mapping model (Lightweight migration)
        let customMapping = DataMigrationStep.customMappingModel(fromSourceModel: sourceModel,
                                                                  toDestinationModel: destinationModel)
        guard let mappingModel = customMapping
                ?? DataMigrationStep.inferredMappingModel(fromSourceModel: sourceModel,
                                                          toDestinationModel: destinationModel) else {
            fatalError("Expected modal mapping not present")
        }
        
        self.sourceModel = sourceModel
        self.destinationModel = destinationModel
        self.mappingModel = mappingModel
        self.isInferred = customMapping == nil
    }
    

    // MARK: - Mapping
    private static func inferredMappingModel(fromSourceModel sourceModel: NSManagedObjectModel,
                                             toDestinationModel destinationModel: NSManagedObjectModel) -> NSMappingModel? {
        return try? NSMappingModel.inferredMappingModel(forSourceModel: sourceModel,
                                                        destinationModel: destinationModel)
    }
    
    private static func customMappingModel(fromSourceModel sourceModel: NSManagedObjectModel,
                                           toDestinationModel destinationModel: NSManagedObjectModel) -> NSMappingModel? {
        // The compiled .cdm files are resources of this SPM target, so they live
        // in PwgCacheKit_PwgCacheKit.bundle — i.e. Bundle.module, as do the
        // .mom files loaded by managedObjectModel(forVersion:). Do not use
        // Bundle(for:) here: it returns the bundle of the binary defining the
        // class, which never holds the resources, and the lookup then only
        // succeeds because NSMappingModel(from:) falls back to searching every
        // bundle already loaded in the process.
        return NSMappingModel(from: [Bundle.module], forSourceModel: sourceModel,
                              destinationModel: destinationModel)
    }
}
