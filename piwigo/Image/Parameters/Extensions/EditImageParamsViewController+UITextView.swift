//
//  EditImageParamsViewController+UITextView.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/12/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import UIKit
import PwgUIKit

// MARK: - UITextViewDelegate Methods
extension EditImageParamsViewController: UITextViewDelegate
{
    func textViewShouldBeginEditing(_ textView: UITextView) -> Bool {
        // Hide picker if necessary
        removePickersIfNeeded()

        // Will tell onKeyboardDidShow() which cell is being edited
        editedRow = descriptionIndexPath
        return true
    }
    
    /// The row of the description
    var descriptionIndexPath: IndexPath {
        let rowIndex = EditImageParamsOrder.desc.rawValue - (hasDatePicker ? 0 : 1)
                                                          - (hasTimePicker ? 0 : 1)
                                                          - (userData.hasAdminRights ? 0 : 1)
        return IndexPath(row: rowIndex - rowOffset, section: 0)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        let finalString = (textView.text as NSString).replacingCharacters(in: range, with: text)
        commonComment = finalString
        // Tapping the description does not change those of the photos, only typing does.
        // When the descriptions differ, any edit is a change. Otherwise, it must differ from the original one.
        let wasUpdating = shouldUpdateComment
        shouldUpdateComment = commentsDiffer || commonComment != originalComment
        textView.textColor = shouldUpdateComment ? PwgColor.orange : PwgColor.rightLabel
        // The placeholder no longer presents the description of the photo shown
        if shouldUpdateComment != wasUpdating { updatePlaceholders() }
        return true
    }

    func textViewShouldEndEditing(_ textView: UITextView) -> Bool {
        editImageParamsTableView.endEditing(true)
        return true
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        commonComment = textView.text
    }
}
