//
//  PwgSearchResults.swift
//  PwgSearchResults
//
//  Created by Eddy Lelièvre-Berna on 19/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Captures the two screens shown in the App Store search result creative asset
//  (see Assets/App Store Search/mockup.swift):
//  - iPad, landscape: the plain album grid (no selection, no menu)
//  - iPhone, portrait: one photo displayed full screen, bars hidden
//
//  Run with fastlane for every App Store language, e.g.:
//    bundle exec fastlane snapshot --scheme Search \
//      --devices "iPad Pro 13-inch (M5),iPhone 18 Pro"
//

import XCTest
import UIKit

final class PwgSearchResults: XCTestCase {

    // Runs on the main actor so that the app is launched before the test method starts
    @MainActor
    override func setUp() async throws {
        try await super.setUp()

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        setupSnapshot(app, waitForAnimations: false)
        app.launch()

        // The iPad is shown in landscape and the iPhone in portrait in the creative asset
        let isPad = UIDevice().modelName.hasPrefix("iPad")
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
    }

    override func tearDown() {
        super.tearDown()
    }

    // MARK: - Prepare Search Result Thumbnails
    @MainActor
    func testSearchResults() {
        let app = XCUIApplication()
        let deviceType = UIDevice().modelName
        sleep(3)

        // Force a root album fetch
        let albumCollection = app.collectionViews["org.piwigo.albumCollectionView"]
        _ = albumCollection.waitForExistence(timeout: 10)
        albumCollection.pullToRefresh()
        sleep(3)
        
        if deviceType.hasPrefix("iPad") {
            // MARK: iPad — album grid
            // Open the album whose photos fill the grid (same album as the screenshots)
            albumCollection.children(matching: .cell).element(boundBy: 2).tap()
            sleep(2)

            // Scroll past the sub-albums so that the grid is filled with photos
            let citiesCollection = app.collectionViews["org.piwigo.albumCollectionView"]
            citiesCollection.scrollUp(toReveal: citiesCollection.cells["Chamrousse"], bottomMargin: 8)
            
            sleep(2)                        // Leave time for thumbnails to load
            snapshot("Search-AlbumGrid")
        }
        else {
            // MARK: iPhone — full-screen photo
            // Open the People album
            albumCollection.children(matching: .cell).element(boundBy: 6).tap()
            sleep(2)

            // Tap on the "Chamrousse" photo
            app.collectionViews["org.piwigo.albumCollectionView"].cells["Chamrousse"].tap()
            sleep(2)                        // Leave time for the full-resolution image
            
            // A single tap hides the navigation bar, the toolbar and the home indicator
            let image = app.scrollViews.scrollViews.images.firstMatch
            image.pinch(withScale: 1.5, velocity: 2.0)
            sleep(2)                        // Leave time for animation
            snapshot("Search-FullScreenPhoto")
        }
    }
}


extension XCUIElement {
    /// Pulls a scroll view down far enough to fire its UIRefreshControl.
    /// Same as in PwgScreenshots.swift, which belongs to another target.
    func pullToRefresh() {
        // The collection view extends under the navigation bar, so a touch near its
        // top lands on the bar. Start the drag on the first visible cell instead.
        let firstCell = cells.firstMatch
        let start = firstCell.exists
            ? firstCell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            : coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        let end = start.withOffset(CGVector(dx: 0, dy: 450))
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
