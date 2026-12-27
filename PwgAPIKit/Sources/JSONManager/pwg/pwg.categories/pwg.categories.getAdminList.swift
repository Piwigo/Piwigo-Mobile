//
//  pwg.categories.getAdminList.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 27/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import PwgKit

public let pwgCategoriesGetAdminList = "pwg.categories.getAdminList"

// MARK: Piwigo JSON Structures
public struct CategoriesGetAdminListJSON: Decodable, Sendable {

    public var status: String?
    public var data = [CategoryAdminInfo]()
    
    private enum RootCodingKeys: String, CodingKey {
        case status = "stat"
        case data = "result"
        case errorCode = "err"
        case errorMessage = "message"
    }

    private enum ResultCodingKeys: String, CodingKey {
        case categories
    }

    public init(from decoder: any Decoder) throws
    {
        // Root container keyed by RootCodingKeys
        let rootContainer = try decoder.container(keyedBy: RootCodingKeys.self)
        
        // Status returned by Piwigo
        status = try rootContainer.decodeIfPresent(String.self, forKey: .status)
        if (status == "ok")
        {
            // Result container keyed by ResultCodingKeys
            let resultContainer = try rootContainer.nestedContainer(keyedBy: ResultCodingKeys.self, forKey: .data)
            
            // Decodes categories from the data and store them in the array
            /// An error is not ignored: albums would be missing from the list without notice.
            data = try resultContainer.decode([CategoryAdminInfo].self, forKey: .categories)
        }
        else if (status == "fail")
        {
            // Retrieve Piwigo server error
            let errorCode = try rootContainer.decode(Int.self, forKey: .errorCode)
            let errorMessage = try rootContainer.decode(String.self, forKey: .errorMessage)
            let pwgError = PwgKitError.pwgError(code: errorCode, msg: errorMessage)
            let context = DecodingError.Context(codingPath: [], debugDescription: reason, underlyingError: pwgError)
            throw DecodingError.dataCorrupted(context)
        }
        else {
            // Unexpected Piwigo server error
            let pwgError = PwgKitError.unexpectedError
            let context = DecodingError.Context(codingPath: [], debugDescription: reason, underlyingError: pwgError)
            throw DecodingError.dataCorrupted(context)
        }
    }
}

/// Subset of the album data returned by pwg.categories.getAdminList
public struct CategoryAdminInfo: Decodable, Sendable {
    
    public let id: StringOrInt              // "32"
    public let upperCats: String            // "11,41,32" i.e. IDs of the parent albums followed by the ID of the album
    
    private enum CodingKeys: String, CodingKey {
        case id
        case upperCats = "uppercats"
    }
    
    /// ID of the parent album, 0 when the album is at the root
    public var parentId: Int32 {
        return upperCats.split(separator: ",").dropLast().last.flatMap({ Int32($0) }) ?? 0
    }
}
