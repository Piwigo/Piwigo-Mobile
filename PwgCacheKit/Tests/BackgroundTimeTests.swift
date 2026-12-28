//
//  BackgroundTimeTests.swift
//  PwgCacheKitTests
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import XCTest
@testable import PwgCacheKit

/// Simulates iOS refusing background time a number of times before granting it.
private final class SimulatedSystem: @unchecked Sendable {
    private let lock = NSLock()
    private var refusalsLeft: Int
    private var _requests = 0, _held = 0, _released = 0, _isActive = false
    private let activatesAtRequest: Int?
    
    init(refusals: Int, isActive: Bool = false, activatesAtRequest: Int? = nil) {
        refusalsLeft = refusals
        _isActive = isActive
        self.activatesAtRequest = activatesAtRequest
    }
    
    var requests: Int { lock.withLock { _requests } }
    var held: Int { lock.withLock { _held } }
    var released: Int { lock.withLock { _released } }
    
    func backgroundTime(maxNberOfRequests: Int = 5) -> BackgroundTime {
        BackgroundTime(request: { self.request() }, isAppActive: { self.lock.withLock { self._isActive } },
                       delayBetweenRequests: 0.001, maxNberOfRequests: maxNberOfRequests)
    }
    
    private func request() -> (@Sendable () -> Void)? {
        lock.withLock {
            _requests += 1
            if _requests == activatesAtRequest { _isActive = true }
            guard refusalsLeft == 0 else { refusalsLeft -= 1; return nil }
            _held += 1
            return { self.lock.withLock { self._held -= 1; self._released += 1 } }
        }
    }
}

final class BackgroundTimeTests: XCTestCase {
    private struct WriteError: Error { }
    
    /// Runs off the main thread, as the background contexts do.
    private func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(with: Result { try work() }) }
        }
    }
    
    func testTimeIsHeldDuringTheWriteThenReleased() async throws {
        let system = SimulatedSystem(refusals: 0)
        let held = try await offMain { system.backgroundTime().perform(for: "Test") { system.held } }
        XCTAssertEqual(held, 1)
        XCTAssertEqual(system.held, 0)
        XCTAssertEqual(system.requests, 1)
    }
    
    func testRefusalsAreRetried() async throws {
        let system = SimulatedSystem(refusals: 3)
        let held = try await offMain { system.backgroundTime().perform(for: "Test") { system.held } }
        XCTAssertEqual(held, 1)
        XCTAssertEqual(system.requests, 4)
        XCTAssertEqual(system.released, 1)
    }
    
    func testWritesAnywayWhenAlwaysRefused() async throws {
        let system = SimulatedSystem(refusals: .max)
        let isWritten = try await offMain { system.backgroundTime().perform(for: "Test") { true } }
        XCTAssertTrue(isWritten)
        XCTAssertEqual(system.requests, 5)
        XCTAssertEqual(system.released, 0)
    }
    
    func testTimeIsReleasedWhenTheWriteFails() async throws {
        let system = SimulatedSystem(refusals: 0)
        do {
            try await offMain { try system.backgroundTime().perform(for: "Test") { throw WriteError() } }
            XCTFail("The error of the write should be thrown")
        } catch { XCTAssertTrue(error is WriteError) }
        XCTAssertEqual(system.held, 0)
        XCTAssertEqual(system.released, 1)
    }
    
    func testNothingIsRequestedWhileTheAppIsActive() async throws {
        let system = SimulatedSystem(refusals: 0, isActive: true)
        try await offMain { system.backgroundTime().perform(for: "Test") { } }
        XCTAssertEqual(system.requests, 0)
    }
    
    func testStopsWaitingWhenTheAppBecomesActive() async throws {
        let system = SimulatedSystem(refusals: .max, activatesAtRequest: 2)
        try await offMain { system.backgroundTime(maxNberOfRequests: 1000).perform(for: "Test") { } }
        XCTAssertEqual(system.requests, 2)
    }
    
    @MainActor
    func testMainThreadNeverWaits() {
        let system = SimulatedSystem(refusals: .max)
        system.backgroundTime().perform(for: "Test") { }
        XCTAssertEqual(system.requests, 0)
    }
}
