//
//  BackgroundTime.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import Foundation
import PwgKit

/// Secures background time before writing to the store.
///
/// Core Data requests background time before each write. When iOS refuses it, the write blocks its
/// thread until the app becomes active again or for 120 s before a new attempt, up to 10 times.
/// The refusals observed during background uploads last 2 s at most, so requesting this time
/// beforehand, with short retries, and keeping it during the write avoids that wait.
public struct BackgroundTime: Sendable {
    /// Requests background time. Returns the function giving it back, or nil if iOS refuses it.
    public typealias Request = @Sendable () -> (@Sendable () -> Void)?
    
    let request: Request
    let isAppActive: @Sendable () -> Bool
    let delayBetweenRequests: TimeInterval
    let maxNberOfRequests: Int
    
    /// By default, waits 5 s at most.
    public init(request: @escaping Request,
                isAppActive: @escaping @Sendable () -> Bool = { UploadVars.shared.isApplicationActive },
                delayBetweenRequests: TimeInterval = 0.25, maxNberOfRequests: Int = 21) {
        self.request = request
        self.isAppActive = isAppActive
        self.delayBetweenRequests = delayBetweenRequests
        self.maxNberOfRequests = maxNberOfRequests
    }
    
    /// Performs the work while holding background time.
    /// The work is always performed, even if iOS keeps refusing, so that no change is lost.
    func perform<T>(for name: String, _ work: () throws -> T) rethrows -> T {
        let release = secure(for: name)
        defer { release?() }
        return try work()
    }
    
    private func secure(for name: String) -> (@Sendable () -> Void)? {
        // Core Data does not wait on the main thread, which must not be blocked here either
        if Thread.isMainThread { return nil }
        
        let start = Date.now
        for rank in 1...max(1, maxNberOfRequests) {
            // iOS does not refuse background time to an active app
            if isAppActive() { return nil }
            
            if let release = request() {
                if rank > 1 {
                    DataController.logger.notice("\(name) • Background time granted after \(rank) requests in \(Self.seconds(since: start))")
                }
                return release
            }
            if rank < maxNberOfRequests {
                Thread.sleep(forTimeInterval: delayBetweenRequests)
            }
        }
        DataController.logger.notice("\(name) • Background time still refused after \(Self.seconds(since: start)), will save anyway")
        return nil
    }
    
    static func seconds(since date: Date) -> String {
        Date.now.timeIntervalSince(date).formatted(.number.precision(.fractionLength(1))) + " s"
    }
}


// MARK: - Provider
/// Keeps the way to request background time, which the app provides at launch.
/// The share extension provides none because UIApplication is not available to extensions.
public final class BackgroundTimeProvider: @unchecked Sendable {
    
    // Singleton
    public static let shared = BackgroundTimeProvider()
    
    private let lock = NSLock()
    private var storedValue: BackgroundTime?
    
    public var backgroundTime: BackgroundTime? {
        get { lock.withLock { storedValue } }
        set { lock.withLock { storedValue = newValue } }
    }
}


// MARK: - Core Data Writes
extension NSManagedObjectContext {
    /// Performs a write, i.e. a save or a batch request, while holding background time.
    /// Logs the writes which took more than a second.
    func writeWithBackgroundTime<T>(_ write: () throws -> T) throws -> T {
        let contextName = name ?? "Unnamed context"
        func timedWrite() throws -> T {
            let start = Date.now
            defer {
                if Date.now.timeIntervalSince(start) > 1 {
                    DataController.logger.notice("\(contextName) • Save blocked for \(BackgroundTime.seconds(since: start))")
                }
            }
            return try write()
        }
        guard let backgroundTime = BackgroundTimeProvider.shared.backgroundTime
        else { return try timedWrite() }
        return try backgroundTime.perform(for: contextName, timedWrite)
    }
}
