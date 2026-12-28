//
//  NSManagedObjectContext+AppTools.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 03/09/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import Foundation
import CoreData
import PwgKit

// MARK: - Core Data Batch Deletion
extension NSManagedObjectContext {
    /// Executes the given `NSBatchDeleteRequest` and directly merges the changes to bring the given managed object context up to date.
    /// Note that such a fast deletion does not trigger NSFetchedResultsController updates
    public func executeAndMergeChanges(using batchDeleteRequest: NSBatchDeleteRequest) throws(PwgKitError) {
        batchDeleteRequest.resultType = .resultTypeObjectIDs
        do {
            // Execute the request.
            let deleteResult = try writeWithBackgroundTime { try execute(batchDeleteRequest) } as? NSBatchDeleteResult
            
            // Extract the IDs of the deleted managed objects from the request's result
            if let objectIDs = deleteResult?.result as? [NSManagedObjectID] {
                // Merge the deletions into the app's managed object context
                let changes: [AnyHashable: Any] = [NSDeletedObjectsKey: objectIDs]
                NSManagedObjectContext.mergeChanges(fromRemoteContextSave: changes,into: [self])
            }
        } catch let error as NSError {
            throw PwgKitError.CoreDataError(innerError: error)
        }
        catch {
            throw PwgKitError.otherError(innerError: error)
        }
    }
    
    /// Executes the given `NSBatchUpdateRequest` and directly merges the changes to bring the given managed object context up to date.
    /// Note that such a fast deletion does not trigger NSFetchedResultsController updates
    public func executeAndMergeChanges(using batchUpdateRequest: NSBatchUpdateRequest) throws(PwgKitError) {
        batchUpdateRequest.resultType = .updatedObjectIDsResultType
        do {
            // Execute the request.
            let updateResult = try writeWithBackgroundTime { try execute(batchUpdateRequest) } as? NSBatchUpdateResult
            
            // Extract the IDs of the deleted managed objects from the request's result
            if let objectIDs = updateResult?.result as? [NSManagedObjectID] {
                // Merge the updates into the app's managed object context
                let changes: [AnyHashable: Any] = [NSUpdatedObjectsKey: objectIDs]
                NSManagedObjectContext.mergeChanges(fromRemoteContextSave: changes, into: [self])
            }
        } catch let error as NSError {
            throw PwgKitError.CoreDataError(innerError: error)
        }
        catch {
            throw PwgKitError.otherError(innerError: error)
        }
    }
}
