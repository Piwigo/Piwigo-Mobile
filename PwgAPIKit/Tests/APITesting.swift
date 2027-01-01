//
//  PwgAPITesting.swift
//  PwgAPITesting
//
//  Created by Eddy Lelièvre-Berna on 28/06/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//
// See https://app.quicktype.io/?share=
//     https://jsonlint.com/?code=

import Foundation
import XCTest
import PwgKit
import PwgAPIKit

final class PwgAPITesting: XCTestCase {
    
    // MARK: - community.…
    func testCommunityCategoriesGetListDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kCommunityCategoriesGetList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CommunityCategoriesGetListJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.data.contains(where: { $0.id == 4 }))
    }
    
    func testCommunityImagesUploadCompletedDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kCommunityImagesUploadCompleted, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CommunityImagesUploadCompletedJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.data.contains(where: { $0.id?.int64Value == 51768 }))
        
        // Case of images validated at once
        let validated = Data(#"{"stat":"ok","result":{"pending":[]}}"#.utf8)
        XCTAssertEqual(try decoder.decode(CommunityImagesUploadCompletedJSON.self, from: validated).data.count, 0)
        
        // Case of a server returning integers
        let integers = Data(#"{"stat":"ok","result":{"pending":[{"id":51768,"level":16,"added_by":4,"state":"moderation_pending","notified_on":null}]}}"#.utf8)
        XCTAssertEqual(try decoder.decode(CommunityImagesUploadCompletedJSON.self, from: integers).data.first?.id?.int64Value, 51768)
        
        // Cases of a missing or unreadable list, which must not be considered as empty
        for result in [#"{}"#, #"[]"#, #"null"#, #"{"pending":null}"#, #"{"pending":"51768"}"#, #"{"pending":[51768]}"#] {
            let unreadable = Data(#"{"stat":"ok","result":\#(result)}"#.utf8)
            XCTAssertThrowsError(try decoder.decode(CommunityImagesUploadCompletedJSON.self, from: unreadable), result)
        }
    }
    
    func testCommunitySessionGetStatusDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kCommunitySessionGetStatus, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CommunitySessionGetStatusJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.realUser, "webmaster")
        XCTAssertEqual(result.uploadMethod, "pwg.categories.getAdminList")
        XCTAssertEqual(result.createAlbumRights, [5,43])
    }
    
    
    // MARK: - pwg.…
    func testPwgGetInfosDecoding() {
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgGetInfos, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        // Try decoding cleaner JSON object
        do {
            let decoder = JSONDecoder()
            let result = try decoder.decode(GetInfosJSON.self, from: data)
            
            // Return decoded object
            XCTAssertEqual(result.status, "ok")
            XCTAssertEqual(result.data[0].name, "version")
            XCTAssertEqual(result.data[0].value?.stringValue, "16.3.0")
        }
        catch let DecodingError.dataCorrupted(context) {
            // Piwigo error?
            if let pwgError = context.underlyingError as? PwgKitError {
                XCTAssertEqual(pwgError.localizedDescription, "The username and password don't match on the given web address")
            }
            else {
                XCTFail("Error returned is not a Piwigo error.")
            }
        }
        catch let error as DecodingError {
#if DEBUG
            debugPrint(error.localizedDescription)
#endif
            XCTFail("Error returned is not a Piwigo error.")
        }
        catch let error {
#if DEBUG
            debugPrint(error.localizedDescription)
#endif
            XCTFail("Error returned is not a Piwigo error.")
        }
    }
    
    
    // MARK: - pwg.categories…
    func testPwgCategoriesGetListDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgCategoriesGetList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CategoriesGetListJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.data.contains(where: { $0.id == 38 }))
        XCTAssertTrue(result.data.contains(where: { $0.commentRaw == "Which are different as explained for example here: https://northamericannature.com/what-is-the-difference-between-insects-and-spiders/" }))
    }
    
    func testPwgCategoriesAddDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgCategoriesAdd, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CategoriesAddJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data.id, 587)
    }
    
    func testPwgCategoriesSetInfoDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgCategoriesSetInfo, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CategoriesSetInfoJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.success)
    }
    
    func testPwgCategoriesMoveDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgCategoriesMove, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CategoriesMoveJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.success)
    }
    
    func testPwgCategoriesCalcOrphansDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgCategoriesCalcOrphans, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CategoriesCalcOrphansJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data?.first?.nbImagesBecomingOrphan, 8)
    }
    
    func testPwgCategoriesDeleteDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgCategoriesDelete, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CategoriesDeleteJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.success)
    }
    
    func testPwgCategoriesSetRepresentativeDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgCategoriesSetRepresentative, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CategoriesSetRepresentativeJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.success)
    }
    
    func testPwgCategoriesGetImagesDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgCategoriesGetImages, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CategoriesGetImagesJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.paging?.perPage, 100)
        XCTAssertEqual(result.paging?.totalCount?.intValue, 8)
        XCTAssertEqual(result.data.first?.isFavorite, true)
        XCTAssertEqual(result.data.first?.datePosted, "2018-08-23 19:01:39")
        XCTAssertEqual(result.data.first?.downloadUrl, "https:/action.php?id=62417&part=e&download")
        XCTAssertEqual(result.data.first?.categories?.first?.id, 2)
        XCTAssertEqual(result.data.last?.derivatives?.largeImage?.height?.intValue, 756)
    }
    
    /// The raw description is returned since Piwigo 17: null means that the image has no description
    func testPwgCategoriesGetImagesRawDescription() throws {
        let json = #"""
        {"stat":"ok","result":{"paging":{"page":0,"per_page":100,"count":3,"total_count":"3"},"images":[
         {"id":1,"comment":"Bonjour","comment_raw":"[lang=fr]Bonjour[/lang][lang=en]Hello[/lang]"},
         {"id":2,"comment":null,"comment_raw":null},
         {"id":3,"comment":"Hello"}]}}
        """#
        let result = try JSONDecoder().decode(CategoriesGetImagesJSON.self, from: Data(json.utf8))
        XCTAssertEqual(result.data.map(\.commentRaw),
                       ["[lang=fr]Bonjour[/lang][lang=en]Hello[/lang]", "", nil])
    }
    
    // MARK: - pwg.images…
    func testPwgImagesExist() {
        
        // Case of a list containing existing and non-existing images
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgImagesExist, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ImagesExistJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
    }
    
    func testPwgImagesGetInfoDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgImagesGetInfo, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ImagesGetInfoJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data.md5checksum, "3175a7347fd5d6348935ec955f52a9e3")
        XCTAssertEqual(result.data.derivatives?.largeImage?.height?.intValue, 756)
        XCTAssertEqual(result.data.commentRaw, "<!DOCTYPE html><html lang=\"fr\"><head>    <meta charset=\"UTF-8\">    <title>Exemple avec police</title>    <style>        p {            font-family: 'Comic Sans MS', cursive;            font-size: 18px;            color: #0000FF;        }    </style></head><body>    <p>Great view from Pic du Midi! Visit Piwigo.org</p></body></html>")
        XCTAssertEqual(result.data.pageUrl, "https://.../picture.php?/2")
        XCTAssertEqual(result.data.ratingScore, "3.40")
        XCTAssertEqual(result.data.userRate, 4)
        XCTAssertEqual(result.data.rates?.score, 3.4)
        XCTAssertEqual(result.data.rates?.count, 1)
        XCTAssertEqual(result.data.rates?.average, 4.0)
    }
    
    func testPwgImagesGetListDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgImagesGetList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ImagesGetListJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        /// The images are returned in the order of the requested IDs
        XCTAssertEqual(result.data.compactMap(\.id), [12, 2])
        
        let image = result.data[0]
        XCTAssertEqual(image.fileSize, 1240)
        XCTAssertEqual(image.md5checksum, "3175a7347fd5d6348935ec955f52a9e3")
        XCTAssertEqual(image.privacyLevel?.int16Value, 8)
        XCTAssertEqual(image.addedBy?.int16Value, 1)
        XCTAssertEqual(image.ratingScore, "4.50")
        XCTAssertNil(image.userRate)
        XCTAssertNil(image.rates)
        XCTAssertEqual(image.latitude?.doubleValue, 42.936681)
        XCTAssertEqual(image.categories?.compactMap(\.id), [2, 15])
        XCTAssertEqual(image.tags?.compactMap({ $0.id?.int32Value }), [438, 12])
        XCTAssertEqual(image.derivatives?.largeImage?.height?.intValue, 756)
        XCTAssertEqual(image.pageUrl, "https://.../picture.php?/12")
        
        /// Properties without value are not replaced with default ones
        let image2 = result.data[1]
        XCTAssertNil(image2.comment)
        XCTAssertNil(image2.dateCreated)
        XCTAssertNil(image2.latitude)
        XCTAssertNil(image2.ratingScore)
        XCTAssertEqual(image2.userRate, 3)
        XCTAssertEqual(image2.privacyLevel?.int16Value, 0)
        XCTAssertEqual(image2.tags?.isEmpty, true)
    }
    
    func testPwgImagesGetListDetailsDecoding() throws {
        // Response of the server when requesting pwgImagesGetListContent.details
        let json = #"""
        {"stat":"ok","result":{"images":[{
            "id":12,"comment_raw":"Great view!","author":"Eddy","filesize":1240,"rating_score":"4.50",
            "latitude":"42.936681","longitude":"0.141467","added_by":1,"level":8,
            "md5sum":"3175a7347fd5d6348935ec955f52a9e3",
            "categories":[{"id":2,"url":"https://...","page_url":"https://..."}],
            "tags":[{"id":438,"name":"archiving","url_name":"archiving","lastmodified":"2021-05-03 06:38:21",
                     "url":"https://...","page_url":"https://..."}]
        }]}}
        """#
        let result = try JSONDecoder().decode(ImagesGetListJSON.self, from: Data(json.utf8))
        
        let image = try XCTUnwrap(result.data.first)
        XCTAssertEqual(image.id, 12)
        XCTAssertEqual(image.commentRaw, "Great view!")
        XCTAssertEqual(image.fileSize, 1240)
        XCTAssertEqual(image.privacyLevel?.int16Value, 8)
        XCTAssertEqual(image.categories?.compactMap(\.id), [2])
        XCTAssertEqual(image.tags?.compactMap({ $0.id?.int32Value }), [438])
        
        /// Properties which were not requested remain unknown
        XCTAssertNil(image.title)
        XCTAssertNil(image.datePosted)
        XCTAssertNil(image.fullResPath)
        XCTAssertNil(image.derivatives)
    }
    
    /// Piwigo 17.0.0RC1 ignores the properties 'added_by', 'level' and 'md5sum'
    func testPwgImagesGetListWithoutPrivacyLevel() throws {
        let json = #"{"stat":"ok","result":{"images":[{"id":2,"filesize":980}]}}"#
        let result = try JSONDecoder().decode(ImagesGetListJSON.self, from: Data(json.utf8))
        
        XCTAssertEqual(result.data.count, 1)
        XCTAssertNil(result.data[0].privacyLevel)
        XCTAssertNil(result.data[0].md5checksum)
    }
    
    func testPwgImagesGetListWithoutImages() throws {
        // None of the requested images is accessible to the user
        let json = #"{"stat":"ok","result":{"images":[]}}"#
        let result = try JSONDecoder().decode(ImagesGetListJSON.self, from: Data(json.utf8))
        XCTAssertTrue(result.data.isEmpty)
    }
    
    func testPwgImagesGetListTooManyImages() {
        let json = #"{"stat":"fail","err":1003,"message":"Too many image ids, the maximum is 500"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(ImagesGetListJSON.self, from: Data(json.utf8))) { error in
            guard case let DecodingError.dataCorrupted(context) = error,
                  case let .pwgError(code, _) = context.underlyingError as? PwgKitError
            else { return XCTFail("Unexpected error \(error)") }
            XCTAssertEqual(code, 1003)
        }
    }
    
    func testPwgImagesSetInfoDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgImagesSetInfo, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ImagesSetInfoJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.success)
    }
    
    func testPwgImagesSetCategoryDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgImagesSetCategory, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ImagesSetCategoryJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.success)
    }
    
    func testPwgImagesUploadCompletedDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgImagesUploadCompleted, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ImagesUploadCompletedJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.nbImages?.int64Value, 3)
    }
    
    func testPwgImagesRateDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgImagesRate, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ImagesRateJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data.score, 3.87)
        XCTAssertEqual(result.data.count, 2)
        XCTAssertEqual(result.data.average, 4.5)
    }
    
    func testPwgImagesDeleteDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgImagesDelete, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ImagesDeleteJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.success, true)
    }
    
    
    // MARK: - pwg.history.…
    func testPwgSessionHistoryLogDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgHistoryLog, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(HistoryLogJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
    }
    
    
    // MARK: - pwg.session.…
    func testPwgSessionLoginDecoding() {
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgSessionLogin, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(SessionLoginJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.success, true)
        
        // Case of a non-successful request
        let nonSuccessfullLogin = "\(pwgSessionLogin)2"
        guard let url = bundle.url(forResource: nonSuccessfullLogin, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        do {
            let _ = try decoder.decode(SessionLoginJSON.self, from: data)
        }
        catch let DecodingError.dataCorrupted(context) {
            // Piwigo error?
            if let pwgError = context.underlyingError as? PwgKitError {
                XCTAssertEqual(pwgError.localizedDescription, "The username and password don't match on the given web address")
            }
            else {
                XCTFail("Error returned is not a Piwigo error.")
            }
        }
        catch let error as DecodingError {
#if DEBUG
            debugPrint(error.localizedDescription)
#endif
            XCTFail("Error returned is not a Piwigo error.")
        }
        catch let error {
#if DEBUG
            debugPrint(error.localizedDescription)
#endif
            XCTFail("Error returned is not a Piwigo error.")
        }
    }
    
    func testPwgSessionGetStatusDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgSessionGetStatus, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(SessionGetStatusJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data?.userName, "Eddy")
        XCTAssertEqual(result.data?.language, "en_UK")
        XCTAssertTrue(result.data?.saveVisits ?? false)
        XCTAssertTrue((result.data?.imageSizes ?? []).contains("3xlarge"))
        XCTAssertEqual(result.data?.canRate, false)
        XCTAssertEqual(result.data?.rateItems?.map({ $0.intValue }), [1, 2, 3, 4, 5])
    }
    
    func testPwgSessionLogoutDecoding() {
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgSessionLogout, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        do {
            let result = try decoder.decode(SessionLogoutJSON.self, from: data)
            
            XCTAssertEqual(result.status, "ok")
            XCTAssertEqual(result.success, true)
        }
        catch let DecodingError.dataCorrupted(context) {
            // Piwigo error?
            if let pwgError = context.underlyingError as? PwgKitError {
#if DEBUG
                debugPrint(pwgError.localizedDescription)
#endif
            }
            else {
                XCTFail("Error returned is not a Piwigo error.")
            }
        }
        catch let error as DecodingError {
#if DEBUG
            debugPrint(error.localizedDescription)
#endif
            XCTFail("Error returned is not a Piwigo error.")
        }
        catch let error {
#if DEBUG
            debugPrint(error.localizedDescription)
#endif
            XCTFail("Error returned is not a Piwigo error.")
        }
    }
    
    
    // MARK: - pwg.tags…
    func testPwgTagsGetListDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgTagsGetList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(TagJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data[1].id?.intValue, 14)
        XCTAssertEqual(result.data[2].counter, 9)
    }
    
    func testPwgTagsGetAdminListDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgTagsGetAdminList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(TagJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data[0].id?.intValue, 1)
        XCTAssertEqual(result.data[2].name, "Piwigo")
    }
    
    func testPwgTagsGetAdminList2Decoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: "pwg.tags.getAdminList2", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(TagJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data[0].id?.intValue, 254)
        XCTAssertEqual(result.data[2].name, "Ahmet Akkaya")
    }
    
    func testPwgTagsAddDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgTagsAdd, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(TagAddJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data.id, 26)
    }
    
    
    // MARK: - pwg.users…
    func testPwgUsersGetList() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgUsersGetList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(UsersGetListJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.paging?.perPage, 100)
        XCTAssertEqual(result.paging?.count, 8)
        XCTAssertEqual(result.users.first?.userName, "Eddy")
        XCTAssertEqual(result.users.first?.showNberOfComments?.boolValue, false)
        XCTAssertEqual(result.users.last?.lastVisitFromHistory?.boolValue, false)
    }
    
    func testPwgUsersFavoritesGetList() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgUsersFavoritesGetList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(CategoriesGetImagesJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.paging?.perPage, 2)
        XCTAssertEqual(result.paging?.count, 40)
        XCTAssertEqual(result.data.first?.datePosted, "2018-08-23 19:28:43")
        XCTAssertEqual(result.data.last?.derivatives?.largeImage?.height?.intValue, 670)
    }
    
    func testPwgUsersFavoritesAddDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: "pwg.users.favorites.addRemove", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(FavoritesAddRemoveJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
    }
    
    
    // MARK: - pwg.groups…
    func testPwgGroupsGetList() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: pwgGroupsGetList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(GroupsGetListJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.paging?.perPage, 100)
        XCTAssertEqual(result.paging?.count, 3)
        XCTAssertEqual(result.groups.first?.name, "Group")
        XCTAssertEqual(result.groups.first?.isDefault?.boolValue, false)
        XCTAssertEqual(result.groups.first?.nbUsers?.intValue, 2)
        XCTAssertEqual(result.groups.last?.lastModified, "2025-02-16 17:39:07")
    }
    
    
    // MARK: - reflection.…
    func testReflectionGetMethodListDecoding() {
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kReflectionGetMethodList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        // Is this a valid JSON object?
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ReflectionGetMethodListJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertEqual(result.data[0], kCommunityCategoriesGetList)
        XCTAssertEqual(result.data[1], kCommunityImagesUploadCompleted)
    }
    
    
    // MARK: - sharealbum.…
    func testShareAlbumGetListDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kShareAlbumGetList, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumGetListJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.data.contains(where: { $0.pwgID?.int16Value == 2 }))
        XCTAssertTrue(result.data.contains(where: { $0.catID?.int32Value == 43 }))
        XCTAssertTrue(result.data.contains(where: { $0.name == "People" }))
    }
    
    func testShareAlbumGetShareableDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kShareAlbumGetShareable, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumGetShareableJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.data.contains(where: { $0.catID?.int32Value == 5 }))
        XCTAssertTrue(result.data.contains(where: { $0.name == "Sub-album" }))
    }
    
    func testShareAlbumCreateDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kShareAlbumCreate, withExtension: "json"),
            let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumCreateJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertFalse(result.isAlreadyShared)
        XCTAssertEqual(result.data?.catID?.int32Value, 28)
        XCTAssertEqual(result.data?.shareCode, "hvtEixyxCmqF")
    }
    
    func testShareAlbumGetInfoDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kShareAlbumgetInfo, withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumGetInfoJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.isShared)
        XCTAssertEqual(result.data?.catID?.int32Value, 28)
        XCTAssertEqual(result.data?.name, "Artistics")
        XCTAssertEqual(result.data?.createdBy?.int16Value, 1)
    }
    
    func testShareAlbumRenewDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kShareAlbumRenew, withExtension: "json"),
            let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumRenewJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.isShared)
        XCTAssertEqual(result.data?.catID?.int32Value, 23)
        XCTAssertEqual(result.data?.shareCode, "nemaacwahggh")
    }
    
    func testShareAlbumCancelDecoding() {
        
        // Case of a successful request
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: kShareAlbumCancel, withExtension: "json"),
            let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumCancelJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "ok")
        XCTAssertTrue(result.success)
    }
    
    func testShareAlbumGetInfoOfAlbumNotShared() {
        
        // Case of an album which is not shared
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: "sharealbum.notShared", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        // An album which is not shared should not be reported as an error
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumGetInfoJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "fail")
        XCTAssertFalse(result.isShared)
        XCTAssertNil(result.data)
    }
    
    func testShareAlbumRenewOfAlbumNotShared() {
        
        // Case of an album which is not shared
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: "sharealbum.notShared", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        // An album which is not shared should not be reported as an error
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumRenewJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "fail")
        XCTAssertFalse(result.isShared)
        XCTAssertNil(result.data)
    }
    
    func testShareAlbumCancelOfAlbumNotShared() {
        
        // Case of an album which is not shared
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: "sharealbum.notShared", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        // An album which is not shared should not be reported as an error
        /// The album is not shared any more, i.e. the expected result is achieved.
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumCancelJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "fail")
        XCTAssertTrue(result.success)
    }
    
    func testShareAlbumCreateOfAlbumAlreadyShared() {
        
        // Case of an album which is already shared
        let bundle = Bundle.module
        guard let url = bundle.url(forResource: "sharealbum.alreadyShared", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            XCTFail("Could not load resource file")
            return
        }
        
        // An album which is already shared should not be reported as an error
        /// The share URL should then be retrieved with sharealbum.getInfo.
        let decoder = JSONDecoder()
        guard let result = try? decoder.decode(ShareAlbumCreateJSON.self, from: data) else {
            XCTFail()
            return
        }
        
        XCTAssertEqual(result.status, "fail")
        XCTAssertTrue(result.isAlreadyShared)
        XCTAssertNil(result.data)
    }
}
