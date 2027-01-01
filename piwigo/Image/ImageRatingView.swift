//
//  ImageRatingView.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 01/01/2027.
//  Copyright © 2027 Piwigo.org. All rights reserved.
//
//  Presents the rate given by the user as a row of stars, and below the score and the number of rates
//  of the image. A tap presents a menu for rating the image. Same style as ImageDescriptionView.
//

import UIKit
import PwgKit
import PwgUIKit

final class ImageRatingView: UIVisualEffectView {
    
    /// Called with the rate chosen by the user
    var onRate: ((Int) -> Void)?
    
    /// iPad: the user may move the view anywhere above the photo
    var mover: FloatingViewMover?
    
    private let starsView = UIStackView()
    private let scoreLabel = UILabel()
    private let button = UIButton(type: .custom)
    
    init() {
        super.init(effect: UIBlurEffect(style: .regular))
        layer.cornerRadius = 20
        layer.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "imageRating"
        
        // Row of stars
        starsView.axis = .horizontal
        starsView.spacing = 4
        
        // Score and number of rates
        scoreLabel.textAlignment = .center
        scoreLabel.adjustsFontForContentSizeCategory = true
        
        // Stars above score
        let stackView = UIStackView(arrangedSubviews: [starsView, scoreLabel])
        stackView.axis = .vertical
        stackView.alignment = .center
        stackView.spacing = 4
        stackView.isUserInteractionEnabled = false
        stackView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stackView)
        
        // The whole view presents the menu
        button.showsMenuAsPrimaryAction = true
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityIdentifier = "rateImage"
        contentView.addSubview(button)
        
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            stackView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            stackView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stackView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            button.topAnchor.constraint(equalTo: contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    @MainActor
    func applyColorPalette() {
        starsView.tintColor = PwgColor.tintColor
        scoreLabel.textColor = PwgColor.text
    }
    
    /// - rating is nil until the server provided it: the image cannot be rated before.
    /// - rateItems are the rates accepted by the server, one per star.
    /// - The stars are only presented to the users who can rate images.
    @MainActor
    func config(withRating rating: ImageUserRating?, rateItems: [Int], canRate: Bool, isRating: Bool) {
        // Stars filled up to the rate given by the user
        /// The first star is filled when the lowest rate was given, even if it is 0: no star is filled when the user did not rate the image.
        let items = rateItems.sorted()
        let nberOfFilledStars = rating?.userRate.map({ rate in items.filter({ $0 <= rate }).count }) ?? 0
        starsView.isHidden = canRate == false
        starsView.arrangedSubviews.forEach({ $0.removeFromSuperview() })
        let starSize = 0.7 * UIFont.preferredFont(forTextStyle: .title3).pointSize
        for index in items.indices {
            let star = UIImageView(image: Self.star(isFilled: index < nberOfFilledStars))
            star.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: starSize)
            star.adjustsImageSizeForAccessibilityContentSizeCategory = true
            starsView.addArrangedSubview(star)
        }
        
        // Score and number of rates
        let footnoteFont = UIFont.preferredFont(forTextStyle: .footnote)
        scoreLabel.font = UIFont.systemFont(ofSize: footnoteFont.pointSize, weight: .light)
        scoreLabel.text = Self.scoreText(for: rating)
        
        // Menu for rating the image
        button.isHidden = canRate == false
        button.isEnabled = rating != nil && isRating == false
        button.menu = menu(forRates: items, nberOfFilledStars: nberOfFilledStars)
        
        // VoiceOver reads the values
        let title = String(localized: "categorySort_ratingScore", comment: "Rating Score")
        button.accessibilityLabel = title
        button.accessibilityValue = "\(nberOfFilledStars)/\(items.count), \(scoreLabel.text ?? "")"
        button.accessibilityHint = String(localized: "imageRating_set", comment: "Set Rating")
        scoreLabel.isAccessibilityElement = canRate == false
        scoreLabel.accessibilityLabel = "\(title), \(scoreLabel.text ?? "")"
    }
    
    private static func star(isFilled: Bool) -> UIImage? {
        return UIImage(systemName: isFilled ? "star.fill" : "star")
    }
    
    /// e.g. "3.40 (1 rate)"
    private static func scoreText(for rating: ImageUserRating?) -> String {
        // Not provided by the server yet
        guard let rating else { return "…" }
        
        // Never rated
        guard let score = rating.rates?.score
        else { return String(localized: "imageRating_none", comment: "No rate") }
        
        let scoreStr = score.formatted(.number.precision(.fractionLength(2)))
        guard let count = rating.rates?.count else { return scoreStr }
        let countStr = String.localizedStringWithFormat(
            String(localized: "imageRating_count", comment: "%lld rates"), count)
        return "\(scoreStr) (\(countStr))"
    }
    
    /// Row of stars similar to the one of the Photos app, list of stars before iOS 17
    private func menu(forRates items: [Int], nberOfFilledStars: Int) -> UIMenu {
        let actions = items.enumerated().map { (index, rate) in
            let title: String, image: UIImage?
            if #available(iOS 17.0, *) {
                /// The title is only read by VoiceOver
                title = "\(rate)"
                image = Self.star(isFilled: index < nberOfFilledStars)
            } else {
                // Fallback on previous version
                title = String(repeating: "★", count: index + 1)
                image = nil
            }
            let action = UIAction(title: title, image: image) { [weak self] _ in
                self?.onRate?(rate)
            }
            action.accessibilityIdentifier = "rate\(rate)"
            return action
        }
        
        var options: UIMenu.Options = .displayInline
        if #available(iOS 17.0, *) {
            options.insert(.displayAsPalette)
        }
        return UIMenu(title: String(localized: "imageRating_set", comment: "Set Rating"),
                      children: [UIMenu(title: "", options: options, children: actions)])
    }
}
