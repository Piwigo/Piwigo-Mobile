//
//  pwg.categories.getImages.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 18/09/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import Foundation
import PwgKit

public let pwgCategoriesGetImages = "pwg.categories.getImages"

/// Properties requested from the servers providing the 'display' parameter (since Piwigo 17.0.0RC1),
/// i.e. those returned by default and the description stored in the database.
/// Servers ignore this parameter with the methods which do not support it,
/// e.g. pwg.tags.getImages and pwg.users.favorites.getList of Piwigo 17.0.0RC1.
let pwgCategoriesGetImagesDisplay = "basics,comment_raw"

// MARK: Piwigo JSON Structures
public struct CategoriesGetImagesJSON: Decodable, Sendable {

    public var status: String?
    public var paging: PageData?
    public var data = [ImageGetInfo]()
    
    private enum RootCodingKeys: String, CodingKey {
        case status = "stat"
        case data = "result"
        case errorCode = "err"
        case errorMessage = "message"
    }

    private enum ResultCodingKeys: String, CodingKey {
        case paging, images
    }

    /// Tells whether the server returned the raw description of an image, which may be null
    private struct RawComment: Decodable {
        let isReturned: Bool
        
        init(from decoder: any Decoder) throws {
            isReturned = try decoder.container(keyedBy: ImageGetInfo.CodingKeys.self).contains(.commentRaw)
        }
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
//            dump(resultContainer)
            
            // Paging data
            paging = try resultContainer.decode(PageData.self, forKey: .paging)
            
            // Images data
            data = try resultContainer.decode([ImageGetInfo].self, forKey: .images)
            
            // Raw descriptions returned by the server but null are empty, those not returned remain nil
            let rawComments = try resultContainer.decode([RawComment].self, forKey: .images)
            for (index, rawComment) in rawComments.enumerated()
            where rawComment.isReturned && data[index].commentRaw == nil {
                data[index].commentRaw = ""
            }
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

public struct PageData: Decodable, Sendable
{
    // The following data is returned by pwg.categories.getImages
    public let page: Int16                  // 0
    public let perPage: Int16               // 32
    public let count: Int64                 // 232
    public let totalCount: StringOrInt?     // 443 or "443"

    public enum CodingKeys: String, CodingKey, Sendable {
        case page, perPage = "per_page"
        case count, totalCount = "total_count"
    }
    
    /// Returns the maximum number of images per request of the server deduced from the number of images
    /// per page which was requested and the one applied by the server, which reduces it silently
    static func maxNberOfImages(known: Int, requested: Int, applied: Int) -> Int {
        // Ignore meaningless values
        guard applied > 0 else { return known }
        // Reduced by the server ► This is the limit
        if applied < requested { return applied }
        // Accepted by the server ► The limit might have been raised
        return max(known, applied)
    }
    
    /// Index of the last page of an album containing the given number of images
    public static func lastPage(forNberOfImages nberOfImages: Int64, perPage: Int) -> Int {
        guard nberOfImages > 0, perPage > 0 else { return 0 }
        return Int((nberOfImages - 1) / Int64(perPage))
    }
}
