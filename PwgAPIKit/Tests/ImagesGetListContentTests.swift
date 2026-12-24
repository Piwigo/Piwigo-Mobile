//
//  ImagesGetListContentTests.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 23/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import XCTest
import PwgKit
@testable import PwgAPIKit

final class ImagesGetListContentTests: XCTestCase {

    /// The server ignores unknown names without error: a typo would go unnoticed
    func testPropertiesAreDecodedByImageGetInfo() {
        for content in [pwgImagesGetListContent.details, .all] {
            for property in content.properties {
                XCTAssertNotNil(ImageGetInfo.CodingKeys(rawValue: property), property)
            }
            XCTAssertEqual(Set(content.properties).count, content.properties.count)
        }
    }

    func testDetailsAreIncludedInAllProperties() {
        let details = Set(pwgImagesGetListContent.details.properties)
        XCTAssertTrue(details.isStrictSubset(of: pwgImagesGetListContent.all.properties))
        XCTAssertFalse(details.contains("derivatives"))
    }

    /// Error returned by the server when too many images are requested
    func testLimitIsReadFromError1003() throws {
        let json = #"{"stat":"fail","err":1003,"message":"Too many image ids, the maximum is 60"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(ImagesGetListJSON.self, from: Data(json.utf8))) { error in
            guard case DecodingError.dataCorrupted(let context) = error,
                  let pwgError = context.underlyingError as? PwgKitError,
                  case .pwgError(code: 1003, let message) = pwgError
            else { return XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(pwgImagesGetListContent.maxNberOfImages(fromErrorMessage: message, afterRefusalOf: 500), 60)
            XCTAssertEqual(pwgImagesGetListContent.maxNberOfImages(fromErrorMessage: message, afterRefusalOf: 61), 60)
        }
    }

    /// The number of images per page is silently reduced by the methods returning pages of images
    func testLimitIsDeducedFromPagingData() {
        // Reduced by the server
        XCTAssertEqual(PageData.maxNberOfImages(known: 500, requested: 500, applied: 200), 200)
        XCTAssertEqual(PageData.maxNberOfImages(known: 200, requested: 100, applied: 60), 60)
        // Limit raised by the administrator but still lower than the requested number
        XCTAssertEqual(PageData.maxNberOfImages(known: 60, requested: 500, applied: 200), 200)
        // Accepted by the server
        XCTAssertEqual(PageData.maxNberOfImages(known: 200, requested: 500, applied: 500), 500)
        XCTAssertEqual(PageData.maxNberOfImages(known: 500, requested: 100, applied: 100), 500)
        XCTAssertEqual(PageData.maxNberOfImages(known: 200, requested: 100, applied: 100), 200)
        // Meaningless
        XCTAssertEqual(PageData.maxNberOfImages(known: 500, requested: 100, applied: 0), 500)
    }

    /// All images of an album must be covered whatever the number of images per page
    func testLastPage() {
        XCTAssertEqual(PageData.lastPage(forNberOfImages: 300, perPage: 100), 2)
        XCTAssertEqual(PageData.lastPage(forNberOfImages: 300, perPage: 60), 4)
        XCTAssertEqual(PageData.lastPage(forNberOfImages: 301, perPage: 60), 5)
        XCTAssertEqual(PageData.lastPage(forNberOfImages: 1, perPage: 60), 0)
        XCTAssertEqual(PageData.lastPage(forNberOfImages: 0, perPage: 60), 0)
        XCTAssertEqual(PageData.lastPage(forNberOfImages: 3018, perPage: 1), 3017)
    }

    func testLowestLimit() {
        let message = "Too many image ids, the maximum is 1"
        XCTAssertEqual(pwgImagesGetListContent.maxNberOfImages(fromErrorMessage: message, afterRefusalOf: 500), 1)
        XCTAssertEqual(pwgImagesGetListContent.maxNberOfImages(fromErrorMessage: message, afterRefusalOf: 2), 1)
    }

    /// The same images must not be requested again and again: pwg.images.getInfo is then called
    func testUnusableLimits() {
        for message in ["", "Too many image ids", "Too many image ids, the maximum is ",
                        "Too many image ids, the maximum is 0",         // No image accepted
                        "Too many image ids, the maximum is 500",       // Refused although within the limit
                        "Too many image ids, the maximum is 99999999999999999999"] {
            XCTAssertNil(pwgImagesGetListContent.maxNberOfImages(fromErrorMessage: message, afterRefusalOf: 500), message)
        }
    }
}
