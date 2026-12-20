//
//  PhoneTableViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 10/03/2021.
//  Copyright © 2021 Piwigo.org. All rights reserved.
//

import UIKit
import PwgUIKit

final class PhoneTableViewCell: UITableViewCell {
    
    @IBOutlet weak var lightImage: UIButton!
    @IBOutlet weak var lightLabel: UIButton!
    @IBOutlet weak var lightLabelHeight: NSLayoutConstraint!
    @IBOutlet weak var lightButton: UIButton!
    
    @IBOutlet weak var darkImage: UIButton!
    @IBOutlet weak var darkLabel: UIButton!
    @IBOutlet weak var darkLabelHeight: NSLayoutConstraint!
    @IBOutlet weak var darkButton: UIButton!
    
    func configure() {
        // iPhone — light mode
        guard let lightUrl = Bundle.main.url(forResource: "lightPhone", withExtension: "png")
        else { preconditionFailure("!!! Could not find lightPhone image !!!") }
        lightImage.layoutIfNeeded() // Ensure buttonView is in its final size.
        var scale = max(lightImage.traitCollection.displayScale, 1.0)
        var cellSize = CGSizeMake(lightImage.bounds.size.width * scale, lightImage.bounds.size.height * scale)
        /// The type .help prevents the saving of an optimised version in the app bundle
        lightImage.setImage(ImageUtilities.downsample(imageAt: lightUrl, to: cellSize, for: .help), for: .normal)

        // iPhone - dark mode
        guard let darkUrl = Bundle.main.url(forResource: "darkPhone", withExtension: "png")
        else { preconditionFailure("!!! Could not find darkPhone image !!!") }
        darkImage.layoutIfNeeded() // Ensure buttonView is in its final size.
        scale = darkImage.traitCollection.displayScale
        cellSize = CGSizeMake(darkImage.bounds.size.width * scale, darkImage.bounds.size.height * scale)
        darkImage.setImage(ImageUtilities.downsample(imageAt: darkUrl, to: cellSize, for: .help), for: .normal)

        // Labels
        let labelHeight = UIFont.preferredFont(forTextStyle: .footnote).pointSize + TableViewUtilities.vertMargin
        lightLabel.setTitle(String(localized: "settings_lightColor", comment: "Light"), for: .normal)
        lightLabel.setTitleColor(PwgColor.leftLabel, for: .normal)
        lightLabelHeight.constant = labelHeight
        darkLabel.setTitle(String(localized: "settings_darkColor", comment: "Dark"), for: .normal)
        darkLabel.setTitleColor(PwgColor.leftLabel, for: .normal)
        darkLabelHeight.constant = labelHeight

        // Buttons
        let config = UIImage.SymbolConfiguration(pointSize: labelHeight / 2.0, weight: .semibold)
        if UIVars.shared.isDarkPaletteActive {
            lightButton.setImage(UIImage(systemName: "circle", withConfiguration: config), for: .normal)
            lightButton.imageView?.tintColor = PwgColor.rightLabel
            darkButton.setImage(UIImage(systemName: "checkmark.circle.fill", withConfiguration: config), for: .normal)
            darkButton.imageView?.tintColor = PwgColor.orange
        } else {
            lightButton.setImage(UIImage(systemName: "checkmark.circle.fill", withConfiguration: config), for: .normal)
            lightButton.imageView?.tintColor = PwgColor.orange
            darkButton.setImage(UIImage(systemName: "circle", withConfiguration: config), for: .normal)
            darkButton.imageView?.tintColor = PwgColor.rightLabel
        }
    }
        
    @IBAction func didTapLightMode(_ sender: Any) {
        // Select static light mode
        UIVars.shared.isLightPaletteModeActive = true
        UIVars.shared.isDarkPaletteModeActive = false
        UIVars.shared.switchPaletteAutomatically = false

        // Apply light color palette
        UITools.shared.applyColorPalette(for: traitCollection.userInterfaceStyle)
        
        // Update button
        lightButton.setImage(UIImage(systemName: "checkmark.circle.fill"), for: .normal)
        darkButton.setImage(UIImage(systemName: "circle"), for: .normal)
    }
    
    @IBAction func didTapDarkMode(_ sender: Any) {
        // Select static dark mode
        UIVars.shared.isLightPaletteModeActive = false
        UIVars.shared.isDarkPaletteModeActive = true
        UIVars.shared.switchPaletteAutomatically = false

        // Apply dark color palette
        UITools.shared.applyColorPalette(for: traitCollection.userInterfaceStyle)
        
        // Update button
        lightButton.setImage(UIImage(systemName: "circle"), for: .normal)
        darkButton.setImage(UIImage(systemName: "checkmark.circle.fill"), for: .normal)
    }
}
