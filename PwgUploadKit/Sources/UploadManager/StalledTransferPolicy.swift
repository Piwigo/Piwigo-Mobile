//
//  StalledTransferPolicy.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation

/// Decides when the transfers of the background session are restarted because none of them progresses.
///
/// The response of the server may be lost with the connection. iOS then waits for more than two minutes
/// before sending the request again, but stops the continued background task after about 40 to 60 s
/// without progress.
struct StalledTransferPolicy {
    
    /// The server usually replies within 10 s, and rarely needs more than 17 s.
    static let initialPause: TimeInterval = 25
    
    /// The app was suspended or busy if more time elapsed between two checks. The activity of the
    /// transfers may then not have been reported yet.
    static let maxIntervalBetweenChecks: TimeInterval = 5
    
    private var pause = Self.initialPause
    private var dateOfLastCheck: Date?
    private var dateOfReference = Date.distantPast
    
    /// Returns true when it is time to restart the transfers. The pause doubles after each restart
    /// which was not followed by any activity.
    mutating func shouldRestart(dateOfLastActivity: Date, at date: Date) -> Bool {
        defer { dateOfLastCheck = date }
        if dateOfLastActivity > dateOfReference {
            dateOfReference = dateOfLastActivity
            pause = Self.initialPause
        }
        guard let lastCheck = dateOfLastCheck,
              date.timeIntervalSince(lastCheck) <= Self.maxIntervalBetweenChecks
        else {
            dateOfReference = date
            return false
        }
        guard date.timeIntervalSince(dateOfReference) >= pause else { return false }
        dateOfReference = date
        pause *= 2
        return true
    }
}


/// Pauses before searching for an image whose last chunk was sent, but which was not returned by the server.
/// The file must not be transferred again as long as the server may be creating the image.
struct ImageSearchPolicy {
    
    /// The server lists all chunks when another request is merging them, and only
    /// the last one when they were already merged.
    static func pauses(uploadedChunks: Set<Int>, chunks: Int) -> [TimeInterval] {
        let isBeingMerged = chunks > 0 && uploadedChunks.isSuperset(of: Set(1...max(1, chunks)))
        return isBeingMerged ? [2, 4, 8, 15, 30] : [0, 2, 4, 8]
    }
}
