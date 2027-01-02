//
//  UIViewController+AppTools.swift
//  piwig
//
//  Created by Eddy Lelièvre-Berna on 13/04/2021.
//  © 2021—2027 Pigolabs
//

import UIKit
import PwgUIKit

let kDelayPiwigoHUD = 500
let loadingViewTag = 899

extension UIViewController {

    // MARK: - View Controllers
    func topMostViewController() -> UIViewController? {
        // Look for the top most UIViewController
        var topViewController: UIViewController? = self
        while true {
            if let presented = topViewController?.presentedViewController {
                topViewController = presented
            } else if let navController = topViewController as? UINavigationController {
                topViewController = navController.topViewController
            } else if let tabBarController = topViewController as? UITabBarController {
                topViewController = unsafe tabBarController.selectedViewController
            } else {
                // Handle any other third party container in `else if` if required
                break
            }
        }
        return topViewController
    }
    
    func dismissToAlbumNavigationController(completion: (() -> Void)? = nil) {
        // Walk up the presenting chain to find the AlbumViewController
        var presenter: UIViewController? = self
        while let current = presenter {
            if current is AlbumNavigationController {
                // Dismiss everything above it
                current.presentedViewController?.dismiss(animated: false, completion: completion)
                return
            }
            presenter = current.presentingViewController
        }
        // No AlbumViewController found
        completion?()
    }
    
    
    // MARK: - Push Views
    @MainActor
    func pushView(_ viewController: UIViewController?, forButton button: UIBarButtonItem?) {
        guard let viewController = viewController
        else { return }
        
        // Help and release notes views present their own close button
        let isSelfContained = (viewController is HelpViewController) ||
                              (viewController is ReleaseNotesViewController)
        let presentedVC = isSelfContained ? viewController
                                          : UINavigationController(rootViewController: viewController)
        presentedVC.modalTransitionStyle = .coverVertical
        
        // Push album list, tag list, help view, etc.
        if view.layoutTraitCollection.hasRegularWidthAndHeight == false {
            presentedVC.modalPresentationStyle = .popover
            presentedVC.popoverPresentationController?.sourceView = view
        } else {
            if #available(iOS 26.0, *) {
                // Present the view in a form sheet of the wanted size
                presentedVC.modalPresentationStyle = .formSheet
                let windowBounds = view.window?.bounds ?? .zero
                presentedVC.popoverPresentationController?.sourceRect = CGRect(
                    x: windowBounds.midX, y: windowBounds.midY,
                    width: 0, height: 0)
                presentedVC.preferredContentSize = CGSize(
                    width: pwgPadSettingsWidth,
                    height: ceil(windowBounds.height * 2 / 3))
            } else {
                // Present the view in a popover anchored to the button
                presentedVC.modalPresentationStyle = .popover
                presentedVC.popoverPresentationController?.barButtonItem = button
                presentedVC.popoverPresentationController?.permittedArrowDirections = .up
            }
            
        }
        present(presentedVC, animated: true)
    }
    
    
    // MARK: - PiwigoHUD
    @MainActor
    func showHUD(withTitle title: String, detail: String? = nil, minWidth: CGFloat = 200,
                 buttonTitle: String? = nil, buttonTarget: UIViewController? = nil, buttonSelector: Selector? = nil,
                 inMode mode: pwgHudMode = .indeterminate, completion: (() -> Void)? = nil) {
        // Remove an existing HUD if needed
        if let hud = self.view.viewWithTag(pwgTagHUD) as? PiwigoHUD {
            hud.removeFromSuperview()
        }
        // Create the HUD
        guard let hud = UINib(nibName: "PiwigoHUD", bundle: nil).instantiate(withOwner: nil)[0] as? PiwigoHUD
        else { preconditionFailure("PiwigoHUD not found/instantiated") }
        hud.show(withTitle: title, detail: detail, minWidth: minWidth,
                 buttonTitle: buttonTitle, buttonTarget: buttonTarget, buttonSelector: buttonSelector,
                 inMode: mode, view: self.view, completion: completion)
    }
    
    @MainActor
    func isShowingHUD() -> Bool {
        if let _ = self.view.viewWithTag(pwgTagHUD) as? PiwigoHUD {
            return true
        }
        return false
    }
    
    @MainActor
    func updateHUD(title: String? = nil, detail: String? = nil,
                   buttonTitle: String? = nil, buttonTarget: UIViewController? = nil, buttonSelector: Selector? = nil,
                   inMode mode: pwgHudMode? = nil) {
        // Retrieve the existing HUD
        if let hud = self.view.viewWithTag(pwgTagHUD) as? PiwigoHUD {
            hud.update(title: title, detail: detail,
                       buttonTitle: buttonTitle, buttonTarget: buttonTarget, buttonSelector: buttonSelector,
                       inMode: mode)
        }
    }
    
    @MainActor
    func updateHUD(withProgress progress: Float) {
        if let hud = self.view.viewWithTag(pwgTagHUD) as? PiwigoHUD {
            hud.progressView.progress = progress
        }
    }

    @MainActor
    func updateHUDwithSuccess(completion: @escaping () -> Void) {
        // Retrieve the existing HUD
        if let hud = self.view.viewWithTag(pwgTagHUD) as? PiwigoHUD {
            // Show "Complete" icon and text
            hud.update(title: String(localized: "completeHUD_label", comment: "Complete"),
                       detail: nil, inMode: .success)
        }
        completion()
    }

    @MainActor
    func hideHUD(afterDelay delay:Int, completion: @escaping () -> Void) {
        let deadlineTime = DispatchTime.now() + .milliseconds(delay)
        DispatchQueue.main.asyncAfter(deadline: deadlineTime) {
            // Hide and remove the HUD
            self.hideHUD(completion: { completion() })
        }
    }

    @available(*, renamed: "hideHUD()")
    @MainActor
    func hideHUD(completion: @escaping () -> Void) {
        Task {
            await hideHUD()
            completion()
        }
    }
    
    @MainActor
    func hideHUD() async {
        // Hide and remove the HUD
        if let hud = self.view.viewWithTag(pwgTagHUD) as? PiwigoHUD {
            hud.hide()
        }
    }

    
    // MARK: - Dismiss Alert Views
    @MainActor
    func dismissPiwigoError(withTitle title:String, message:String = "", errorMessage:String = "",
                            completion: @escaping () -> Void) {
        // Prepare message
        var wholeMessage = message
        if errorMessage.count > 0 {
            wholeMessage.append("\n(" + errorMessage + ")")
        }
        
        // Prepare actions
        let dismissAction = UIAlertAction(title: Localized.dismiss,
                                          style: .cancel) { _ in completion() }

        // Present alert
        self.presentPiwigoAlert(withTitle: title, message: wholeMessage,
                                actions: [dismissAction])
    }

    @available(*, renamed: "cancelDismissPiwigoError(withTitle:message:errorMessage:cancel:)")
    @MainActor
    func cancelDismissPiwigoError(withTitle title:String, message:String = "", errorMessage:String = "",
                                  cancel: @escaping () -> Void, dismiss: @escaping () -> Void) {
        Task {
            await cancelDismissPiwigoError(withTitle: title, message: message, errorMessage: errorMessage, cancel: cancel)
            dismiss()
        }
    }
    
    @MainActor
    func cancelDismissPiwigoError(withTitle title:String, message:String = "", errorMessage:String = "",
                                  cancel: @escaping () -> Void) async {
        // Prepare message
        var wholeMessage = message
        if errorMessage.count > 0 {
            wholeMessage.append("\n(" + errorMessage + ")")
        }
        
        // Prepare actions
        let cancelAction = UIAlertAction(title: Localized.cancel,
                                         style: .cancel) { _ in cancel() }
        return await withCheckedContinuation { continuation in
            let dismissAction = UIAlertAction(title: Localized.dismiss,
                                              style: .default) { _ in continuation.resume(returning: ()) }
            
            // Present alert
            self.presentPiwigoAlert(withTitle: title, message: wholeMessage,
                                    actions: [cancelAction, dismissAction])
        }
    }

    @MainActor
    func dismissRetryPiwigoError(withTitle title:String, message:String = "", errorMessage:String = "",
                                 dismiss: @escaping () -> Void, retry: @escaping () -> Void) {
        // Prepare message
        var wholeMessage = message
        if errorMessage.count > 0 {
            wholeMessage.append("\n(" + errorMessage + ")")
        }
        
        // Prepare actions
        let dismissAction = UIAlertAction(title: Localized.dismiss,
                                          style: .cancel) { _ in dismiss() }
        let retryAction = UIAlertAction(title: String(localized: "alertRetryButton", comment:"Retry"),
                                        style: .default) { _ in retry() }

        // Present alert
        self.presentPiwigoAlert(withTitle: title, message: wholeMessage,
                                actions: [dismissAction, retryAction])
    }

    @MainActor
    func cancelDismissRetryPiwigoError(withTitle title:String, message:String = "", errorMessage:String = "",
                        cancel: @escaping () -> Void, dismiss: @escaping () -> Void, retry: @escaping () -> Void) {
        // Prepare message
        var wholeMessage = message
        if errorMessage.count > 0 {
            wholeMessage.append("\n(" + errorMessage + ")")
        }
        
        // Prepare actions
        let cancelAction = UIAlertAction(title: Localized.cancel,
                                         style: .cancel) { _ in cancel() }
        let dismissAction = UIAlertAction(title: Localized.dismiss,
                                          style: .default) { _ in dismiss() }
        let retryAction = UIAlertAction(title: String(localized: "alertRetryButton", comment:"Retry"),
                                        style: .default) { _ in retry() }

        // Present alert
        self.presentPiwigoAlert(withTitle: title, message: wholeMessage,
                                actions: [cancelAction, dismissAction, retryAction])
    }

    @MainActor
    func presentPiwigoAlert(withTitle title: String, message: String, actions: [UIAlertAction]) {
        // Create alert view controller
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)

        // Add actions
        for action in actions {
            alert.addAction(action)
        }
        
        // Present alert
        alert.view.tintColor = PwgColor.tintColor
        alert.overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
        self.present(alert, animated: true) {
            // Bugfix: iOS9 - Tint not fully Applied without Reapplying
            alert.view.tintColor = PwgColor.tintColor
        }
    }
}


