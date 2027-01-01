//
//  pwg.images.getList.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 23/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import PwgKit

/// Available since Piwigo 17.0.0RC1
public let pwgImagesGetList = "pwg.images.getList"

/// Lists of properties which can be requested with pwg.images.getList
/// The server always returns the ID of the images and ignores the properties it does not know:
/// 'added_by', 'level' and 'md5sum' are not returned by Piwigo 17.0.0RC1.
public enum pwgImagesGetListContent: Sendable {
    /// Properties not returned by pwg.categories.getImages, and the albums of the images,
    /// for the images in cache whose details are unknown
    case details
    /// All the properties returned by pwg.images.getInfo and stored in ImageGetInfo,
    /// for refreshing the images in cache
    case all
    
    /// Names of the properties requested from the server
    var properties: [String] {
        let details = ["added_by", "comment_raw", "author", "level", "tags", "rating_score", "user_rate",
                       "filesize", "md5sum", "categories", "latitude", "longitude"]
        switch self {
        case .details:
            return details
        case .all:
            return details + ["name", "comment", "hit", "file", "date_available", "date_creation",
                              "width", "height", "page_url", "element_url", "download_url", "derivatives"]
        }
    }
    
    /// Maximum number of images per request accepted by default (see $conf['ws_max_images_per_page'])
    /// 500 images represent about 180 kB with .details and 1.2 MB with .all.
    public static let maxNberOfImages = 500
    
    /// Returns the maximum number of images per request found in the message of error 1003, returned when
    /// the administrator lowered the limit, e.g. "Too many image ids, the maximum is 60" (not translated).
    /// - nberOfImages is the number of images of the refused request.
    /// - Returns nil if the message does not provide a usable limit, i.e. between 1 and nberOfImages - 1:
    ///   pwg.images.getInfo should then be called instead.
    public static func maxNberOfImages(fromErrorMessage message: String, afterRefusalOf nberOfImages: Int) -> Int? {
        guard let number = message.split(whereSeparator: { ("0"..."9").contains($0) == false }).last,
              let limit = Int(number), limit > 0, limit < nberOfImages
        else { return nil }
        return limit
    }
}

// MARK: Piwigo JSON Structures
public struct ImagesGetListJSON: Decodable, Sendable {

    public var status: String?
    public var data = [ImageGetInfo]()
    
    private enum RootCodingKeys: String, CodingKey {
        case status = "stat"
        case result = "result"
        case errorCode = "err"
        case errorMessage = "message"
    }

    private enum ResultCodingKeys: String, CodingKey {
        case images
    }
    
    public init(from decoder: any Decoder) throws
    {
        // Root container keyed by RootCodingKeys
        let rootContainer = try decoder.container(keyedBy: RootCodingKeys.self)
//        dump(rootContainer.allKeys)

        // Status returned by Piwigo
        status = try rootContainer.decodeIfPresent(String.self, forKey: .status)
        if status == "ok"
        {
            // Images data
            let resultContainer = try rootContainer.nestedContainer(keyedBy: ResultCodingKeys.self, forKey: .result)
            /// Properties are nil when they were not requested, are unknown to the server or have no value.
            /// They are not replaced with default values, which would be mistaken for data of the server.
            data = try resultContainer.decode([ImageGetInfo].self, forKey: .images)
        }
        else if status == "fail"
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
