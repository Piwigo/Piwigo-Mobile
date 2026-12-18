//
//  PwgScreenshots.swift
//  PwgScreenshots
//
//  Created by Eddy Lelièvre-Berna on 25/08/2018.
//  Copyright © 2018 Piwigo.org. All rights reserved.
//

import XCTest
import UIKit

final class PwgScreenshots: XCTestCase {
    
    // Runs on the main actor so that the app is launched before the test method starts
    @MainActor
    override func setUp() async throws {
        try await super.setUp()

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // UI tests must launch the application that they test. Doing this in setup will make sure it happens for each test method.
        let app = XCUIApplication()
        setupSnapshot(app, waitForAnimations: false)
        app.launch()

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
        XCUIDevice.shared.orientation = UIDeviceOrientation.portrait
    }
    
    override func tearDown() {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
        super.tearDown()
    }
    
    // MARK: - Prepare Screenshots
    @MainActor
    func testScreenshots() {
        // Use recording to get started writing UI tests.
        // Use XCTAssert and related functions to verify your tests produce the correct results.
        let app = XCUIApplication()
        let deviceType = UIDevice().modelName
        sleep(3)
        
        // Force an album fetch
        let albumCollection = app.collectionViews["org.piwigo.albumCollectionView"]
        _ = albumCollection.waitForExistence(timeout: 10)
        albumCollection.pullToRefresh()
        sleep(3)
        
        // MARK: Screenshot #1
        // Open Discover menu on mediuam/large display
//        if ["iPhone SE (1st generation)", "iPhone SE (3rd generation)"].contains(deviceType) == false {
//            app.buttons["discover"].firstMatch.tap()
//            sleep(2);
//            if duoFoldedOrOtherDevice {
//                snapshot("01")
//            }
//        } else {
//            if duoFoldedOrOtherDevice {
//                snapshot("01")
//            }
//        }
        
        
        // MARK: Screenshot #2
        // Map of image groups
//        if ["iPhone SE (1st generation)", "iPhone SE (3rd generation)"].contains(deviceType) {
//            app.buttons["discover"].firstMatch.tap()
//        }
//        app.buttons["Map"].tap()
//        sleep(3);
//        if #unavailable(iOS 26) {
//            sleep(2)
//        }
//        if duoFoldedOrOtherDevice {
//            snapshot("02")
//        }
        
        // Return to root album
//        if deviceType.hasPrefix("iPhone") {
//            if #unavailable(iOS 26) {
//                app.navigationBars.buttons.element(boundBy: 0).tap()
//            } else {
//                app.buttons["BackButton"].firstMatch.tap()
//            }
//        } else {
//            app.navigationBars.buttons.element(boundBy: 0).tap()
//        }
        
        
        // MARK: Screenshot #3
        // Image collection with albums at top
        app.collectionViews["org.piwigo.albumCollectionView"].children(matching: .cell).element(boundBy: 2).tap()
        sleep(2);
        var swipeCount = 0
        if deviceType.hasPrefix("iPhone") {
            // With album description
            //            app.collectionViews.children(matching: .cell).element(boundBy: 2).swipeUp()
            //            sleep(2);
            
            // Without album description
            switch deviceType {
            case "iPhone SE (1st generation)":                          // 4-inch
                swipeCount = 2
            case "iPhone SE (3rd generation)":                          // 4.7-inch
                swipeCount = 2
            case "iPhone 8 Plus":                                       // 5.5-inch
                swipeCount = 2
            case "iPhone 13 Pro":                                       // Wiki
                swipeCount = 2
            case "iPhone 17e":                                          // 6.1-inch
                swipeCount = 2
            case "iPhone 18 Pro":                                       // 6.3-inch
                swipeCount = 2
            case "iPhone 14 Plus":                                      // 6.5-inch
                swipeCount = 2
            case "iPhone Air":                                          // 6.7-inch
                swipeCount = 2
            case "iPhone Duo":
                swipeCount = 2
            default:
                preconditionFailure("Unmanaged model")
            }
        }
        for _ in 0..<swipeCount {
            app.collectionViews["org.piwigo.albumCollectionView"].firstMatch.swipeUp(velocity: 200)
            sleep(1)
        }
//        if duoFoldedOrOtherDevice {
//            snapshot("03")
//        }
        
        // MARK: Screenshot #4
        // Fullscreen Image with Action menu
        // https://developer.apple.com/help/app-store-connect/reference/screenshot-specifications
        if duoFoldedOrOtherDevice(app, deviceType) {
            app.collectionViews["org.piwigo.albumCollectionView"].cells["Clos de Vougeot"].tap()
        } else {
            app.collectionViews["org.piwigo.albumCollectionView"].cells["Clos de Vougeot - Cour"].tap()
        }
        sleep(1)
        var image = app.scrollViews.scrollViews.images.firstMatch
        if #available(iOS 18.0, *) {
            image = app.scrollViews.scrollViews.images.firstMatch
        } else {
            image = app.scrollViews.images.firstMatch
        }
        switch deviceType {
        case "iPhone SE (1st generation)":                          // 4-inch
            image.pinch(withScale: 1.1, velocity: 2.0)
            sleep(1)
            image.tap()
        case "iPhone SE (3rd generation)":                          // 4.7-inch
            image.pinch(withScale: 1.6, velocity: 2.0)
            sleep(1)
            image.tap()
        case "iPhone 8 Plus":                                       // 5.5-inch
            image.pinch(withScale: 1.18, velocity: 2.0)
            sleep(1)
            image.tap()
        case "iPhone 17e":                                          // 6.1-inch
            image.pinch(withScale: 1.69, velocity: 1)
            sleep(1)
            image.tap()
        case "iPhone 13 Pro":                                       // Wiki
            image.pinch(withScale: 1.69, velocity: 2.0)
            sleep(1)
            image.tap()
        case "iPhone 18 Pro":                                       // 6.3-inch
            image.pinch(withScale: 1.75, velocity: 2.0)
            sleep(1)
            image.tap()
        case "iPhone 14 Plus":                                      // 6.5-inch
            image.pinch(withScale: 1.75, velocity: 2.0)
            sleep(1)
            image.tap()
        case "iPhone Air":                                          // 6.9-inch
            image.pinch(withScale: 1.75, velocity: 2.0)
            sleep(1)
            image.tap()
        case "iPhone Duo":
            image.pinch(withScale: 1.18, velocity: 2.0)
            if !isDuoFolded(app) {
                image.swipeDown(velocity: 100)
            }
            sleep(1)
            image.tap()
        case "iPad Pro 9.7-inch (Wi-Fi + Cellular)":                // 9.7-inch
            break
        case "iPad Pro 10.5 inch (Wi-Fi)":                          // 10.5-inch
            break
        case "iPad Pro 11-inch (M5) (Wi-Fi + Cellular)":            // 11-inch
            // pinch not working with iOS 26.5, done by app in DEBUG mode
//            image.pinch(withScale: 1.15, velocity: 2.0)
//            sleep(1)
            image.tap()
            break
        case "iPad Pro 12.9-inch (2nd generation) (Wi-Fi)":         // 12.9-inch
            break
        case "iPad Pro 13-inch (M5) (Wi-Fi + Cellular)":            // 13-inch
            break
        default:
            preconditionFailure("Unmanaged model")
        }
        sleep(2)                        // Leave time for animation
        if ["iPhone SE (1st generation)", "iPhone SE (3rd generation)"].contains(deviceType) == false {
            app.buttons["actions"].firstMatch.tap()
        }
        if duoUnfoldedOrOtherDevice(app, deviceType) {
            snapshot("04")
        }
        
