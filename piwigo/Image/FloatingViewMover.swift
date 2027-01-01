//
//  FloatingViewMover.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 01/01/2027.
//  Copyright © 2027 Piwigo.org. All rights reserved.
//
//  Lets the user move a view anywhere above the photo (iPad).
//  The view remains inside the area left free by the bars, whatever the orientation and the size of the window.
//  It goes back to its default place when it is dropped close to it.
//

import UIKit

@MainActor
final class FloatingViewMover: NSObject {
    
    /// Views which can be moved
    enum Kind {
        case description, rating
    }
    
    /// Centres of the views chosen by the user, relative to the size of their container.
    /// Shared by all images and kept in memory, as the corner of the card presenting the metadata.
    private static var positions = [Kind : CGPoint]()
    
    private static let margin: CGFloat = 8
    private static let snapDistance: CGFloat = 24
    
    private let kind: Kind
    private weak var view: UIView?
    private let defaultConstraints: [NSLayoutConstraint]    // Strong references: they are not always active
    private var floatingConstraints = [NSLayoutConstraint]()
    
    /// Tells whether a touch may move the view, always if nil
    var shouldMove: ((UITouch) -> Bool)?
    /// Called when the view was moved by the user
    var onMove: (() -> Void)?
    
    /// Did the user move the view?
    var isMoved: Bool { return Self.positions[kind] != nil }
    
    /// - defaultConstraints place the view when the user did not move it.
    init(view: UIView, kind: Kind, defaultConstraints: [NSLayoutConstraint]) {
        self.kind = kind
        self.view = view
        self.defaultConstraints = defaultConstraints
        super.init()
        
        let pan = UIPanGestureRecognizer(target: self, action: #selector(didPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }
    
    /// Places the view where the user left it
    func applyPosition() {
        guard let view, let container = view.superview else { return }
        NSLayoutConstraint.deactivate(floatingConstraints)
        floatingConstraints = []
        guard let position = Self.positions[kind]
        else {
            NSLayoutConstraint.activate(defaultConstraints)
            return
        }
        
        // Relative position, followed during rotations…
        let centerX = NSLayoutConstraint(item: view, attribute: .centerX, relatedBy: .equal,
                                         toItem: container, attribute: .right, multiplier: max(position.x, 0.001), constant: 0)
        let centerY = NSLayoutConstraint(item: view, attribute: .centerY, relatedBy: .equal,
                                         toItem: container, attribute: .bottom, multiplier: max(position.y, 0.001), constant: 0)
        centerX.priority = .defaultHigh
        centerY.priority = .defaultHigh
        
        // … inside the area left free by the bars
        let area = container.safeAreaLayoutGuide
        let limits = [
            view.leftAnchor.constraint(greaterThanOrEqualTo: area.leftAnchor, constant: Self.margin),
            view.rightAnchor.constraint(lessThanOrEqualTo: area.rightAnchor, constant: -Self.margin),
            view.topAnchor.constraint(greaterThanOrEqualTo: area.topAnchor, constant: Self.margin),
            view.bottomAnchor.constraint(lessThanOrEqualTo: area.bottomAnchor, constant: -Self.margin)
        ]
        limits.forEach({ $0.priority = UILayoutPriority(999) })
        floatingConstraints = [centerX, centerY] + limits
        NSLayoutConstraint.deactivate(defaultConstraints)
        NSLayoutConstraint.activate(floatingConstraints)
    }
    
    /// The view follows the finger
    @objc private func didPan(_ gesture: UIPanGestureRecognizer) {
        guard let view, let container = view.superview else { return }
        switch gesture.state {
        case .changed:
            let translation = gesture.translation(in: container)
            let center = nearestCenter(to: CGPoint(x: view.center.x + translation.x,
                                                   y: view.center.y + translation.y))
            view.transform = CGAffineTransform(translationX: center.x - view.center.x,
                                               y: center.y - view.center.y)
            
        case .ended, .cancelled, .failed:
            // Where was the view dropped?
            let size = container.bounds.size
            let dropped = CGPoint(x: view.center.x + view.transform.tx, y: view.center.y + view.transform.ty)
            view.transform = .identity
            guard size.width > 0, size.height > 0 else { return }
            
            // Go back to the default place if it is close, stay there otherwise
            Self.positions[kind] = nil
            applyPosition()
            container.layoutIfNeeded()
            if hypot(view.center.x - dropped.x, view.center.y - dropped.y) > Self.snapDistance {
                Self.positions[kind] = CGPoint(x: dropped.x / size.width, y: dropped.y / size.height)
                applyPosition()
                container.layoutIfNeeded()
            } else {
                view.transform = CGAffineTransform(translationX: dropped.x - view.center.x,
                                                   y: dropped.y - view.center.y)
                UIView.animate(withDuration: 0.25) {
                    view.transform = .identity
                }
            }
            onMove?()
            
        default:
            break
        }
    }
    
    /// Centre keeping the view inside the area left free by the bars
    private func nearestCenter(to center: CGPoint) -> CGPoint {
        guard let view, let container = view.superview else { return center }
        let area = container.bounds.inset(by: container.safeAreaInsets)
            .insetBy(dx: Self.margin + view.bounds.width / 2, dy: Self.margin + view.bounds.height / 2)
        guard area.isNull == false else { return view.center }
        return CGPoint(x: min(max(center.x, area.minX), area.maxX),
                       y: min(max(center.y, area.minY), area.maxY))
    }
}


// MARK: - UIGestureRecognizerDelegate
extension FloatingViewMover: UIGestureRecognizerDelegate {
    
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        return shouldMove?(touch) ?? true
    }
    
    /// Moving the view neither shows another image nor returns to the album
    /// The menu for rating the image is presented when the finger is lifted without having moved the view.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if kind == .rating, let view, otherGestureRecognizer.view?.isDescendant(of: view) == true {
            return true
        }
        return otherGestureRecognizer is UIPanGestureRecognizer
            || otherGestureRecognizer is UISwipeGestureRecognizer
    }
}
