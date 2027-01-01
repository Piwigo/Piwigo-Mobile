//
//  ImageViewController+Rating.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 01/01/2027.
//  Copyright © 2027 Piwigo.org. All rights reserved.
//

import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit

/// Rate given by the user and rating by all users of an image.
/// Kept in memory until they are stored in the persistent cache.
struct ImageUserRating {
    var userRate: Int?              // nil if the user did not rate the image
    var rates: ImageRating?
    var date = Date()               // When the values were provided by the server
}

// MARK: - View Options
extension ImageViewController
{
    /// - for choosing whether to show the rating scores.
    /// Returns nil when the server does not tell which rates it accepts, i.e. before Piwigo 17.
    @MainActor
    func viewOptionsMenu() -> UIMenu? {
        guard ServerVars.shared.rateItems.isEmpty == false else { return nil }
        
        // The sub-menu is rebuilt each time the menu is presented so that it reflects the current setting
        let deferred = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { completion([]); return }
            completion([showMenu()])
        }
        let options: UIMenu.Options
        if #available(iOS 26.0, *) {
            options = []
        } else {
            // Fallback on previous version
            options = .displayInline
        }
        return UIMenu(title: String(localized: "categoryView_options", comment: "View Options"),
                      image: nil,
                      identifier: UIMenu.Identifier("org.piwigo.image.view.options"),
                      options: options, children: [deferred])
    }
    
    @MainActor
    private func showMenu() -> UIMenu {
        return UIMenu(title: String(localized: "categoryView_show", comment: "Show…"),
                      image: nil,
                      identifier: UIMenu.Identifier("org.piwigo.image.show.main"),
                      options: .displayInline,      // As in the root album
                      children: [showHideRatingScoresAction()])
    }
    
    @MainActor
    private func showHideRatingScoresAction() -> UIAction {
        let isActive = ImageVars.shared.displayRatingScores
        let action = UIAction(title: String(localized: "settings_displayRatingScores", comment: "Rating Scores"),
                              image: isActive ? UIImage(systemName: "checkmark") : nil,
                              identifier: UIAction.Identifier("org.piwigo.image.show.ratingScores"),
                              handler: { [weak self] _ in
            guard let self else { return }
            // Show or hide the rating scores
            ImageVars.shared.displayRatingScores = !isActive
            updateRatingView()
            // Retrieve the rating of the presented image if needed
            if isRatingMissing(forImageWithID: imageData.pwgID) {
                retrieveImageData(imageData, isIncomplete: false)
            }
        })
        action.accessibilityIdentifier = "showHideRatingScores"
        return action
    }
}


// MARK: - Rating View
extension ImageViewController
{
    /// The rating of the image must be requested when the user wants to see it.
    /// The version is known before the login as opposed to the list of accepted rates.
    @MainActor
    func isRatingMissing(forImageWithID imageID: Int64) -> Bool {
        return ImageVars.shared.displayRatingScores
            && ServerVars.shared.pwgVersion.compare("17.0.0", options: .numeric) != .orderedAscending
            && ImageVars.shared.ratings[imageID] == nil
    }
    
    /// Keeps in memory the rating provided by the server, unless the user rated the image in the meantime
    @MainActor
    func storeRating(from pwgData: ImageGetInfo, forImageWithID imageID: Int64, requestedOn date: Date) {
        if let known = ImageVars.shared.ratings[imageID], known.date > date { return }
        if imagesBeingRated.contains(imageID) { return }
        ImageVars.shared.ratings[imageID] = ImageUserRating(userRate: pwgData.userRate, rates: pwgData.rates)
    }
    
