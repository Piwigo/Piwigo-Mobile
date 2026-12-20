//
//  PasteboardImagesHeaderReusableView.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 06/12/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import UIKit
import PwgUIKit

@MainActor
@objc protocol PasteboardImagesHeaderDelegate: NSObjectProtocol {
    func didSelectImagesOfSection()
}

class PasteboardImagesHeaderReusableView: UICollectionReusableView {
    
    // MARK: - View
    @objc weak var headerDelegate: (any PasteboardImagesHeaderDelegate)?

    @IBOutlet weak var headerLabel: UILabel!
    @IBOutlet weak var selectButton: UIButton!
    
    func configure(with selectState: SelectButtonState) {
        
        // General settings
        if #available(iOS 26.0, *) {
            backgroundColor = .clear
        } else {
            backgroundColor = PwgColor.background.withAlphaComponent(0.75)
        }

        // Data label used when place name known
        headerLabel.textColor = PwgColor.header
        headerLabel.text = String(localized: "categoryUpload_pasteboard", comment: "Clipboard")

        // Select/deselect button
        selectButton.layer.cornerRadius = 13.0
        selectButton.setTitle(forState: selectState)
    }

    @IBAction func tappedSelectButton(_ sender: Any) {
        // Select/deselect images
        headerDelegate?.didSelectImagesOfSection()
    }

    override func prepareForReuse() {
        super.prepareForReuse()

        headerLabel.text = ""
        selectButton.setTitle("", for: .normal)
        selectButton.backgroundColor = PwgColor.background
    }
}