        // Dismiss "Action" menu
        if ["iPhone SE (1st generation)", "iPhone SE (3rd generation)"].contains(deviceType) == false {
            app.buttons["Edit Parameters"].firstMatch.tap()
            sleep(1)                        // Leave time for animation
            app.buttons["cancelEdit"].tap()
            sleep(1)                        // Leave time for animation
        }
        
        // Return to album
        if deviceType == "iPhone Duo" {
            app.toolbars["Toolbar"].buttons["BackButton"].tap()
        } else {
            app.navigationBars["ImageViewNav"].buttons["back"].tap()
        }
        sleep(2)                        // Leave time for animation
        
        
        // MARK: Screenshot #5
        // Modify Parameters view with Action menu
//        app.collectionViews["org.piwigo.albumCollectionView"].cells["Hotel de Coimbra"].tap()
//        sleep(2)
//        if #available(iOS 18.0, *) {
//            image = app.scrollViews.scrollViews.images.firstMatch
//        } else {
//            image = app.scrollViews.images.firstMatch
//        }
//        switch deviceType {
//        case "iPhone Duo":
//            image.pinch(withScale: 1.18, velocity: 2.0)
//            sleep(1)
//            image.tap()
//        case let str where str.contains("iPhone"):
//            break
//        case "iPad Pro 9.7-inch (Wi-Fi + Cellular)":                // 9.7-inch
//            break
//        case "iPad Pro 10.5 inch (Wi-Fi)":                          // 10.5-inch
//            break
//        case "iPad Pro 11-inch (M5) (Wi-Fi + Cellular)":            // 11-inch
            // pinch not working with iOS 26.5, done by app in DEBUG mode
//            image.pinch(withScale: 1.15, velocity: 2.0)
//            sleep(1)
//            image.tap()
//            image.tap()
//            break
//        case "iPad Pro 12.9-inch (2nd generation) (Wi-Fi)":         // 12.9-inch
//            break
//        case "iPad Pro 13-inch (M5) (Wi-Fi + Cellular)":            // 13-inch
//            break
//        default:
//            preconditionFailure("Unmanaged model")
//        }
//        sleep(1)                        // Leave time for animation
//        app.buttons["actions"].firstMatch.tap()
//        app.buttons["Edit Parameters"].firstMatch.tap()
//        sleep(2)                        // Leave time for animation
//        if duoFoldedOrOtherDevice {
//            snapshot("05")
//        }
        
