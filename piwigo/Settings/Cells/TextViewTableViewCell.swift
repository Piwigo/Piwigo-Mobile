//
//  TextViewTableViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 22 September 2025.
//  Copyright © 2025 Piwigo.org. All rights reserved.
//

import UIKit
import PwgUIKit

final class TextViewTableViewCell: UITableViewCell {
    
    @IBOutlet private weak var label: UILabel!
    @IBOutlet weak var textView: UITextView!
    @IBOutlet weak var textViewHeight: NSLayoutConstraint!
    
    /// Text presented in the text view while it is empty, e.g. the description of the photo shown
    /// when the descriptions of the selected photos differ
    private let placeholderLabel = UILabel()
    
    override func awakeFromNib() {
        // Initialization code
        super.awakeFromNib()

        // Nibs are loaded on the main thread, but awakeFromNib() is not isolated
        MainActor.assumeIsolated {
            label.text = String(localized: "editImageDetails_description", comment: "Description")
            textView.accessibilityLabel = label.text
            textView.layer.cornerRadius = 8.0
            
            // Placeholder, placed where the text begins
            placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
            placeholderLabel.numberOfLines = 0
            placeholderLabel.isUserInteractionEnabled = false
            placeholderLabel.isHidden = true
            textView.addSubview(placeholderLabel)
            let inset = textView.textContainerInset
            let padding = textView.textContainer.lineFragmentPadding
            let frame = textView.frameLayoutGuide
            NSLayoutConstraint.activate([
                placeholderLabel.topAnchor.constraint(equalTo: frame.topAnchor, constant: inset.top),
                placeholderLabel.leadingAnchor.constraint(equalTo: frame.leadingAnchor, constant: inset.left + padding),
                placeholderLabel.trailingAnchor.constraint(equalTo: frame.trailingAnchor, constant: -(inset.right + padding)),
                placeholderLabel.bottomAnchor.constraint(lessThanOrEqualTo: frame.bottomAnchor, constant: -inset.bottom)
            ])
            NotificationCenter.default.addObserver(self, selector: #selector(updatePlaceholderVisibility),
                                                   name: UITextView.textDidChangeNotification, object: textView)
        }
    }
    
    /// - Parameter placeholder: presented while the text view is empty, none if empty
    func setPlaceholder(_ placeholder: String) {
        placeholderLabel.text = placeholder
        placeholderLabel.font = textView.font ?? .preferredFont(forTextStyle: .body)
        placeholderLabel.textColor = PwgColor.placeHolder
        updatePlaceholderVisibility()
    }
    
    @objc private func updatePlaceholderVisibility() {
        placeholderLabel.isHidden = textView.text.isEmpty == false || (placeholderLabel.text ?? "").isEmpty
    }

    /// - Parameter showsLabel: false when the header of the section already names the text
    func config(withText description: String?, inColor color: UIColor?, showsLabel: Bool = true) {
        // Cell background
        backgroundColor = PwgColor.background

        // Cell label
        label.textColor = PwgColor.leftLabel
        if showsLabel == false { label.text = "" }

        // Cell text view
        textView.text = description
        textView.textColor = color
        textView.backgroundColor = PwgColor.background
        textView.keyboardAppearance = UIVars.shared.isDarkPaletteActive ? .dark : .default
        textViewHeight.constant = UIFont.preferredFont(forTextStyle: .body).lineHeight * 23.0
        updatePlaceholderVisibility()
    }

    override func prepareForReuse() {
        super.prepareForReuse()

        textView.delegate = nil
        textView.text = ""
        setPlaceholder("")
    }
}
