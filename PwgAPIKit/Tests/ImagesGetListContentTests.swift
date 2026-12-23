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
}