        // Dismiss "Properties" view
//        app.buttons["cancelEdit"].tap()
//        sleep(2)                        // Leave time for animation
//        if deviceType == "iPhone Duo" {
//            app.toolbars["Toolbar"].buttons["BackButton"].tap()
//        } else {
//            app.navigationBars["ImageViewNav"].buttons["back"].tap()
//        }
//        sleep(2)                        // Leave time for animation

        // Scroll until image "Charles Chaplin" is hittable
        let collection = app.collectionViews["org.piwigo.albumCollectionView"]
        collection.scrollUp(toReveal: collection.cells["Charles Chaplin"])

        
        // MARK: Screenshot #6
        // Show metadata of image
        collection.cells["Erice - 012"].tap()
        sleep(2)
        if deviceType.hasPrefix("iPhone") {
            collection.firstMatch.swipeUp()
        } else {
            app.navigationBars["ImageViewNav"].buttons["info"].firstMatch.tap()
        }
        sleep(4)                        // Leave time for loading map
        if duoUnfoldedOrOtherDevice(app, deviceType) {
            snapshot("06")
        }
        
        // Return to album view
        if deviceType == "iPhone Duo" {
            if isDuoFolded(app) {
                app.toolbars["Toolbar"].buttons["info"].firstMatch.tap()
            } else {
                // Tap the image of the scroll view which contains one
                let imageScrollView = app.scrollViews.allElementsBoundByIndex.first { $0.images.count > 0 }
                XCTAssertNotNil(imageScrollView, "No scroll view contains an image")
                imageScrollView?.images.firstMatch.tap()
            }
            app.toolbars["Toolbar"].buttons["BackButton"].tap()
        } else {
            if #unavailable(iOS 26) {
                if deviceType.hasPrefix("iPhone") {
                    app.toolbars.buttons["info"].firstMatch.tap()
                } else {
                    app.navigationBars["ImageViewNav"].buttons["info"].tap()
                }
            } else {
                app.buttons["info"].firstMatch.tap()
            }
            app.navigationBars["ImageViewNav"].buttons["back"].tap()
        }
        sleep(2)                        // Leave time for animation
        
        // Scroll quickly to the bottom
        switch deviceType {
        case "iPhone SE (1st generation)",                          // 4-inch
             "iPhone SE (3rd generation)",                          // 4.7-inch
             "iPhone 8 Plus",                                       // 5.5-inch
             "iPhone 17e",                                          // 6.1-inch
             "iPhone 18 Pro",                                       // 6.3-inch
             "iPhone 14 Plus",                                      // 6.5-inch
             "iPhone Air",                                          // 6.9-inch
             "iPhone Duo":
            swipeCount = 2
        case "iPad Pro 9.7-inch (Wi-Fi + Cellular)":                // 9.7-inch
            swipeCount = 2
        case "iPad Pro 10.5 inch (Wi-Fi)":                          // 10.5-inch
            swipeCount = 2
        case "iPad Pro 11-inch (M5) (Wi-Fi + Cellular)":            // 11-inch
            swipeCount = 2
        case "iPad Pro 12.9-inch (2nd generation) (Wi-Fi)":         // 12.9-inch
            swipeCount = 2
        case "iPad Pro 13-inch (M5) (Wi-Fi + Cellular)":            // 13-inch
            swipeCount = 2
        default:
            preconditionFailure("Unmanaged model")
        }
        for _ in 0..<swipeCount {
            app.collectionViews["org.piwigo.albumCollectionView"].firstMatch.swipeUp(velocity: .fast)
            sleep(1)
        }
        sleep(1)
        
        
        // MARK: Screenshot #7
        // Show album view options
        if deviceType == "iPhone Duo" {
            app.toolbars["Toolbar"].buttons["select"].tap()
        } else {
            app.navigationBars.buttons["select"].tap()
        }
        sleep(1)                        // Leave time for animation
        if duoFoldedOrOtherDevice(app, deviceType) {
            snapshot("07")
        }
        
        // Close select menu
        app.buttons["selectPhotos"].tap()
        sleep(1)
        app.buttons["Cancel"].tap()
        sleep(1)

        
        // MARK: Screenshot #8
        // Show recent images with upload parameters
