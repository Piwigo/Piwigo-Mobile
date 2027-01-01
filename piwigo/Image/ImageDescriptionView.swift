//
//  ImageDescriptionView.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 22/12/2021.
//  Copyright © 2021 Piwigo.org. All rights reserved.
//

import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

class ImageDescriptionView: UIVisualEffectView {
    
    @IBOutlet weak var descWidth: NSLayoutConstraint!
    @IBOutlet weak var descHeight: NSLayoutConstraint!
    @IBOutlet weak var descOffset: NSLayoutConstraint!
    @IBOutlet weak var descTextView: UITextView!
    
    /// iPad: the user may move the view anywhere above the photo
    private var mover: FloatingViewMover?
    private var isTextScrollable = false
    private static let maxFloatingWidth: CGFloat = 640
    private static let grabberAreaHeight: CGFloat = 16
    private lazy var grabber: UIView = {
        let grabber = UIView()
        grabber.backgroundColor = .tertiaryLabel
        grabber.layer.cornerRadius = 2.5
        grabber.isUserInteractionEnabled = false
        grabber.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(grabber)
        NSLayoutConstraint.activate([
            grabber.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            grabber.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 7),
            grabber.widthAnchor.constraint(equalToConstant: 36),
            grabber.heightAnchor.constraint(equalToConstant: 5)
        ])
        return grabber
    }()
    
    override func awakeFromNib() {
        // Initialization code
        super.awakeFromNib()
    }
    
    @MainActor
    func applyColorPalette(withImage image: Image) {
        // Any description?
        guard let desc = getDescription(forImage: image)
        else { return }
        descTextView.attributedText = desc.adaptingTextColorPreservingHue(to: PwgColor.background, defaultColor: PwgColor.text)
    }
    
    func config(withImage image: Image,
                inViewController viewController: UIViewController, forVideo: Bool) {
        // Should we present a description?
        guard let desc = getDescription(forImage: image)
        else {
            // Hide the description view
            descTextView.text = ""
            self.isHidden = true
            
            // Present the HTML description once converted
            if HTMLDescriptionConverter.shared.isConversionNeeded(for: image) {
                HTMLDescriptionConverter.shared.convertDescription(of: image) { [weak self, weak viewController] in
                    guard let self, let viewController else { return }
                    self.config(withImage: image, inViewController: viewController, forVideo: forVideo)
                }
            }
            return
        }
        descTextView.isHidden = false
        descTextView.attributedText = desc.adaptingTextColorPreservingHue(to: PwgColor.background, defaultColor: PwgColor.text)
        descTextView.linkTextAttributes = [NSAttributedString.Key.underlineStyle: NSUnderlineStyle.single.rawValue,
                                           NSAttributedString.Key.underlineColor: PwgColor.text]
        
        // Don't show the description when the bar is hidden or the metadata panel presented
        let navController = viewController.navigationController
        self.isHidden = viewController.isPageHidingOverlays
        
        // Calculate the available width
        var safeAreaWidth: CGFloat = viewController.view.windowBounds.width
        if let root = navController?.topViewController {
            safeAreaWidth = root.view.bounds.inset(by: root.view.safeAreaInsets).width
        }
        
        // Calc the height required to display the text, corners'width deducted
        let context = NSStringDrawingContext()
        context.minimumScaleFactor = 1.0
        let cornerRadius: CGFloat = 20.0
        let rect = descTextView.attributedText.boundingRect(with: CGSize(width: safeAreaWidth - 2*cornerRadius,
                                                                         height: CGFloat.greatestFiniteMagnitude),
                                                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                            context: context)
        let textHeight = rect.height
        
        // Determine the max height according to device and orientation
        let maxHeight: CGFloat!
        let windowBounds = viewController.view.windowBounds
        let height = windowBounds.height
        if windowBounds.width > windowBounds.height {
            maxHeight = 0.20 * height
        } else {
            maxHeight = 0.23 * height
        }
        
        // The view floats above the photo on iPad
        if viewController.traitCollection.userInterfaceIdiom == .pad {
            configFloatingView(maxWidth: min(safeAreaWidth - 16, Self.maxFloatingWidth),
                               maxHeight: maxHeight, cornerRadius: cornerRadius, forVideo: forVideo)
            return
        }
        
        // Can the description be presented in the provided height?
        if textHeight < maxHeight {
            // Calculate the height (the width should be < safeAreaWidth)
            let requiredHeight = ceil(descTextView.textContainerInset.top + textHeight + descTextView.textContainerInset.bottom)
            // Calculate the optimum size
            let size = descTextView.sizeThatFits(CGSize(width: safeAreaWidth - cornerRadius,
                                                        height: requiredHeight))
            descWidth.constant = size.width + cornerRadius   // Add space taken by corners
            descHeight.constant = size.height
            if #available(iOS 26.0, *) {
                descOffset.constant = forVideo ? 12 : 8
            } else {
                // Fallback on previous version
                descOffset.constant = forVideo ? 12 : 4
            }
            self.layer.cornerRadius = min(cornerRadius, descHeight.constant/2)
            self.layer.masksToBounds = true
        }
        else if rect.width < safeAreaWidth - 4*cornerRadius {
            // Several short lines but the width is smaller than screen width
            descWidth.constant = rect.width + cornerRadius   // Add space taken by corners
            descHeight.constant = min(maxHeight, rect.height)
            if #available(iOS 26.0, *) {
                descOffset.constant = forVideo ? 12 : 8
            } else {
                // Fallback on previous version
                descOffset.constant = forVideo ? 12 : 4
            }
            self.layer.cornerRadius = min(cornerRadius, descHeight.constant/2)
            self.layer.masksToBounds = true
            
            // Scroll text to the top
            descTextView.scrollRangeToVisible(NSRange(location: 0, length: 1))
        }
        else {
            // Several long lines spread over full width for minimising height
            self.layer.cornerRadius = 0            // Disable rounded corner in case user added text
            self.layer.masksToBounds = false
            descWidth.constant = safeAreaWidth
            let height = descTextView.sizeThatFits(CGSize(width: safeAreaWidth,
                                                          height: CGFloat.greatestFiniteMagnitude)).height
            descHeight.constant = min(maxHeight, height)
            descOffset.constant = forVideo ? 12 : 0
            
            // Scroll text to the top
            descTextView.scrollRangeToVisible(NSRange(location: 0, length: 1))
        }
    }
    
    /// The width is limited so that the view can be moved in all directions
    private func configFloatingView(maxWidth: CGFloat, maxHeight: CGFloat, cornerRadius: CGFloat, forVideo: Bool) {
        // Size required by the text, limited to the provided height
        descTextView.textContainerInset = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        let size = descTextView.sizeThatFits(CGSize(width: maxWidth, height: CGFloat.greatestFiniteMagnitude))
        isTextScrollable = size.height > maxHeight
        
        // A long text scrolls: the view is then moved with the grabber presented above it
        let grabberHeight = isTextScrollable ? Self.grabberAreaHeight : 0
        grabber.isHidden = isTextScrollable == false
        descTextView.alwaysBounceVertical = false
        contentView.constraints.first(where: { unsafe $0.firstItem === descTextView && $0.firstAttribute == .top })?
            .constant = grabberHeight
        descWidth.constant = min(maxWidth, ceil(size.width) + 1)
        descHeight.constant = ceil(min(maxHeight, size.height)) + grabberHeight
        if #available(iOS 26.0, *) {
            descOffset.constant = forVideo ? 12 : 8
        } else {
            // Fallback on previous version
            descOffset.constant = forVideo ? 12 : 4
        }
        self.layer.cornerRadius = min(cornerRadius, descHeight.constant/2)
        self.layer.masksToBounds = true
        descTextView.setContentOffset(.zero, animated: false)
        
        // Place the view where the user left it
        if mover == nil, let superview {
            let centerX = superview.constraints.filter({ unsafe $0.firstItem === self && $0.firstAttribute == .centerX })
            let mover = FloatingViewMover(view: self, kind: .description, defaultConstraints: centerX + [descOffset])
            mover.shouldMove = { [weak self] touch in
                guard let self else { return false }
                return isTextScrollable == false || touch.location(in: self).y < Self.grabberAreaHeight + 8
            }
            self.mover = mover
        }
        mover?.applyPosition()
    }
    
    private func getDescription(forImage image: Image) -> NSAttributedString? {
        // HTML or plain?
        if image.commentHTML.string.isEmpty == false {
            return image.commentHTML.withAlignment(.center)
        }
        else if image.commentStr.containsHTML {
            // Presented after the conversion if it contains some text, see config()
            return nil
        }
        else if image.comment.string.isEmpty == false {
            // Configure the description view
            let wholeRange = NSRange(location: 0, length: image.comment.string.count)
            let style = NSMutableParagraphStyle()
            style.alignment = NSTextAlignment.center
            let footNoteFont = UIFont.preferredFont(forTextStyle: .footnote)
            let attributes: [NSAttributedString.Key : Any] = [
                NSAttributedString.Key.foregroundColor: PwgColor.text,
                NSAttributedString.Key.font: UIFont.systemFont(ofSize: footNoteFont.pointSize, weight: .light),
                NSAttributedString.Key.paragraphStyle: style
            ]
            let desc = NSMutableAttributedString(attributedString: image.comment)
            desc.addAttributes(attributes, range: wholeRange)
            return desc
        }
        return nil
    }
}
