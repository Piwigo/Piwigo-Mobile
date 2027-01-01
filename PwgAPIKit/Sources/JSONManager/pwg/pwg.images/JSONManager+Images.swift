//
//  JSONManager+Images.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 27/06/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import Foundation
import PwgKit

public extension JSONManager {
    
    @concurrent
    func getIDofImage(withMD5 md5sum: String) async throws(PwgKitError) -> Int64? {
        // Prepare parameters
        let paramDict: [String : Any] = ["md5sum_list": md5sum]
        
        let pwgData = try await postRequest(withMethod: pwgImagesExist, paramDict: paramDict,
                                            jsonObjectClientExpectsToReceive: ImagesExistJSON.self,
                                            countOfBytesClientExpectsToReceive: pwgImagesExistBytes)
        
        if let imageID = pwgData.data.first(where: {$0.md5sum == md5sum})?.imageID {
            return imageID
        } else {
            return nil
        }
    }
    
    @concurrent
    /// Background tasks pass allowsCostlyNetworkAccess false so that expensive and constrained networks are not used.
    func getInfos(forID imageId: Int64,
                  allowsCostlyNetworkAccess: Bool = true) async throws(PwgKitError) -> ImageGetInfo {
        // Prepare parameters
        let paramsDict: [String : Any] = ["image_id" : imageId]

        // Launch request
        let pwgData = try await postRequest(withMethod: pwgImagesGetInfo, paramDict: paramsDict,
                                            jsonObjectClientExpectsToReceive: ImagesGetInfoJSON.self,
                                            countOfBytesClientExpectsToReceive: 50000,
                                            allowsCostlyNetworkAccess: allowsCostlyNetworkAccess)
        return pwgData.data
    }
    
    /// Returns the properties of several images with a single request, in the order of the given IDs (since Piwigo 17).
    /// - The images which do not exist, are not visible to the user or belong to no album are left out
    ///   by the server without error: compare the returned IDs with the requested ones.
    /// - The server returns error 1003 when more images are requested than it accepts
    ///   (see pwgImagesGetListContent.maxNberOfImages) and error 501 when it does not provide the method.
    /// - Background tasks pass allowsCostlyNetworkAccess false so that expensive and constrained networks are not used.
    @concurrent
    func getInfos(forIDs imageIds: [Int64], content: pwgImagesGetListContent,
                  allowsCostlyNetworkAccess: Bool = true) async throws(PwgKitError) -> [ImageGetInfo] {
        return try await getInfos(forIDs: imageIds, properties: content.properties,
                                  allowsCostlyNetworkAccess: allowsCostlyNetworkAccess)
    }
    
    /// Returns the descriptions of several images rendered by the server for the current user, by image ID (since Piwigo 17).
    @concurrent
    func getRenderedComments(forIDs imageIds: [Int64]) async throws(PwgKitError) -> [Int64 : String] {
        let imagesData = try await getInfos(forIDs: imageIds, properties: ["comment"], allowsCostlyNetworkAccess: true)
        return Dictionary(imagesData.compactMap({ data in data.id.map({ ($0, data.comment ?? "") }) }),
                          uniquingKeysWith: { first, _ in first })
    }
    
    @concurrent
    private func getInfos(forIDs imageIds: [Int64], properties: [String],
                          allowsCostlyNetworkAccess: Bool) async throws(PwgKitError) -> [ImageGetInfo] {
        // The server returns an error when the list is empty
        if imageIds.isEmpty { return [] }
        
        // Prepare parameters
        /// The IDs are sent in a single variable because PHP limits the number of variables (max_input_vars).
        let paramsDict: [String : Any] = ["image_id" : imageIds.map({ String($0) }).joined(separator: ","),
                                          "display"  : properties.joined(separator: ",")]

        // Launch request
        let pwgData = try await postRequest(withMethod: pwgImagesGetList, paramDict: paramsDict,
                                            jsonObjectClientExpectsToReceive: ImagesGetListJSON.self,
                                            countOfBytesClientExpectsToReceive: NSURLSessionTransferSizeUnknown,
                                            allowsCostlyNetworkAccess: allowsCostlyNetworkAccess)
        return pwgData.data
    }
    
    @concurrent
    func setInfos(with paramsDict: [String: Any]) async throws(PwgKitError) {
        // Prepare parameters
        let pwgData = try await postRequest(withMethod: pwgImagesSetInfo, paramDict: paramsDict,
                                            jsonObjectClientExpectsToReceive: ImagesSetInfoJSON.self,
                                            countOfBytesClientExpectsToReceive: pwgImagesSetInfoBytes)
        
        if pwgData.success == false {
            // Could not set image parameters
            throw PwgKitError.unexpectedError
        }
    }
    
    /// Gives the same properties to one or several images with a single request (several images since Piwigo 17).
    /// - The server changes nothing if one of the images does not exist or if a parameter is invalid.
    /// - Attention: The Community plugin ignores without error the images which were not added by the user.
    @concurrent
    func setInfos(with request: ImagesSetInfoRequest) async throws(PwgKitError) {
        // Prepare parameters
        /// The IDs are sent in a single variable because PHP limits the number of variables (max_input_vars).
        var paramsDict: [String : Any] = request.params
        paramsDict["image_id"] = request.imageIDs.map({ String($0) }).joined(separator: ",")
        try await setInfos(with: paramsDict)
    }
    
