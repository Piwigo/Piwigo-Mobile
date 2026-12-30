//
//  ImagesSetInfoRequest.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 29/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import PwgKit

/// The images which will be given the same properties by a single request to pwg.images.setInfo
/// (one image per request before Piwigo 17)
public struct ImagesSetInfoRequest: Sendable, Equatable {
    
    public let imageIDs: [Int64]
    /// Parameters of pwg.images.setInfo, without 'image_id'
    public let params: [String : String]
    
    public init(imageIDs: [Int64], params: [String : String]) {
        self.imageIDs = imageIDs
        self.params = params
    }
    
    /// Maximum number of images per request: 1 before Piwigo 17.
    /// Piwigo 17 does not limit it. The limit of pwg.images.getList is adopted so that the properties
    /// of the same images can be retrieved with a single request.
    public static var maxNberOfImages: Int {
        guard ServerVars.shared.pwgVersion.compare("17.0.0", options: .numeric) != .orderedAscending
        else { return 1 }
        return max(1, min(pwgImagesGetListContent.maxNberOfImages, ServerVars.shared.maxNberOfImagesPerRequest))
    }
    
    /// Can the server change the latitude and longitude of images?
    /// Attention: The first release candidates of Piwigo 17 ignore them without returning an error,
    /// so the coordinates returned by the server must be compared with those which were sent.
    public static var canSetLocation: Bool {
        return ServerVars.shared.pwgVersion.compare("17.0.0", options: .numeric) != .orderedAscending
    }
    
    /// Parameters giving a location to images, whether they already have one or not (since Piwigo 17).
    /// The server stores 6 decimals, i.e. about 10 cm.
    public static func locationParams(latitude: Double, longitude: Double) -> [String : String] {
        return ["latitude"          : String(format: "%.6f", latitude),
                "longitude"         : String(format: "%.6f", longitude),
                "single_value_mode" : "replace"]
    }
    
    /// Parameters removing the location of images (since Piwigo 17): both coordinates must be empty.
    public static let removeLocationParams = ["latitude" : "", "longitude" : "", "single_value_mode" : "replace"]
    
    /// Gathers the images which must be given the same parameters, in the order of the images.
    public static func requests(for changes: [(imageID: Int64, params: [String : String])],
                                maxNberOfImages: Int) -> [ImagesSetInfoRequest] {
        var orderedParams = [[String : String]]()
        var imageIDsByParams = [[String : String] : [Int64]]()
        for change in changes {
            if imageIDsByParams[change.params] == nil { orderedParams.append(change.params) }
            imageIDsByParams[change.params, default: []].append(change.imageID)
        }
        let size = max(1, maxNberOfImages)
        return orderedParams.flatMap { params in
            let imageIDs = imageIDsByParams[params] ?? []
            return stride(from: 0, to: imageIDs.count, by: size).map { start in
                ImagesSetInfoRequest(imageIDs: Array(imageIDs[start..<min(start + size, imageIDs.count)]), params: params)
            }
        }
    }
    
    /// The two requests to launch instead of this one, nil if the error does not concern some of the images only.
    /// The server changes nothing and returns error 404 when one of the images does not exist: the images
    /// are split until the missing one is alone, so that the others are updated.
    public func halves(after error: PwgKitError) -> [ImagesSetInfoRequest]? {
        guard imageIDs.count > 1 else { return nil }
        switch error {
        case .invalidStatusCode(statusCode: 404), .pwgError(code: 404, _):
            let middle = imageIDs.count / 2
            return [ImagesSetInfoRequest(imageIDs: Array(imageIDs[..<middle]), params: params),
                    ImagesSetInfoRequest(imageIDs: Array(imageIDs[middle...]), params: params)]
        default:
            return nil
        }
    }
}
