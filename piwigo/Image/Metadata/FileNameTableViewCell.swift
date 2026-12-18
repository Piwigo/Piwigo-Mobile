//
//  FileNameTableViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 10/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Name of the original file in the summary of the metadata, without its extension,
//  which the users who can edit the image rename in place. The format of the file is
//  presented in a badge on the right and is kept when the file is renamed.
//

import UIKit
import PwgUIKit

final class FileNameTableViewCell: UITableViewCell
{
    static let reuseIdentifier = "FileNameTableViewCell"

    /// Called with the new name, without extension, when the user ends editing a different name
    var onRename: ((String) -> Void)?

    private let textField = UITextField()
    private var originalName = ""

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.adjustsFontForContentSizeCategory = true
        textField.borderStyle = .none
        textField.clearButtonMode = .whileEditing
        textField.autocapitalizationType = .none
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        textField.returnKeyType = .done
        textField.accessibilityIdentifier = "File Name"
        textField.delegate = self
        contentView.addSubview(textField)
        let margins = contentView.layoutMarginsGuide
        let vertMargin = TableViewUtilities.vertMargin
        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            textField.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            textField.topAnchor.constraint(equalTo: contentView.topAnchor, constant: vertMargin),
            textField.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -vertMargin)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Presents the name, which the user can edit or not
    func configure(with name: String, isEditable: Bool) {
        backgroundColor = PwgColor.cellBackground
        originalName = name
        textField.text = name
        textField.font = UIFont.preferredFont(forTextStyle: .body)
        textField.textColor = PwgColor.leftLabel
        textField.tintColor = PwgColor.tintColor
        textField.keyboardAppearance = UIVars.shared.isDarkPaletteActive ? .dark : .default
        textField.placeholder = String(localized: "renameImage_title", comment: "Original File")
        textField.isEnabled = isEditable
    }

    /// Ends the editing without renaming the file
    func cancelEditing() {
        textField.text = originalName
        textField.resignFirstResponder()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onRename = nil
        textField.text = ""
    }
}


// MARK: - UITextFieldDelegate
extension FileNameTableViewCell: UITextFieldDelegate
{
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        let name = (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty name is not accepted: the previous one is restored
        guard name.isEmpty == false, name.contains("/") == false else {
            textField.text = originalName
            return
        }
        textField.text = name
        guard name != originalName else { return }
        onRename?(name)
    }
}
