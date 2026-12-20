//
//  ImageViewController+Bars.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 07/03/2025.
//  Copyright © 2025 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

// MARK: Navigation Bar & Toolbar
extension ImageViewController {
    @MainActor
    func updateNavBar() {
        // Below button depends on Piwigo server version, user role and image data
        shareImageButton = getShareImageButton()
        favoriteBarButton = getFavoriteBarButton()
        infoBarButton = getInfoBarButton()
        
        // Admin user can do everything except may be downloading images (i.e. sharing images)
        // Community user can only be allowed to edit properties of images he/she has uploaded.
        /// This requires 'user_id' and 'added_by' values of images for checking rights.
        /// 'user_id' is deduced after a first upload, unknown before or after a clear of the data cache
        if userData.hasEditRights(forImagesAddedToAlbum: categoryId, byUserWithIDs: [imageData.addedBy]) {
            // The action button proposes:
            /// - to copy or move images to other albums
            /// - to set the image as album thumbnail
            /// - to rotate a photo clockwise or counterclockwise,
            /// - to edit image parameters,
            /// - to share the URL of the page presenting the image (in the group of the edition)
            /// - to go to another album containing that image (in the group of the albums)
            let menu = UIMenu(title: "", children: [editMenu(), albumMenu(), goToMenu(includesAlbums: false)].compactMap({$0}))
            actionBarButton = getActionBarButton(with: menu)
            
            // Configure the navigation bar and toolbar
            if #available(iOS 26.0, *) {
                updateNavBarForAdmin()
            } else {
                // Fallback on previous version
                updateLegacyNavBarForAdmin()
            }
        } else {
            // The action button proposes:
            /// - to go to another album containing that image
            /// - to share the URL of the page presenting the image
            /// Neither action requires admin, upload or download rights.
            let menu = UIMenu(title: "", children: [shareMenu(), goToMenu()].compactMap({$0}))
            actionBarButton = getActionBarButton(with: menu)
            
            // Configure the navigation bar and toolbar
            if #available(iOS 26.0, *) {
                updateNavBarForStdUserOrGuest()
            } else {
                // Fallback on previous version
                updateLegacyNavBarForStdUserOrGuest()
            }
        }
        
        // Keep the metadata in line with the image
        refreshMetadata()
    }
    
    @MainActor
    private func getActionBarButton(with menu: UIMenu) -> UIBarButtonItem {
        let button: UIBarButtonItem
        if #available(iOS 26.0, *) {
            button = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: menu)
        } else {
            // Fallback on previous version
            button = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: menu)
        }
        button.accessibilityIdentifier = "actions"
        button.accessibilityLabel = String(localized: "moreOptions_title", comment: "More")
        return button
    }
    
    /// The folded iPhone Duo moves the toolbar buttons to a vertical bar beside the status bar,
    /// which makes the horizontal safe area insets large in portrait.
    @MainActor
    var isInVerticalBar: Bool {
        guard view.layoutTraitCollection.hasCompactWidthRegularHeight else { return false }
        let insets = view.window?.safeAreaInsets ?? view.safeAreaInsets
        return insets.left + insets.right > 0
    }
    
    /// Gathers the buttons of a vertical bar, except the share and go-to-page buttons
    /// which stay apart, separated by a flexible space from the other buttons.
    @MainActor
    private func gatheredIfNeeded(_ items: [UIBarButtonItem]) -> [UIBarButtonItem] {
        isToolbarGathered = isInVerticalBar
        guard isToolbarGathered else { return items }
        let buttons = items.filter { $0.action != nil || $0.menu != nil || $0.customView != nil }
        let leading = buttons.filter { ["share", "goToPage"].contains($0.accessibilityIdentifier) }
        let trailing = buttons.filter { !leading.contains($0) }
        return leading.isEmpty || trailing.isEmpty ? buttons : leading + [.space()] + trailing
    }
    
    @MainActor @available(iOS 26.0, *)
    private func updateNavBarForAdmin() {
        // Case of users with admin or upload rights
        if view.layoutTraitCollection.hasCompactWidthRegularHeight {
            // Determine toolbar items
            /// Image, Video => [share - favorite delete] or [favorite - delete] or [ - delete]
            /// PDF          => [share goToPage - favorite delete] or [goToPage - favorite delete]
            /// The goToPage button is only available for PDF files.
            var leadingItems = [shareImageButton, goToPageButton].compactMap {$0}
            var trailingItems = [infoBarButton, favoriteBarButton, deleteBarButton].compactMap {$0}
            if leadingItems.isEmpty, trailingItems.count > 1 {
                /// Nothing to present on the left: spread the remaining buttons
                leadingItems.append(trailingItems.removeFirst())
            }
            let toolbarItems = leadingItems + [.space()] + trailingItems
            
            // Show toolbar
            isToolbarRequired = true
            setToolbarItems(gatheredIfNeeded(toolbarItems), animated: false)
            navigationController?.setToolbarHidden(shouldHideToolbar, animated: true)
            
            // Set buttons in the navigation bar
            navigationItem.leftBarButtonItems = [backButton].compactMap {$0}
            navigationItem.rightBarButtonItems = [actionBarButton].compactMap {$0}
        }
        else {      // Regular width or compact height
            // No toolbar
            isToolbarRequired = false
            setToolbarItems([], animated: false)
            navigationController?.setToolbarHidden(true, animated: true)
            
            // All buttons gathered in the navigation bar
            navigationItem.leftBarButtonItems = [backButton, .space(), shareImageButton, goToPageButton].compactMap {$0}
            navigationItem.rightBarButtonItems = [actionBarButton, deleteBarButton, favoriteBarButton, infoBarButton].compactMap { $0 }
        }
    }
    
    /// Gathers the buttons available to a user without admin or upload rights in the toolbar
    /// of an iPhone in portrait orientation. None of them is presented in the navigation bar,
    /// whose width is left to the title.
    /// Image, Video => [ - share - favorite - ], [ - share - ] or [ - favorite - ]
    /// PDF          => [ - share - goToPage - favorite - ], [ - share - goToPage - ],
    ///                 [ - goToPage - favorite - ] or [ - goToPage - ]
    @MainActor
    private func getToolbarItemsForStdUserOrGuest() -> [UIBarButtonItem] {
        // Buttons are presented from the left to the right of the toolbar
        /// The goToPage button is only available for PDF files
        let buttons = [shareImageButton, goToPageButton, infoBarButton, favoriteBarButton].compactMap {$0}
        
        // No toolbar is presented when no button is available
        guard buttons.isEmpty == false else { return [] }
        
        // Buttons are evenly distributed, away from both sides of the toolbar
        var toolbarItems = [UIBarButtonItem]()
        for button in buttons {
            toolbarItems.append(contentsOf: [.space(), button])
        }
        toolbarItems.append(.space())
        return toolbarItems
    }
    
    @MainActor @available(iOS 26.0, *)
    private func updateNavBarForStdUserOrGuest() {
        // Case of users without admin or upload rights
        if view.layoutTraitCollection.hasCompactWidthRegularHeight {
            // Determine toolbar items
            let toolbarItems = getToolbarItemsForStdUserOrGuest()
            
            // Show toolbar?
            if toolbarItems.isEmpty {
                isToolbarRequired = false
                setToolbarItems([], animated: false)
                navigationController?.setToolbarHidden(true, animated: true)
            } else {
                isToolbarRequired = true
                setToolbarItems(gatheredIfNeeded(toolbarItems), animated: false)
                navigationController?.setToolbarHidden(shouldHideToolbar, animated: true)
            }
            
            // Set buttons in the navigation bar
            navigationItem.leftBarButtonItems = [backButton].compactMap {$0}
            navigationItem.rightBarButtonItems = [actionBarButton].compactMap {$0}
        }
        else {      // Regular width or compact height
            // No toolbar
            isToolbarRequired = false
            setToolbarItems([], animated: false)
            navigationController?.setToolbarHidden(true, animated: true)
            
            // All buttons gathered in the navigation bar
            navigationItem.leftBarButtonItems = [backButton, .space(), goToPageButton].compactMap {$0}
            navigationItem.rightBarButtonItems = [actionBarButton, favoriteBarButton, infoBarButton, shareImageButton].compactMap { $0 }
        }
    }
    
    @MainActor @available(iOS, introduced: 15.0, obsoleted: 26.0, message: "Specific to iOS 15 to 18")
    private func updateLegacyNavBarForAdmin() {
        // Case of users with admin or upload rights
        if view.layoutTraitCollection.hasCompactWidthRegularHeight {
            // Determine toolbar items
            /// Image => [favorite - delete] or [share - favorite - delete]
            /// Video =>  [favorite - delete] or [share -  favorite - delete]
            /// PDF   => [goToPage - favorite - delete] or [share - goToPage - favorite - delete]
            var toolbarItems = [UIBarButtonItem?]()
            toolbarItems.append(contentsOf: shareImageButton == nil ? [nil] : [shareImageButton, .space()])
            toolbarItems.append(contentsOf: goToPageButton == nil ? [nil] : [goToPageButton, .space()])
            toolbarItems.append(contentsOf: infoBarButton == nil ? [nil] : [infoBarButton, .space()])
            toolbarItems.append(contentsOf: favoriteBarButton == nil ? [nil] : [favoriteBarButton, .space()])
            toolbarItems.append(deleteBarButton)
            
            // Show toolbar
            isToolbarRequired = true
            setToolbarItems(gatheredIfNeeded(toolbarItems.compactMap {$0}), animated: false)
            navigationController?.setToolbarHidden(shouldHideToolbar, animated: true)
            
            // Set buttons in the navigation bar
            navigationItem.leftBarButtonItems = [backButton].compactMap {$0}
            navigationItem.rightBarButtonItems = [actionBarButton].compactMap {$0}
        }
        else {      // Regular width or compact height
            // No toolbar
            isToolbarRequired = false
            setToolbarItems([], animated: false)
            navigationController?.setToolbarHidden(true, animated: true)
            
            // All buttons gathered in the navigation bar
            navigationItem.leftBarButtonItems = [backButton, .space(), shareImageButton, goToPageButton].compactMap {$0}
            navigationItem.rightBarButtonItems = [actionBarButton, deleteBarButton, favoriteBarButton, infoBarButton].compactMap { $0 }
        }
    }
    
    @MainActor @available(iOS, introduced: 15.0, obsoleted: 26.0, message: "Specific to iOS 15 to 18")
    private func updateLegacyNavBarForStdUserOrGuest() {
        // Case of users without admin or upload rights
        if view.layoutTraitCollection.hasCompactWidthRegularHeight {
            // Determine toolbar items
            let toolbarItems = getToolbarItemsForStdUserOrGuest()
            
            // Show toolbar?
            if toolbarItems.isEmpty {
                isToolbarRequired = false
                setToolbarItems([], animated: false)
                navigationController?.setToolbarHidden(true, animated: true)
            } else {
                isToolbarRequired = true
                setToolbarItems(gatheredIfNeeded(toolbarItems), animated: false)
                navigationController?.setToolbarHidden(shouldHideToolbar, animated: true)
            }
            
            // Set buttons in the navigation bar
            navigationItem.leftBarButtonItems = [backButton].compactMap {$0}
            navigationItem.rightBarButtonItems = [actionBarButton].compactMap {$0}
        }
        else {      // Regular width or compact height
            // No toolbar
            isToolbarRequired = false
            setToolbarItems([], animated: false)
            navigationController?.setToolbarHidden(true, animated: true)
            
            // All buttons gathered in the navigation bar
            navigationItem.leftBarButtonItems = [backButton, .space(), shareImageButton].compactMap {$0}
            navigationItem.rightBarButtonItems = [actionBarButton, favoriteBarButton, goToPageButton, infoBarButton].compactMap { $0 }
        }
    }
    
    // Buttons are disabled (greyed) when retrieving image data
    // They are also disabled during an action
    @MainActor
    func setEnableStateOfButtons(_ state: Bool) {
        actionBarButton?.isEnabled = state
        shareImageButton?.isEnabled = state
        deleteBarButton.isEnabled = state
        favoriteBarButton?.isEnabled = state
        infoBarButton?.isEnabled = state
        goToPageButton?.isEnabled = state
    }
    
    
    // MARK: - Title View
    @MainActor
    func setTitleViewFromImageData() {
        if #available(iOS 26.0, *) {
            setTitleView()
        } else {
            // Fallback on previous version
            setTitleViewOld()
        }
    }
    
    @MainActor @available(iOS 26.0, *)
    func setTitleView() {
        // Title
        var title = String()
        if imageData.titleStr.isEmpty {
            // No title => Use file name
            title = imageData.fileName
        } else {
            title = imageData.titleStr
        }
        
        // No subtitle when using acessibility category
        if traitCollection.preferredContentSizeCategory >= .accessibilityMedium {
            navigationItem.titleView = getTitleView(withTitle: title, titleColor: .label,
                                                    subtitle: "", subTitleColor: .label)
            return
        }
        
        // Subtitle: creation date, video duration, or both.
        /// Either can be missing: the creation date may be unknown and the duration of a
        /// video is only known once the player provides it.
        var subTitle = [String]()
        if imageData.dateCreated >= DateUtilities.weekAfterInterval {
            let dateCreated = Date(timeIntervalSinceReferenceDate: imageData.dateCreated)
            let dateFormatter = DateUtilities.dateFormatter
            if view.layoutTraitCollection.horizontalSizeClass == .regular {
                dateFormatter.dateStyle = .long
                dateFormatter.timeStyle = .medium   // Without time zone (unknown)
            } else {
                dateFormatter.dateStyle = .medium
                dateFormatter.timeStyle = .medium
            }
            subTitle.append(dateFormatter.string(from: dateCreated))
        }
        if let duration = videoDurationString() {
            subTitle.append(duration)
        }
        if let pageCount = pdfPageCountString() {
            subTitle.append(pageCount)
        }
        
        // Prepare title view
        navigationItem.titleView = getTitleView(withTitle: title, titleColor: .label,
                                                subtitle: subTitle.joined(separator: " · "),
                                                subTitleColor: .label)
    }
    
    @MainActor @available(iOS, introduced: 15.0, obsoleted: 26.0, message: "Specific to iOS 15 to 18")
    func setTitleViewOld() {
        // Title
        var title = String()
        if imageData.titleStr.isEmpty {
            // No title => Use file name
            title = imageData.fileName
        } else {
            title = imageData.titleStr
        }
        
        // No subtitle when using acessibility category or on iPhone in landscape mode
        if traitCollection.preferredContentSizeCategory >= .accessibilityMedium ||
            view.layoutTraitCollection.hasCompactHeight {
            navigationItem.titleView = getTitleView(withTitle: title, titleColor: PwgColor.whiteCream,
                                                    subtitle: "", subTitleColor: PwgColor.rightLabel)
            return
        }
        
        // Subtitle: creation date, video duration, or both.
        /// Either can be missing: the creation date may be unknown and the duration of a
        /// video is only known once the player provides it.
        var subTitle = [String]()
        if imageData.dateCreated >= DateUtilities.weekAfterInterval {
            let dateCreated = Date(timeIntervalSinceReferenceDate: imageData.dateCreated)
            let dateFormatter = DateUtilities.dateFormatter
            if view.layoutTraitCollection.horizontalSizeClass == .regular {
                dateFormatter.dateStyle = .long
                dateFormatter.timeStyle = .medium   // Without time zone (unknown)
            } else {
                dateFormatter.dateStyle = .medium
                dateFormatter.timeStyle = .medium
            }
            subTitle.append(dateFormatter.string(from: dateCreated))
        }
        if let duration = videoDurationString() {
            subTitle.append(duration)
        }
        if let pageCount = pdfPageCountString() {
            subTitle.append(pageCount)
        }
        
        // Prepare title view
        navigationItem.titleView = getTitleView(withTitle: title, titleColor: PwgColor.whiteCream,
                                                subtitle: subTitle.joined(separator: " · "),
                                                subTitleColor: PwgColor.rightLabel)
    }
    
    /// Duration of the presented video as minutes:seconds, or hours:minutes:seconds when it
    /// exceeds an hour. Returns nil for a photo, and while the duration is still unknown:
    /// it is not stored in cache and only reaches the playback controller once the player
    /// provides it, which posts .pwgVideoDuration so that the subtitle can be refreshed.
    @MainActor
    func videoDurationString() -> String? {
        guard let imageData = imageData, imageData.isVideo,
              let duration = PlaybackController.shared.duration(ofVideoWithID: imageData.pwgID),
              duration > 0
        else { return nil }
        
        let seconds = Int(duration.rounded())
        if seconds < 3600 {
            return unsafe String(format: "%d:%02d", seconds / 60, seconds % 60)
        } else {
            return unsafe String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
        }
    }
    
    /// Number of pages of the presented PDF. Returns nil for another kind of file, and
    /// while the document is still being opened: like the duration of a video, the count is
    /// not stored in cache, and .pwgPdfPageCount refreshes the subtitle when it is known.
    @MainActor
    func pdfPageCountString() -> String? {
        guard let imageData = imageData, imageData.isPDF,
              let pdfVC = pageViewController?.viewControllers?.first as? PdfDetailViewController,
              pdfVC.imageData.pwgID == imageData.pwgID,
              let pageCount = pdfVC.pdfView?.document?.pageCount, pageCount > 0
        else { return nil }
        
        return String.localizedStringWithFormat(
            String(localized: "pdfPageCount", comment: "%lld pages"), pageCount)
    }
    
    // The font size of the title is not updated automatically
    // for larger accessibility type sizes on iOS 26.0
    // Title/subtitle inside UIButton leads to top-right buttons misalignment
    private func getTitleView(withTitle title: String, titleColor: UIColor,
                              subtitle: String, subTitleColor: UIColor) -> UIView {
        // Create title label programmatically
        let titleLabel = UILabel(frame: CGRect(x: 0, y: 0, width: 0, height: 0))
        titleLabel.backgroundColor = UIColor.clear
        titleLabel.textColor = titleColor
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 1
        titleLabel.font = UIFont.preferredFont(forTextStyle: .headline)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.adjustsFontSizeToFitWidth = false
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.allowsDefaultTighteningForTruncation = true
        let wholeRange = NSRange(location: 0, length: title.count)
        let style = NSMutableParagraphStyle()
        style.alignment = NSTextAlignment.center
        let attributes = [
            NSAttributedString.Key.foregroundColor: titleColor,
            NSAttributedString.Key.font: UIFont.preferredFont(forTextStyle: .headline),
            NSAttributedString.Key.paragraphStyle: style
        ]
        let attTitle = NSMutableAttributedString(string: title)
        attTitle.addAttributes(attributes, range: wholeRange)
        titleLabel.attributedText = attTitle
        titleLabel.sizeToFit()
        
        // No subtitle?
        guard subtitle.isEmpty == false
        else {
            let titleWidth = CGFloat(fmin(titleLabel.bounds.size.width, view.bounds.size.width - 100.0))
            titleLabel.sizeThatFits(CGSize(width: titleWidth, height: titleLabel.bounds.size.height))
            let oneLineTitleView = UIView(frame: CGRect(x: 0, y: 0, width: CGFloat(titleWidth), height: titleLabel.bounds.size.height))
            oneLineTitleView.addSubview(titleLabel)
            oneLineTitleView.addConstraint(NSLayoutConstraint.constraintView(titleLabel, toWidth: titleWidth)!)
            oneLineTitleView.addConstraints(NSLayoutConstraint.constraintCenter(titleLabel)!)
            return oneLineTitleView
        }

        // Create subtitle label programmatically
        let subTitleLabel = UILabel(frame: CGRect(x: 0.0, y: titleLabel.frame.size.height, width: 0, height: 0))
        subTitleLabel.backgroundColor = UIColor.clear
        subTitleLabel.textColor = subTitleColor
        subTitleLabel.textAlignment = .center
        subTitleLabel.numberOfLines = 1
        subTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        if traitCollection.preferredContentSizeCategory < .extraExtraExtraLarge {
            subTitleLabel.font = .preferredFont(forTextStyle: .caption2)
        } else {
            subTitleLabel.font = .systemFont(ofSize: 15.0)  // instead of 17.0
        }
        subTitleLabel.adjustsFontSizeToFitWidth = false
        subTitleLabel.lineBreakMode = .byTruncatingTail
        subTitleLabel.allowsDefaultTighteningForTruncation = true
        subTitleLabel.text = subtitle
        subTitleLabel.sizeToFit()
        
        // Create two-line title view
        var titleWidth = CGFloat(fmax(subTitleLabel.bounds.size.width, titleLabel.bounds.size.width))
        titleWidth = fmin(titleWidth, view.bounds.size.width - 100.0)
        titleLabel.sizeThatFits(CGSize(width: titleWidth, height: titleLabel.bounds.size.height))
        let twoLineTitleView = UIView(frame: CGRect(x: 0, y: 0, width: CGFloat(titleWidth),
                                                    height: titleLabel.bounds.size.height + subTitleLabel.bounds.size.height))
        twoLineTitleView.addSubview(titleLabel)
        twoLineTitleView.addSubview(subTitleLabel)
        twoLineTitleView.addConstraint(NSLayoutConstraint.constraintView(titleLabel, toWidth: titleWidth)!)
        twoLineTitleView.addConstraint(NSLayoutConstraint.constraintCenterVerticalView(titleLabel)!)
        twoLineTitleView.addConstraint(NSLayoutConstraint.constraintCenterVerticalView(subTitleLabel)!)
        let views = ["title": titleLabel,
                     "subtitle": subTitleLabel]
        twoLineTitleView.addConstraints(
            NSLayoutConstraint.constraints(withVisualFormat: "V:|[title][subtitle]|",
                                           options: [], metrics: nil, views: views))
        return twoLineTitleView
    }
}
