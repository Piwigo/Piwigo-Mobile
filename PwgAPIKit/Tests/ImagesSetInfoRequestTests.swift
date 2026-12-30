//
//  ImagesSetInfoRequestTests.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 29/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import XCTest
import PwgKit
@testable import PwgAPIKit

final class ImagesSetInfoRequestTests: XCTestCase {

    private let changes: [(imageID: Int64, params: [String : String])] = [
        (5, ["author": "A"]), (3, ["author": "B"]), (9, ["author": "A"]), (1, ["author": "A", "name": ""])]

    func testImagesWithSameParametersAreGathered() {
        XCTAssertEqual(ImagesSetInfoRequest.requests(for: changes, maxNberOfImages: 500), [
            ImagesSetInfoRequest(imageIDs: [5, 9], params: ["author": "A"]),
            ImagesSetInfoRequest(imageIDs: [3], params: ["author": "B"]),
            ImagesSetInfoRequest(imageIDs: [1], params: ["author": "A", "name": ""])])
        XCTAssertTrue(ImagesSetInfoRequest.requests(for: [], maxNberOfImages: 500).isEmpty)
    }

    func testNumberOfImagesIsLimited() {
        let changes = (1...5).map { (imageID: Int64($0), params: ["level": "8"]) }
        XCTAssertEqual(ImagesSetInfoRequest.requests(for: changes, maxNberOfImages: 2).map(\.imageIDs), [[1, 2], [3, 4], [5]])
        XCTAssertEqual(ImagesSetInfoRequest.requests(for: changes, maxNberOfImages: 1).map(\.imageIDs), [[1], [2], [3], [4], [5]])
    }

    /// Several images are only accepted since Piwigo 17
    func testLimitDependsOnServer() {
        let version = ServerVars.shared.pwgVersion, limit = ServerVars.shared.maxNberOfImagesPerRequest
        defer {
            ServerVars.shared.pwgVersion = version
            ServerVars.shared.maxNberOfImagesPerRequest = limit
        }
        ServerVars.shared.maxNberOfImagesPerRequest = 60
        ServerVars.shared.pwgVersion = "16.3.0"
        XCTAssertEqual(ImagesSetInfoRequest.maxNberOfImages, 1)
        for newVersion in ["17.0.0RC2", "17.0.0", "17.1.0"] {
            ServerVars.shared.pwgVersion = newVersion
            XCTAssertEqual(ImagesSetInfoRequest.maxNberOfImages, 60)
        }
    }

    /// Latitude and longitude can only be set since Piwigo 17
    func testLocationSupportDependsOnServer() {
        let version = ServerVars.shared.pwgVersion
        defer { ServerVars.shared.pwgVersion = version }
        for (newVersion, canSetLocation) in [("", false), ("16.5.0", false), ("17.0.0RC2", true), ("17.0.0", true), ("17.1.0", true)] {
            ServerVars.shared.pwgVersion = newVersion
            XCTAssertEqual(ImagesSetInfoRequest.canSetLocation, canSetLocation, newVersion)
        }
    }

    /// Without the "replace" mode, the server would keep the current location
    func testLocationParameters() {
        XCTAssertEqual(ImagesSetInfoRequest.locationParams(latitude: 45.20612345, longitude: -5.69),
                       ["latitude": "45.206123", "longitude": "-5.690000", "single_value_mode": "replace"])
        XCTAssertEqual(ImagesSetInfoRequest.locationParams(latitude: 0, longitude: -179.9999999),
                       ["latitude": "0.000000", "longitude": "-180.000000", "single_value_mode": "replace"])
    }

    /// The server removes the location when both coordinates are empty: they must not be left out of the request
    func testParametersRemovingTheLocationAreEmpty() {
        let params = ImagesSetInfoRequest.removeLocationParams
        XCTAssertEqual(params, ["latitude": "", "longitude": "", "single_value_mode": "replace"])
    }

    /// The server changes nothing when an image is missing
    func testRequestIsSplitWhenAnImageIsMissing() {
        let request = ImagesSetInfoRequest(imageIDs: [1, 2, 3], params: ["author": "A"])
        for error in [PwgKitError.invalidStatusCode(statusCode: 404), .pwgError(code: 404, msg: "image_id not found: 2")] {
            XCTAssertEqual(request.halves(after: error)?.map(\.imageIDs), [[1], [2, 3]])
        }
        XCTAssertNil(request.halves(after: .invalidStatusCode(statusCode: 500)))
        let single = ImagesSetInfoRequest(imageIDs: [2], params: ["author": "A"])
        XCTAssertNil(single.halves(after: .invalidStatusCode(statusCode: 404)))
    }
}