    @concurrent
    func setCategory(_ albumID: Int32, forImageIDs listOfImageIds: [Int64],
                     withAction action: pwgImagesSetCategoryAction) async throws(PwgKitError) {
        // Prepare parameters
        let paramsDict: [String : Any] = ["image_id"    : listOfImageIds,
                                          "category_id" : albumID,
                                          "action"      : action.rawValue,
                                          "pwg_token"   : ServerVars.shared.pwgToken]
        
        // Associated/dissociated/moved images
        _ = try await postRequest(withMethod: pwgImagesSetCategory, paramDict: paramsDict,
                                  jsonObjectClientExpectsToReceive: ImagesSetCategoryJSON.self,
                                  countOfBytesClientExpectsToReceive: pwgImagesSetCategoryBytes)
    }
    
    /// Associates an image to an album with pwg.images.setInfo, i.e. for servers older than Piwigo 14
    /// and for Community users, who are not allowed to call pwg.images.setCategory.
    /// The other albums of the image are left untouched, including those which the user cannot see.
    @concurrent
    func associateImage(withID imageID: Int64, toAlbumWithID albumID: Int32) async throws(PwgKitError) {
        let paramsDict: [String : Any] = ["image_id"            : imageID,
                                          "categories"          : String(albumID),
                                          "multiple_value_mode" : "append"]
        try await setInfos(with: paramsDict)
    }
    
    /// Dissociates an image from an album with pwg.images.setInfo, and associates it to another one if requested.
    /// The method can only replace the whole list of albums, which is therefore requested from the server
    /// because the cache may not know all of them.
    /// - Attention: The server does not return the albums which the user cannot see: the image leaves them.
    @concurrent
    func dissociateImage(withID imageID: Int64, fromAlbumWithID albumID: Int32,
                         andAssociateToAlbumWithID newAlbumID: Int32? = nil) async throws(PwgKitError) {
        let imageData = try await getInfos(forID: imageID)
        let currentIDs = (imageData.categories ?? []).compactMap({ $0.id })
        guard let albumIDs = JSONManager.albumList(from: currentIDs, removing: albumID, adding: newAlbumID)
        else { throw .missingAlbumData }
        
        let paramsDict: [String : Any] = ["image_id"            : imageID,
                                          "categories"          : albumIDs,
                                          "multiple_value_mode" : "replace"]
        try await setInfos(with: paramsDict)
    }
    
    /// List of albums expected by pwg.images.setInfo, or nil if the image would not belong to any album.
    /// The albums are separated by semicolons: a comma precedes the rank of the image in the album.
    internal static func albumList(from currentIDs: [Int32], removing albumID: Int32, adding newAlbumID: Int32?) -> String? {
        var albumIDs = Set(currentIDs.filter({ $0 > 0 }))
        albumIDs.remove(albumID)
        if let newAlbumID { albumIDs.insert(newAlbumID) }
        return albumIDs.isEmpty ? nil : albumIDs.sorted().map({ String($0) }).joined(separator: ";")
    }
    
    /// Rates an image on behalf of the current user and returns its updated rating.
    /// - The rate must be one of ServerVars.shared.rateItems and ServerVars.shared.userCanRate must be true.
    /// - The rate replaces the one already given by the user, if any. It cannot be removed.
    /// - Throws .pwgError with code 403 when the user is not allowed to rate images or when the rate is refused,
    ///   and with code 404 when the image is not accessible to the user.
    @concurrent
    @discardableResult
    func rateImage(withID imageID: Int64, rate: Int) async throws(PwgKitError) -> ImageRating {
        // Prepare parameters
        let paramsDict: [String : Any] = ["image_id" : imageID,
                                          "rate"     : rate]
        
        let pwgData = try await postRequest(withMethod: pwgImagesRate, paramDict: paramsDict,
                                            jsonObjectClientExpectsToReceive: ImagesRateJSON.self,
                                            countOfBytesClientExpectsToReceive: pwgImagesRateBytes,
                                            readsErrorReply: true)
        return pwgData.data
    }
    
    @concurrent
    func deleteImages(withID imageIDs: [Int64]) async throws(PwgKitError) {
        // Prepare parameters
        let paramsDict: [String : Any] = ["image_id"  : imageIDs,
                                          "pwg_token" : ServerVars.shared.pwgToken]
        
        _ = try await postRequest(withMethod: pwgImagesDelete, paramDict: paramsDict,
                                  jsonObjectClientExpectsToReceive: ImagesDeleteJSON.self,
                                  countOfBytesClientExpectsToReceive: 1000)
        // Images deleted successfully
        /// We may check here that the number returned matches the number of images to delete
        /// and return an error to the user.
    }
    
    @concurrent
    @discardableResult
    func processImages(withIds imageIds: [Int64], inCategory categoryId: Int32) async throws(PwgKitError) -> Int64? {
        // Prepare parameters
        if imageIds.isEmpty { return nil }
        let listOfImageIds = imageIds.compactMap({"\(NSNumber(value: $0)),"}).reduce("", +)
        let paramDict: [String : Any] = ["image_id"   : String(listOfImageIds.dropLast(1)),
                                         "pwg_token"  : ServerVars.shared.pwgToken,
                                         "category_id": "\(NSNumber(value: categoryId))"]
        
        // Empty lounge
        let pwgData = try await postRequest(withMethod: pwgImagesUploadCompleted, paramDict: paramDict,
                                            jsonObjectClientExpectsToReceive: ImagesUploadCompletedJSON.self,
                                            countOfBytesClientExpectsToReceive: 2500)
        // Successful?
        if pwgData.success == false {
            throw .emptyingLoungeFailed
        }

        // Returns the number of images which the server counts in that album once the lounge was
        // emptied, or nil when the server did not provide it.
        return pwgData.nbImages?.int64Value
    }
}
