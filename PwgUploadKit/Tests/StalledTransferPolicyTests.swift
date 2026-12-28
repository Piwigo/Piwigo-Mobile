//
//  StalledTransferPolicyTests.swift
//  PwgUploadKitTests
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import Testing
@testable import PwgUploadKit

@Suite("Restart of stalled transfers")
struct StalledTransferPolicyTests {
    private func date(_ seconds: Int) -> Date { Date(timeIntervalSinceReferenceDate: TimeInterval(seconds)) }
    
    /// Returns the seconds at which the transfers are restarted.
    private func restarts(checks: [Int], lastActivity: (Int) -> Int) -> [Int] {
        var policy = StalledTransferPolicy()
        return checks.filter({ policy.shouldRestart(dateOfLastActivity: date(lastActivity($0)), at: date($0)) })
    }
    
    @Test("Leaves alone transfers which progress, even slowly")
    func slowTransfers() {
        #expect(restarts(checks: Array(0...300), lastActivity: { $0 / 20 * 20 }).isEmpty)
    }
    
    @Test("Restarts after 25 seconds, then less and less often")
    func stalledTransfers() {
        #expect(restarts(checks: Array(0...200), lastActivity: { _ in 0 }) == [25, 75, 175])
    }
    
    @Test("Restarts quickly again when the transfers progressed in the meantime")
    func newStall() {
        #expect(restarts(checks: Array(0...100), lastActivity: { $0 < 40 ? 0 : 40 }) == [25, 65])
    }
    
    @Test("Does not mistake a suspension of the app for a stall")
    func suspendedApp() {
        #expect(restarts(checks: Array(0...10) + Array(100...110), lastActivity: { _ in 5 }).isEmpty)
    }
    
    @Test("Does not mistake a long preparation of files for a stall")
    func lateFirstCheck() {
        #expect(restarts(checks: Array(100...130), lastActivity: { _ in 0 }) == [125])
    }
    
    @Test("Waits longer for an image being created by the server")
    func imageSearch() {
        #expect(ImageSearchPolicy.pauses(uploadedChunks: [2], chunks: 2) == [0, 2, 4, 8])
        #expect(ImageSearchPolicy.pauses(uploadedChunks: [1, 2], chunks: 2) == [2, 4, 8, 15, 30])
    }
}
