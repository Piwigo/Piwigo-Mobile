//
//  UploadSeriesProgress.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import PwgCacheKit

/// Progress of the upload requests handled by a continued background task, from their preparation
/// to the end of their transfer, as presented by the system in the Dynamic Island.
struct UploadSeriesProgress<ID: Hashable> {
    
    /// The transfer of an upload is reported in thousandths, because the system may expire
    /// a task whose progress does not change for a while, e.g. when uploading a long video.
    static var unitsPerUpload: Int64 { 1000 }
    
    /// States of the upload requests which will progress without the intervention of the user
    static var statesInProgress: Set<pwgUploadState> {
        [.waiting, .preparing, .prepared, .uploading, .uploaded, .finishing]
    }
    
    /// States of the upload requests which failed in a way worth retrying
    static var statesToRetry: Set<pwgUploadState> {
        [.preparingError, .uploadingError, .finishingError]
    }
    
    /// Tells whether some of the pending requests can still be processed, i.e. whether a task has work to do.
    /// Those which failed for good remain pending until the user clears them.
    static func hasUploadsToProcess(amongStates states: [ID : pwgUploadState]) -> Bool {
        return states.values.contains(where: { statesInProgress.contains($0) || statesToRetry.contains($0) })
    }
    
    private var knownIDs = Set<ID>()                    // Uploads met since the start of the task
    private(set) var nberOfRemainingUploads = 0         // Uploads to prepare, transfer or finish
    private(set) var nberOfCompletedUploads = 0         // Uploads completed since the start of the task
    private(set) var nberOfFailedUploads = 0            // Uploads which failed and will not be retried
    private(set) var completedUnitCount: Int64 = 0      // Never decreases, even if a transfer is retried
    var totalUnitCount: Int64 {
        Int64(knownIDs.count) * Self.unitsPerUpload
    }
    
    /// - states: states of all pending requests, i.e. including those which failed
    /// - nberOfRetries: number of failed transfers which are about to be retried
    /// - transferProgress: fraction of the bytes of a request which were sent
    mutating func update(withStates states: [ID : pwgUploadState], nberOfRetries: Int,
                         transferProgress: (ID) -> Float) {
        // Requests submitted by the user while the task runs are added to the total
        let inProgress = states.filter({ Self.statesInProgress.contains($0.value) })
        knownIDs.formUnion(inProgress.keys)
        
        // Failed requests are not completed, those about to be retried remain to be transferred
        let failedIDs = states.keys.filter({ knownIDs.contains($0) && inProgress[$0] == nil })
        let nberOfRetries = min(nberOfRetries, failedIDs.count)
        nberOfRemainingUploads = inProgress.count + nberOfRetries
        nberOfCompletedUploads = knownIDs.count - inProgress.count - failedIDs.count
        nberOfFailedUploads = failedIDs.count - nberOfRetries
        
        // Requests which are not in progress anymore will not require more work
        var units = Int64(knownIDs.count - nberOfRemainingUploads) * Self.unitsPerUpload
        for (uploadID, state) in inProgress {
            let fraction: Float
            switch state {
            case .prepared:
                fraction = 0.1
            case .uploading:
                fraction = 0.1 + 0.8 * min(max(transferProgress(uploadID), 0), 1)
            case .uploaded, .finishing:
                fraction = 0.9
            default:
                fraction = 0
            }
            units += Int64(fraction * Float(Self.unitsPerUpload))
        }
        completedUnitCount = max(completedUnitCount, units)
    }
}


/// Decides whether the uploads which failed are retried before the end of the continued background
/// task, and when. The retries stop once several rounds in a row did not reduce the number of failures.
struct FinalRetryPolicy {
    
    /// Pauses before each round, to let the server recover. They total 30 s because the system
    /// expired tasks whose progress did not change for about 40 s.
    static let pauses: [TimeInterval] = [5, 10, 15]
    
    private var nberOfFruitlessRounds = 0
    private var lastNberOfFailures = Int.max
    
    /// Returns the pause to respect before retrying, or nil if there is nothing to retry anymore.
    mutating func pauseBeforeRetrying(nberOfFailures: Int) -> TimeInterval? {
        if nberOfFailures == 0 { return nil }
        if nberOfFailures < lastNberOfFailures { nberOfFruitlessRounds = 0 }
        lastNberOfFailures = nberOfFailures
        guard nberOfFruitlessRounds < Self.pauses.count else { return nil }
        defer { nberOfFruitlessRounds += 1 }
        return Self.pauses[nberOfFruitlessRounds]
    }
}


/// Decides when the uploads which failed are retried while others are still being transferred,
/// so that a few slow transfers do not hold them up. The pause doubles after each round which
/// did not reduce the number of failures, to spare a server which is down. There is no limit to
/// the number of rounds because the rounds of FinalRetryPolicy follow the last transfer anyway.
struct EarlyRetryPolicy {
    
    /// Longer than the pauses of the immediate retries, see retryTransferOfUpload()
    static let initialPause: TimeInterval = 15
    
    private var pause = Self.initialPause
    private var lastNberOfFailures = Int.max
    private var dateOfFirstFailure: Date?
    
    /// Returns true when it is time to retry the uploads which failed.
    mutating func shouldRetry(nberOfFailures: Int, at date: Date) -> Bool {
        guard nberOfFailures > 0 else {
            dateOfFirstFailure = nil
            return false
        }
        guard let firstDate = dateOfFirstFailure else {
            dateOfFirstFailure = date
            pause = nberOfFailures < lastNberOfFailures ? Self.initialPause : 2 * pause
            return false
        }
        guard date.timeIntervalSince(firstDate) >= pause else { return false }
        lastNberOfFailures = nberOfFailures
        dateOfFirstFailure = nil
        return true
    }
}