    /// Presents the rating of the current image, right below the navigation bar
    @MainActor
    func updateRatingView() {
        guard let imageData, ImageVars.shared.displayRatingScores,
              ServerVars.shared.rateItems.isEmpty == false
        else {
            ratingView?.removeFromSuperview()
            ratingView = nil
            updateRatingVisibility()
            return
        }
        
        if ratingView == nil { installRatingView() }
        let imageID = imageData.pwgID
        ratingView?.onRate = { [weak self] rate in
            self?.rateImage(withID: imageID, rate: rate)
        }
        ratingView?.config(withRating: ImageVars.shared.ratings[imageID],
                           rateItems: ServerVars.shared.rateItems,
                           canRate: ServerVars.shared.userCanRate,
                           isRating: imagesBeingRated.contains(imageID))
        ratingView?.applyColorPalette()
        updateRatingVisibility()
    }
    
    @MainActor
    private func installRatingView() {
        // The view is placed over the photo, and below the metadata if any
        guard let container = pageViewController?.view.superview else { return }
        let ratingView = ImageRatingView()
        view.insertSubview(ratingView, aboveSubview: container)
        let offset: CGFloat
        if #available(iOS 26.0, *) {
            offset = 8
        } else {
            // Fallback on previous version
            offset = 4
        }
        let constraints = [
            ratingView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: offset),
            ratingView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor)
        ]
        if traitCollection.userInterfaceIdiom == .pad {
            // The view floats above the photo
            let mover = FloatingViewMover(view: ratingView, kind: .rating, defaultConstraints: constraints)
            mover.onMove = { [weak self] in self?.updateRatingVisibility() }
            mover.applyPosition()
            ratingView.mover = mover
        } else {
            NSLayoutConstraint.activate(constraints)
        }
        self.ratingView = ratingView
    }
    
    /// Hides/shows the rating with the navigation bar, as the description
    @MainActor
    func updateRatingVisibility() {
        ratingView?.isHidden = hidesPhotoOverlays
        
        // Keep the download progress visible below the rating
        let page = pageViewController?.viewControllers?.first
        (page as? ImageDetailViewController)?.progressView?.transform = progressTransform
        (page as? GifDetailViewController)?.progressView?.transform = progressTransform
        (page as? PdfDetailViewController)?.progressView?.transform = progressTransform
    }
    
    /// Moves the download progress of the pages below the rating
    @MainActor
    var progressTransform: CGAffineTransform {
        guard let ratingView, ratingView.isHidden == false, ratingView.mover?.isMoved != true
        else { return .identity }
        let height = ratingView.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        return CGAffineTransform(translationX: 0, y: height + 8)
    }
}


// MARK: - Rate Image
extension ImageViewController
{
    @MainActor
    private func rateImage(withID imageID: Int64, rate: Int) {
        // Nothing to do if the user gives the same rate
        guard let oldRating = ImageVars.shared.ratings[imageID], oldRating.userRate != rate,
              imagesBeingRated.contains(imageID) == false
        else { return }
        
        // Fill the stars at once
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        imagesBeingRated.insert(imageID)
        ImageVars.shared.ratings[imageID]?.userRate = rate
        updateRatingView()
        
        // Send request to Piwigo server
        Task {
            do throws(PwgKitError) {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                
                // Rate image
                let rates = try await JSONManager.shared.rateImage(withID: imageID, rate: rate)
                
                // Keep the updated score
                imagesBeingRated.remove(imageID)
                ImageVars.shared.ratings[imageID] = ImageUserRating(userRate: rate, rates: rates)
                updateRatingView()
            }
            catch {
                // Restore the stars
                imagesBeingRated.remove(imageID)
                ImageVars.shared.ratings[imageID] = oldRating
                updateRatingView()
                rateImageError(error)
            }
        }
    }
    
    @MainActor
    private func rateImageError(_ error: PwgKitError) {
        // Session logout required?
        if error.requiresLogout {
            ClearCache.closeSessionWithPwgError(from: self, error: error)
            return
        }
        
        // Report error
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        let title = String(localized: "imageRateError_title", comment: "Rating Failed")
        let message = String(localized: "imageRateError_message", comment: "Failed to rate this photo.")
        dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) { }
    }
}
