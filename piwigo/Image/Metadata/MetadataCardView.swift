//
//  MetadataCardView.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 28/10/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Card floating over the photo on iPad, presenting the metadata table.
//

import UIKit
import PwgKit
import PwgUIKit

/// Card floating over the photo, presenting the metadata table below a title and a close button.
/// The user drags the card by its title, and it settles in the nearest corner.
/// The grabber resizes it: it is on the edge which is free to move, i.e. the bottom edge
/// when the card is in a top corner, and the top edge when it is in a bottom corner.
final class MetadataCardView: UIView, UIGestureRecognizerDelegate
{
    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        var isTop: Bool { return self == .topLeft || self == .topRight }
    }
    
    // MARK: - Dimensions
    static let width: CGFloat = pwgPadSubViewWidth
    static let headerHeight: CGFloat = 56
    static let footerHeight: CGFloat = 24
    /// Height of the area resizing the card, inside and outside the card
    private static let resizeAreaHeight: CGFloat = 24
    private static let resizeAreaOutset: CGFloat = 12
    static func preferredHeight(contentHeight: CGFloat) -> CGFloat {
        return headerHeight + contentHeight + footerHeight
    }
    
    // MARK: - Views
    var onClose: (() -> Void)?
    let panGesture = UIPanGestureRecognizer()
    let resizeGesture = UIPanGestureRecognizer()
    private let effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let grabber = UIView()
    private var grabberTop: NSLayoutConstraint?
    private var grabberBottom: NSLayoutConstraint?
    /// The grabber is on the edge opposite to the one kept in place
    var corner: Corner {
        didSet {
            guard corner.isTop != oldValue.isTop else { return }
            updateGrabberPosition()
        }
    }
    /// "Information" by default
    var title: String? {
        get { return titleLabel.text }
        set { titleLabel.text = newValue }
    }
    
    // MARK: - Initialisation
    /// The card is created with its frame: its constraints cannot be satisfied at a zero size,
    /// and the table lays itself out as soon as it is configured, before the card is presented.
    init(contentView: UIView, corner: Corner, frame: CGRect) {
        self.corner = corner
        super.init(frame: frame)
        
        // Shadow, around a view clipping its content to rounded corners
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 20
        layer.shadowOffset = CGSize(width: 0, height: 8)
        accessibilityIdentifier = "ImageMetadataCard"
        
        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.layer.cornerRadius = 24
        effectView.layer.cornerCurve = .continuous
        effectView.clipsToBounds = true
        addSubview(effectView)
        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        
        // Title
        titleLabel.text = String(localized: "imageInfo_title", comment: "Information")
        titleLabel.font = .systemFont(ofSize: 28, weight: .semibold)
        titleLabel.textColor = PwgColor.leftLabel
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.accessibilityTraits = .header
        
        // Close button
        closeButton.setImage(UIImage(systemName: "xmark",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)),
                             for: .normal)
        closeButton.tintColor = PwgColor.leftLabel
        closeButton.accessibilityLabel = Localized.dismiss
        closeButton.accessibilityIdentifier = "closeMetadata"
        closeButton.addTarget(self, action: #selector(didTapClose), for: .touchUpInside)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        
        // Grabber
        grabber.backgroundColor = PwgColor.rightLabel.withAlphaComponent(0.6)
        grabber.layer.cornerRadius = 2.5
        grabber.translatesAutoresizingMaskIntoConstraints = false
        
        // Table
        contentView.translatesAutoresizingMaskIntoConstraints = false
        
        let container = effectView.contentView
        container.addSubview(contentView)
        container.addSubview(titleLabel)
        container.addSubview(closeButton)
        container.addSubview(grabber)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: container.topAnchor, constant: Self.headerHeight / 2 + 4),
            closeButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44),
            contentView.topAnchor.constraint(equalTo: container.topAnchor, constant: Self.headerHeight),
            contentView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -Self.footerHeight),
            contentView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            grabber.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            grabber.widthAnchor.constraint(equalToConstant: 36),
            grabber.heightAnchor.constraint(equalToConstant: 5)
        ])
        
        grabberTop = grabber.topAnchor.constraint(equalTo: container.topAnchor, constant: 6)
        grabberBottom = grabber.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10)
        updateGrabberPosition()
        
        // The card is dragged by its title and resized with its grabber, not by the table
        for gesture in [panGesture, resizeGesture] {
            gesture.maximumNumberOfTouches = 1
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
        
        // Colors follow the palette of the app
        applyColorPalette()
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // The palette of the app is independent from the appearance of the system:
        /// the material, the label colors and the map in the table adopt that of the palette.
        overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
        /// The dark palette has its own background, which the material would only approximate: it is the one of the Settings
        effectView.contentView.backgroundColor = UIVars.shared.isDarkPaletteActive ? PwgColor.background : nil
        titleLabel.textColor = PwgColor.leftLabel
        closeButton.tintColor = PwgColor.leftLabel
        grabber.backgroundColor = PwgColor.rightLabel.withAlphaComponent(0.6)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 24).cgPath
    }
    
    private func updateGrabberPosition() {
        // Deactivated first: both constraints would conflict with the height of the grabber
        grabberTop?.isActive = false
        grabberBottom?.isActive = false
        (corner.isTop ? grabberBottom : grabberTop)?.isActive = true
    }
    
    
    // MARK: - Actions
    @objc private func didTapClose() {
        onClose?()
    }
    
    /// The edge holding the grabber can be caught slightly outside the card
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        var area = bounds
        area.size.height += Self.resizeAreaOutset
        if corner.isTop == false { area.origin.y -= Self.resizeAreaOutset }
        return area.contains(point)
    }
    
    private func isInResizeArea(_ y: CGFloat) -> Bool {
        return corner.isTop ? y > bounds.height - Self.resizeAreaHeight : y < Self.resizeAreaHeight
    }
    
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let y = touch.location(in: self).y
        if gestureRecognizer === resizeGesture { return isInResizeArea(y) }
        return isInResizeArea(y) == false && (y < Self.headerHeight || y > bounds.height - Self.footerHeight)
    }
}
