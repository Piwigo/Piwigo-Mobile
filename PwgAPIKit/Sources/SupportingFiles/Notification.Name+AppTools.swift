//
//  Notification.Name+AppTools.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 10/08/2023.
//  © 2023—2027 Pigolabs
//

import Foundation

public extension Notification.Name {
    
    // MARK: - Uploads
    /// - Allows a backgoround task to stop the netwok monitoring
    static let pwgStopNetworkMonitoring = Notification.Name("pwgStopNetworkMonitoring")
}