// MARK: - Action Sheets
extension UIAlertController {
    /// Displays the title of an action on several lines, in a taller button, when it is too long
    /// to fit on a single line. By default, iOS reduces the font size instead.
    /// To be called just after having presented the controller with an animation.
    /// - iOS provides no API for that, so the label is searched in the view hierarchy.
    ///   If it isn't found, the button simply keeps its standard appearance.
    @MainActor
    func wrapTitle(of action: UIAlertAction) {
        // The final width of the button is only known once the window is laid out
        transitionCoordinator?.animate(alongsideTransition: { [self] _ in
            view.window?.layoutIfNeeded()
            guard let title = action.title,
                  let label = view.firstLabel(withText: title),
                  let container = label.superview,
                  let button = container.superview
            else { return }
            
            // Does the title fit on a single line?
            /// Accessibility text sizes are already displayed on several lines by iOS.
            let margin: CGFloat = 12
            let maxWidth = button.bounds.width - 2 * margin
            guard label.numberOfLines == 1, maxWidth > 0,
                  label.intrinsicContentSize.width > maxWidth
            else { return }
            
            // Adopt the required height
            label.numberOfLines = 0
            let maxSize = CGSize(width: maxWidth, height: .greatestFiniteMagnitude)
            let height = label.sizeThatFits(maxSize).height.rounded(.up) + 2 * margin
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: height).isActive = true
            
            // iOS keeps the heights of the buttons in cache
            var ancestor: UIView? = label
            while let current = ancestor {
                current.invalidateIntrinsicContentSize()
                current.setNeedsLayout()
                ancestor = current === view ? nil : current.superview
            }
            view.layoutIfNeeded()
        })
    }
}

private extension UIView {
    func firstLabel(withText text: String) -> UILabel? {
        if let label = self as? UILabel { return label.text == text ? label : nil }
        for subview in subviews {
            if let label = subview.firstLabel(withText: text) { return label }
        }
        return nil
    }
}
