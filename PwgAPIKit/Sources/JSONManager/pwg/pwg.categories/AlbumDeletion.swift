//
//  AlbumDeletion.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 23/12/2022.
//  © 2022—2027 Pigolabs
//

import Foundation

public enum pwgAlbumDeletionMode: Sendable {
    case none, orphaned, all
}

extension pwgAlbumDeletionMode {
    public var pwgArg: String {
        switch self {
        case .none:
            return "no_delete"
        case .orphaned:
            return "delete_orphans"
        case .all:
            return "force_delete"
        }
    }
}