//        if #unavailable(iOS 26) {
//            app.buttons["add"].tap()
//        }
//        sleep(3)                        // Leave time for animation
//        app.buttons["org.piwigo.addImages"].tap()
//        sleep(1)                        // Leave time for animation
//        app.tables.children(matching: .cell).matching(identifier: "Recent").element.tap()
//        sleep(1)                        // Leave time for animation
//        let images = app.collectionViews.matching(identifier: "CameraRoll").children(matching: .cell)
//        if deviceType.hasPrefix("iPhone") {
//            images.element(boundBy: 0).children(matching: .other).element.swipeDown()
//        }
//        images.element(boundBy: 0).children(matching: .other).element.tap()
//        images.element(boundBy: 1).children(matching: .other).element.tap()
//        images.element(boundBy: 2).children(matching: .other).element.tap()
//        images.element(boundBy: 3).children(matching: .other).element.tap()
//        images.element(boundBy: 4).children(matching: .other).element.tap()
//        images.element(boundBy: 5).children(matching: .other).element.tap()
//        images.element(boundBy: 6).children(matching: .other).element.tap()
//        images.element(boundBy: 8).children(matching: .other).element.tap()
//        app.buttons["org.piwigo.upload.images.upload"].tap()
//        sleep(1)
//        if duoFoldedOrOtherDevice {
//            snapshot("08")
//        }
        
        
        // MARK: Screenshot #9
        // Show upload settings
        // The segmented control is mirrored in right-to-left languages: the settings
        // tab sits on the left in Arabic, so the swipe has to go the other way to
        // reach it. Snapshot.deviceLanguage names the language being captured, and
        // an empty one (test run outside fastlane) falls back to left-to-right.
//        let uploadSwitch = app.navigationBars["org.piwigo.upload.switchView"]
//            .segmentedControls["org.piwigo.upload.switch"]
//        let isRTL = NSLocale.characterDirection(forLanguage: Snapshot.deviceLanguage) == .rightToLeft
//        if isRTL {
//            uploadSwitch.swipeLeft()
//        } else {
//            uploadSwitch.swipeRight()
//        }
//        sleep(1)
//        if duoFoldedOrOtherDevice {
//            snapshot("09")
//        }
        
        // Dismiss upload views
