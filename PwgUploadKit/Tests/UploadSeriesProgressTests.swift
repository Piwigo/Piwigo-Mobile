//
//  UploadSeriesProgressTests.swift
//  PwgUploadKitTests
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import Testing
import PwgCacheKit
@testable import PwgUploadKit

@Suite("Progress of a series of uploads")
struct UploadSeriesProgressTests {
    
    private func update(_ progress: inout UploadSeriesProgress<Int>, _ states: [Int : pwgUploadState],
                        nberOfRetries: Int = 0, sent: Float = 0) {
        progress.update(withStates: states, nberOfRetries: nberOfRetries, transferProgress: { _ in sent })
    }
    
    @Test("Launched transfers remain to be completed")
    func launchedTransfersRemain() {
        var progress = UploadSeriesProgress<Int>()
        update(&progress, [1: .waiting, 2: .waiting])
        #expect(progress.completedUnitCount == 0)
        
        update(&progress, [1: .uploading, 2: .uploading])
        #expect(progress.nberOfRemainingUploads == 2)
        #expect(progress.nberOfCompletedUploads == 0)
        #expect(progress.completedUnitCount < progress.totalUnitCount)
        
        // The progress follows the bytes sent
        let unitCount = progress.completedUnitCount
        update(&progress, [1: .uploading, 2: .uploading], sent: 0.5)
        #expect(progress.completedUnitCount > unitCount)
        
        update(&progress, [2: .finishing])
        #expect(progress.nberOfRemainingUploads == 1)
        #expect(progress.nberOfCompletedUploads == 1)
        #expect(progress.completedUnitCount < progress.totalUnitCount)
        
        update(&progress, [:])
        #expect(progress.nberOfRemainingUploads == 0)
        #expect(progress.nberOfCompletedUploads == 2)
        #expect(progress.completedUnitCount == progress.totalUnitCount)
    }
    
    @Test("Requests submitted during the task are added")
    func newRequestsAreAdded() {
        var progress = UploadSeriesProgress<Int>()
        update(&progress, [1: .uploading])
        update(&progress, [2: .waiting, 3: .waiting])
        #expect(progress.totalUnitCount == 3 * UploadSeriesProgress<Int>.unitsPerUpload)
        #expect(progress.nberOfRemainingUploads == 2)
        #expect(progress.nberOfCompletedUploads == 1)
    }
    
    @Test("Failed requests are not completed, former failures are ignored")
    func failedRequests() {
        var progress = UploadSeriesProgress<Int>()
        update(&progress, [1: .uploading, 2: .uploading, 9: .formatError], sent: 1)
        #expect(progress.totalUnitCount == 2 * UploadSeriesProgress<Int>.unitsPerUpload)
        let unitCount = progress.completedUnitCount
        
        // Transfer about to be retried
        update(&progress, [1: .uploadingError, 9: .formatError], nberOfRetries: 1)
        #expect(progress.nberOfRemainingUploads == 1)
        #expect(progress.nberOfCompletedUploads == 1)
        #expect(progress.nberOfFailedUploads == 0)
        #expect(progress.completedUnitCount >= unitCount)
        #expect(progress.completedUnitCount < progress.totalUnitCount)
        
        // Retries exhausted
        update(&progress, [1: .uploadingError, 9: .formatError])
        #expect(progress.nberOfRemainingUploads == 0)
        #expect(progress.nberOfCompletedUploads == 1)
        #expect(progress.nberOfFailedUploads == 1)
        #expect(progress.completedUnitCount == progress.totalUnitCount)
    }
}

@Suite("Uploads justifying a background task")
struct UploadsToProcessTests {
    
    @Test("Requests which failed for good do not",
          arguments: [pwgUploadState.formatError, .preparingFail, .uploadingFail, .finishingFail])
    func failedForGood(state: pwgUploadState) {
        #expect(UploadSeriesProgress<Int>.hasUploadsToProcess(amongStates: [:]) == false)
        #expect(UploadSeriesProgress<Int>.hasUploadsToProcess(amongStates: [1: state]) == false)
    }
    
    @Test("Requests waiting or worth retrying do",
          arguments: [pwgUploadState.waiting, .prepared, .uploading, .uploaded, .preparingError, .uploadingError, .finishingError])
    func toProcess(state: pwgUploadState) {
        #expect(UploadSeriesProgress<Int>.hasUploadsToProcess(amongStates: [1: .formatError, 2: state]))
    }
}

@Suite("Retries during slow transfers")
struct EarlyRetryPolicyTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    
    /// Returns the seconds at which the failures are retried, when checked every second.
    private func rounds(during duration: Int, nberOfFailures: (Int) -> Int) -> [Int] {
        var policy = EarlyRetryPolicy()
        return (0...duration).filter({
            policy.shouldRetry(nberOfFailures: nberOfFailures($0), at: start.addingTimeInterval(TimeInterval($0)))
        })
    }
    
    @Test("Nothing to retry without failure")
    func noFailure() {
        #expect(rounds(during: 100, nberOfFailures: { _ in 0 }).isEmpty)
    }
    
    @Test("Retries 41 failures after 15 seconds")
    func firstRound() {
        #expect(rounds(during: 100, nberOfFailures: { $0 <= 15 ? 41 : 0 }) == [15])
    }
    
    @Test("Doubles the pause while the failures persist")
    func persistingFailures() {
        #expect(rounds(during: 120, nberOfFailures: { _ in 41 }) == [15, 46, 107])
    }
    
    @Test("Restarts with a short pause when the number of failures decreases")
    func decreasingFailures() {
        #expect(rounds(during: 70, nberOfFailures: { $0 <= 46 ? 41 : 3 }) == [15, 46, 62])
    }
}

@Suite("Final retries of a series of uploads")
struct FinalRetryPolicyTests {
    
    @Test("Nothing to retry without failure")
    func noFailure() {
        var policy = FinalRetryPolicy()
        #expect(policy.pauseBeforeRetrying(nberOfFailures: 0) == nil)
    }
    
    @Test("Gives up after three fruitless rounds")
    func fruitlessRounds() {
        var policy = FinalRetryPolicy()
        #expect((0..<4).map({ _ in policy.pauseBeforeRetrying(nberOfFailures: 57) }) == [5, 10, 15, nil])
    }
    
    @Test("Goes on as long as the number of failures decreases")
    func fruitfulRounds() {
        var policy = FinalRetryPolicy()
        #expect([57, 57, 20, 20, 20, 20].map({ policy.pauseBeforeRetrying(nberOfFailures: $0) }) == [5, 10, 5, 10, 15, nil])
    }
}
