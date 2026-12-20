//
//  ImageHeaderReusableView.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 26/05/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import CoreLocation
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

@MainActor
protocol ImageHeaderDelegate: NSObjectProtocol {
    func changeImageGrouping(for group: pwgImageGroup)
    func didSelectImagesOfSection(_ section: Int)
}

final class ImageHeaderReusableView: UICollectionReusableView
{
    var section = 0
    private var locationHash = Int.zero
    
    weak var imageHeaderDelegate: (any ImageHeaderDelegate)?

    @IBOutlet weak var albumDesc: UITextView!
    @IBOutlet weak var albumDescHeight: NSLayoutConstraint!
    @IBOutlet weak var mainLabel: UILabel!
    @IBOutlet weak var detailLabel: UILabel!
    @IBOutlet weak var selectButton: UIButton!
    
    func config(with images: [Image], sortKey: String,
                section: Int, selectState: SelectButtonState,
                album description: NSAttributedString = NSAttributedString(), size: CGSize = CGSize.zero)
    {
        // Keep section for future use
        self.section = section

        // Set album description label
        albumDesc?.contentSize = size
        albumDesc?.textContainerInset = .zero
        albumDesc?.textContainer.widthTracksTextView = false
        albumDesc?.textContainer.lineBreakMode = .byWordWrapping
        if size == CGSize.zero {
            albumDesc?.text = ""
            albumDescHeight?.constant = 0
        } else {
            albumDescHeight?.constant = size.height
        }
        
        // Set colors
        applyColorPalette(withDescription: description)

        // Get date labels from images in section
        var dates = ("", "")
        switch sortKey {
        case #keyPath(Image.dateCreated):
            let dateIntervals = images.map {$0.dateCreated}
            dates = AlbumUtilities.getDateLabels(for: dateIntervals, arePwgDates: true,
                                                 preferredContenSize: traitCollection.preferredContentSizeCategory,
                                                 width: bounds.width)
        case #keyPath(Image.datePosted):
            let dateIntervals = images.map {$0.datePosted}
            dates = AlbumUtilities.getDateLabels(for: dateIntervals, arePwgDates: true,
                                                 preferredContenSize: traitCollection.preferredContentSizeCategory,
                                                 width: bounds.width)
        default:
            dates = (" ", " ")
            break
        }
        
        // Set labels from dates and place name
        self.mainLabel?.text = dates.0
        if traitCollection.preferredContentSizeCategory >= .accessibilityMedium {
            self.detailLabel.text = nil
        }
        else if images.isEmpty {
            self.detailLabel.text = dates.1
        }
        else {
            // Determine location from images in section
            let location = AlbumUtilities.getLocation(of: images)
            LocationProvider.shared.getPlaceName(for: location) { [self] placeName, streetName in
                if placeName.isEmpty {
                    self.detailLabel?.text = dates.1
                } else if streetName.isEmpty {
                    self.detailLabel?.text = placeName
                } else {
                    self.detailLabel?.text = unsafe String(format: "%@ • %@", placeName, streetName)
                }
            } pending: { hash in
                // Show date details until place name availability
                self.detailLabel?.text = dates.1
                // Register location provider
                self.locationHash = hash
                NotificationCenter.default.addObserver(self, selector: #selector(self.updateDetailLabel(_:)),
                                                       name: Notification.Name.pwgPlaceNamesAvailable, object: nil)
            } failure: {
                self.detailLabel.text = dates.1
            }
        }

        // Select/deselect button
        selectButton?.layer.cornerRadius = 13.0
        selectButton?.setTitle(forState: selectState)
    }
    
    @MainActor
    func applyColorPalette(withDescription description: NSAttributedString) {
        if #available(iOS 26.0, *) {
            backgroundColor = .clear
        } else {
            backgroundColor = PwgColor.background.withAlphaComponent(0.75)
        }
        mainLabel?.textColor = PwgColor.leftLabel
        detailLabel?.textColor = PwgColor.rightLabel
        selectButton?.backgroundColor = PwgColor.background
        selectButton?.layer.shadowColor = UIVars.shared.isDarkPaletteActive ? UIColor.white.cgColor : UIColor.black.cgColor
        selectButton?.layer.shadowOpacity = UIVars.shared.isDarkPaletteActive ? 0.7 : 0.3
        albumDesc?.attributedText = description.adaptingTextColorPreservingHue(to: PwgColor.background, defaultColor: PwgColor.header)
        albumDesc?.linkTextAttributes = [NSAttributedString.Key.underlineStyle: NSUnderlineStyle.single.rawValue,
                                         NSAttributedString.Key.underlineColor: PwgColor.header]
    }
    
    @objc func updateDetailLabel(_ notification: NSNotification) {
        guard let info = notification.userInfo,
              let hash = info["hash"] as? Int, hash == locationHash,
              let placeName = info["placeName"] as? String,
              let streetName = info["streetName"] as? String
        else { return }
        
        // Update detail label
        if streetName.isEmpty {
            self.detailLabel.text = placeName
        } else {
            self.detailLabel.text = unsafe String(format: "%@ • %@", placeName, streetName)
        }
        NotificationCenter.default.removeObserver(self, name: Notification.Name.pwgPlaceNamesAvailable, object: nil)
    }

    @IBAction func tappedSelectButton(_ sender: Any) {
        // Select/deselect images
        imageHeaderDelegate?.didSelectImagesOfSection(section)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        
        mainLabel.text = ""
        detailLabel.text = ""
        selectButton.setTitle("", for: .normal)
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