//        if deviceType == "iPhone Duo" {
//            if isDuoFolded(app) {
//                app.toolbars["Toolbar"].buttons["cancelUpload"].tap()
//                sleep(1)                        // Leave time for animation
//                app.toolbars["Toolbar"].buttons.element(boundBy: 0).tap()
//                sleep(1)                        // Leave time for animation
//                app.toolbars["Toolbar"].buttons["cancelLocalAlbums"].tap()
//            } else {
//                app.navigationBars["org.piwigo.upload.switchView"].buttons["cancelUpload"].tap()
//                sleep(1)                        // Leave time for animation
//                app.toolbars["Toolbar"].buttons.element(boundBy: 0).tap()
//            }
//        } else {
//            app.navigationBars["org.piwigo.upload.switchView"].buttons["cancelUpload"].tap()
//            sleep(1)                        // Leave time for animation
//            app.navigationBars["org.piwigo.upload.images.navigation"].buttons.element(boundBy: 0).tap()
//            sleep(1)                        // Leave time for animation
//            app.navigationBars["org.piwigo.upload.album.navigation"].buttons["cancelLocalAlbums"].tap()
//        }
//        if #available(iOS 26.0, *) {
//            app/*@START_MENU_TOKEN@*/.buttons["BackButton"].firstMatch.press(forDuration: 1.7)/*[[".navigationBars",".buttons[\"Album\"].firstMatch",".tap()",".press(forDuration: 1.7)",".buttons[\"BackButton\"].firstMatch"],[[[-1,4,2],[-1,1,2],[-1,0,1]],[[-1,4,2],[-1,1,2]],[[-1,3],[-1,2]]],[0,0]]@END_MENU_TOKEN@*/
//            app/*@START_MENU_TOKEN@*/.buttons["discover"]/*[[".navigationBars",".buttons",".buttons[\"Mere\"]",".buttons[\"discover\"]"],[[[-1,3],[-1,2],[-1,0,1]],[[-1,3],[-1,2],[-1,1]]],[0]]@END_MENU_TOKEN@*/.firstMatch.tap()
//        } else {
//            app.buttons["rootAlbum"].tap()
//        }
//        sleep(1)                        // Leave time for animation

        
        // MARK: Screenshot #10
        // Show app settings
//        var cellID: String
//        switch deviceType {
//        case "iPhone SE (1st generation)":                          // 4-inch
//            cellID = "defaultImagePreviewSize"
//        case "iPhone SE (3rd generation)",                          // 4.7-inch
//             "iPhone Duo":
//            cellID = "switchAutoPlayOnDevice"
//        case "iPhone 8 Plus",                                       // 5.5-inch
//             "iPhone 17e",                                          // 6.1-inch
//             "iPhone 18 Pro":                                       // 6.3-inch
//            cellID = "switchLoopVideosOnDevice"
//        case "iPhone 14 Plus",                                      // 6.5-inch
//             "iPhone Air":                                          // 6.9-inch
//            cellID = "defaultAuthorName"
//        case "iPad Pro 9.7-inch (Wi-Fi + Cellular)":                // 9.7-inch
//            cellID = "defaultPrivacyLevel"
//        case "iPad Pro 10.5 inch (Wi-Fi)":                          // 10.5-inch
//            cellID = "uploadLivePhotoAs"
//        case "iPad Pro 11-inch (M5) (Wi-Fi + Cellular)":            // 11-inch
//            cellID = "defaultPrivacyLevel"
//        case "iPad Pro 12.9-inch (2nd generation) (Wi-Fi)":         // 12.9-inch
//            cellID = "compressBeforeUpload"
//        case "iPad Pro 13-inch (M5) (Wi-Fi + Cellular)":            // 13-inch
//            cellID = "uploadLivePhotoAs"
//        default:
//            preconditionFailure("Unmanaged model")
//        }
//        app/*@START_MENU_TOKEN@*/.buttons["settings"]/*[[".buttons.containing(.image, identifier: \"gear\")",".cells",".buttons[\"Indstillinger\"]",".buttons[\"settings\"]"],[[[-1,3],[-1,2],[-1,1,1],[-1,0]],[[-1,3],[-1,2]]],[0]]@END_MENU_TOKEN@*/.firstMatch.tap()
//        sleep(1)                        // Leave time for animation
//        let table = app.tables["org.piwigo.settings"]
//        table.scrollUp(toReveal: table.cells[cellID])
//        if duoFoldedOrOtherDevice {
//            snapshot("10")
//        }
    }

    /// Returns true when the iPhone Duo shows the app on its outer (folded) screen.
    @MainActor
    private func isDuoFolded(_ app: XCUIApplication) -> Bool {
        let size = app.windows.firstMatch.frame.size
        let shortSide = min(size.width, size.height)
        // Outer screen: 466 × 678 pt. Inner screen: 951 × 669 pt.
        return shortSide < 560
    }

    @MainActor
    private func duoFoldedOrOtherDevice(_ app: XCUIApplication, _ deviceType: String) -> Bool {
        return (deviceType != "iPhone Duo") || ((deviceType == "iPhone Duo") && isDuoFolded(app))
    }
    
    @MainActor
    private func duoUnfoldedOrOtherDevice(_ app: XCUIApplication, _ deviceType: String) -> Bool {
        return (deviceType != "iPhone Duo") || ((deviceType == "iPhone Duo") && !isDuoFolded(app))
    }
}


