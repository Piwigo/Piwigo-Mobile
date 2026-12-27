//
//  JSONManager+Community.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 27/06/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import os
import Foundation
import PwgKit

public extension JSONManager {
    @concurrent
    func getCommunityAlbums(inParentWithId parentId: Int32,
                            recursively: Bool = false) async throws(PwgKitError) -> [CategoryGetInfo] {
        #if DEBUG
        debugPrint("••> Fetch Community albums in parent with ID: \(parentId)")
        #endif
        // Prepare parameters
        let paramsDict: [String : Any] = ["cat_id"    : parentId,
                                          "recursive" : recursively]
        
        let pwgData = try await JSONManager.shared.postRequest(withMethod: kCommunityCategoriesGetList, paramDict: paramsDict,
                                                               jsonObjectClientExpectsToReceive: CommunityCategoriesGetListJSON.self,
                                                               countOfBytesClientExpectsToReceive: NSURLSessionTransferSizeUnknown)
        return pwgData.data
    }
    
    @concurrent
    func communityGetStatus(_ userData: inout UserProperties) async throws(PwgKitError) {
        JSONManager.logger.notice("Session: getting Community status…")
        // Launch request
        let pwgData = try await postRequest(withMethod: kCommunitySessionGetStatus, paramDict: [:],
                                            jsonObjectClientExpectsToReceive: CommunitySessionGetStatusJSON.self,
                                            countOfBytesClientExpectsToReceive: kCommunitySessionGetStatusBytes)
        // User's status
        guard pwgData.realUser.isEmpty == false,
              let userStatus = pwgUserStatus(rawValue: pwgData.realUser)
        else {
            throw .unknownUserStatus
        }
        userData.status = userStatus.rawValue
        
        // IDs of albums in which the user can create sub-albums
        if let createAlbumRights = pwgData.createAlbumRights {
            let albumIDs = createAlbumRights.compactMap({"\($0)"}).joined(separator: ",")
            userData.createAlbumRights = albumIDs
        }
        else {
            userData.createAlbumRights = nil
        }
    }
    
    /**
     When the Community plugin is installed (v2.9+) on the server,
     one must inform the moderator that a number of images have been uploaded.
     This informs the moderator that uploaded images are waiting for a validation.
     Returns the IDs of the images pending moderation. The images validated at once
     (user with high trust in that album) are not listed by the server.
     */
    @concurrent
    func moderateImages(withIds imageIds: String, inCategory categoryId: Int32) async throws(PwgKitError) -> Set<Int64> {
        // Prepare parameters
        let paramDict: [String : Any] = ["image_id": imageIds,
                                         "pwg_token": ServerVars.shared.pwgToken,
                                         "category_id": "\(NSNumber(value: categoryId))"]
        
        // Moderate uploaded images
        let pwgData = try await postRequest(withMethod: kCommunityImagesUploadCompleted, paramDict: paramDict,
                                            jsonObjectClientExpectsToReceive: CommunityImagesUploadCompletedJSON.self,
                                            countOfBytesClientExpectsToReceive: 1000)
        
        // Return the IDs of the images pending moderation
        /// A listed image is considered as pending unless the server tells that it is validated.
        var pendingIDs = Set<Int64>()
        for pendingData in pwgData.data where pendingData.state != "validated" {
            /// An image which cannot be identified must not be taken for a validated one.
            guard let imageID = pendingData.id?.int64Value
            else { throw .unexpectedData }
            pendingIDs.insert(imageID)
        }
        return pendingIDs
    }
}
