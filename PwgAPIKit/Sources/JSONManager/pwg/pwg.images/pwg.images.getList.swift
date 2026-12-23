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

/// Default maximum number of images per request, see $conf['ws_max_images_per_page']
public let pwgImagesGetListMaxCount = 500

/// Fields to be returned by the server, i.e. those of pwg.images.getInfo stored in ImageGetInfo.
/// The server returns neither the details nor the tags by default, and ignores the fields it does not know:
/// 'added_by', 'level' and 'md5sum' are not returned by Piwigo 17.0.0RC1.
let pwgImagesGetListDisplay = [
    "id", "width", "height", "hit", "file", "name", "comment", "comment_raw",
    "date_creation", "date_available", "author", "filesize", "rating_score",
    "latitude", "longitude", "added_by", "level", "md5sum",
    "page_url", "element_url", "download_url", "derivatives", "categories", "tags"
].joined(separator: ",")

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
            let images = try resultContainer.decode([ImageGetInfo].self, forKey: .images)
            
            // Adopt default values when data are not provided
            data = images.map { image in
                var fixedImage = image
                fixedImage.fixingUnknowns()
                /// An unknown privacy level must not be replaced with "everybody"
                fixedImage.privacyLevel = image.privacyLevel
                return fixedImage
            }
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