extension XCUIElement {
    /// Pulls a scroll view down far enough to fire its UIRefreshControl.
    func pullToRefresh() {
        // The collection view extends under the navigation bar, so a touch near its
        // top lands on the bar. Start the drag on the first visible cell instead.
        let firstCell = cells.firstMatch
        let start = firstCell.exists
            ? firstCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            : coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        let end = start.withOffset(CGVector(dx: 0, dy: 400))
        start.press(forDuration: 0.05, thenDragTo: end,
                    withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    /// Scrolls the content up by half the height of the scroll view until `target` appears
    /// on screen, then scrolls back so that the bottom edge of `target` sits at the bottom
    /// of the scroll view (minus `bottomMargin`).
    func scrollUp(toReveal target: XCUIElement, bottomMargin: CGFloat = 0, maxSteps: Int = 30) {
        // Scroll by half a screen until the cell is displayed
        var steps = 0
        while !(target.exists && frame.intersects(target.frame)) && steps < maxSteps {
            dragAvoidingControls(by: -frame.height * 0.5)
            steps += 1
        }
        guard target.exists else { return }

        // Scroll back slowly, in small steps, so that the cell is located at the bottom
        // of the scroll view. The cell must stay on screen: an off-screen cell is recycled
        // and no longer exists in the accessibility hierarchy.
        let maxDrag = frame.height * 0.25
        for step in 0..<8 {
            guard target.exists else {
                print("scrollUp(toReveal:) lost \(target) after \(step) scroll-back drag(s)")
                return
            }
            let offset = (frame.maxY - bottomMargin) - target.frame.maxY    // > 0: drag down
            print("scrollUp(toReveal:) step \(step): view \(frame), cell \(target.frame), offset \(offset)")
            if abs(offset) < 3 { break }
            dragAvoidingControls(by: min(max(offset, -maxDrag), maxDrag), velocity: 200)
        }
    }

    /// Drags vertically by `distance` (negative: upwards) near the leading edge so that the
    /// gesture is not captured by a UISlider cell. Downward drags start below the navigation
    /// bar, which covers the top of the scroll view. The final hold cancels any momentum.
    /// The pan gesture of the scroll view only begins after the touch has moved about 13 pt,
    /// and that distance is not applied to the content, so it is added to the drag.
    private func dragAvoidingControls(by distance: CGFloat, velocity: XCUIGestureVelocity = 500) {
        let panSlop: CGFloat = 13.5
        let startY: CGFloat = distance < 0 ? 0.80 : 0.35
        let start = coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: startY))
        let end   = start.withOffset(CGVector(dx: 0, dy: distance + (distance < 0 ? -panSlop : panSlop)))
        start.press(forDuration: 0.01, thenDragTo: end,
                    withVelocity: velocity, thenHoldForDuration: 0.1)
    }
}
