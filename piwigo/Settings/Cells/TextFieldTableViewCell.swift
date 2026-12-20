//
//  TextFieldTableViewCell.h
//  piwigo
//
//  Created by Spencer Baker on 2/2/15.
//  Copyright (c) 2015 bakercrew. All rights reserved.
//
//  Converted to Swift 5 by Eddy Lelièvre-Berna on 12/04/2020.
//

import UIKit
import PwgUIKit

final class TextFieldTableViewCell: UITableViewCell {

    @IBOutlet weak var leftLabel: UILabel!
    @IBOutlet weak var rightTextField: UITextField!
    @IBOutlet weak var topMargin: NSLayoutConstraint!
    @IBOutlet weak var bottomMargin: NSLayoutConstraint!

    func configure(with name:String, input:String, placeHolder:String) {

        // Background color and aspect
        backgroundColor = PwgColor.cellBackground
        topMargin.constant = TableViewUtilities.vertMargin
        bottomMargin.constant = TableViewUtilities.vertMargin

        // Text field name
        leftLabel.textColor = PwgColor.leftLabel
        leftLabel.text = name

        // Text field
        rightTextField.textColor = PwgColor.rightLabel
        rightTextField.text = input
        rightTextField.keyboardAppearance = UIVars.shared.isDarkPaletteActive ? .dark : .default
        rightTextField.attributedPlaceholder = NSAttributedString(string: placeHolder, attributes: [
            NSAttributedString.Key.foregroundColor: PwgColor.placeHolder
        ])
        // The value belongs against the trailing edge, like the detail label of the
        // other rows. NSTextAlignment has no trailing case and .natural means
        // leading, so the alignment is derived from the layout direction.
        rightTextField.textAlignment =
            effectiveUserInterfaceLayoutDirection == .rightToLeft ? .left : .right
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        leftLabel.text = ""
        rightTextField.text = ""
        rightTextField.tag = -1
        rightTextField.delegate = nil
    }
}

// Used to retrieve the indexPath of the cell containing rightTextField
extension UIView {
    func parentTableViewCell() -> UITableViewCell? {
        var view = self.superview
        while view != nil {
            if let cell = view as? UITableViewCell {
                return cell
            }
            view = view?.superview
        }
        return nil
    }
}
