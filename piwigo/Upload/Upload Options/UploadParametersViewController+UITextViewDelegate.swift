//
//  UploadParametersViewController+UITextViewDelegate.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/05/2025.
//  Copyright © 2025 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgUIKit

extension UploadParametersViewController: UITextViewDelegate {
    
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        let finalString = (textView.text as NSString).replacingCharacters(in: range, with: text)
        commonComment = finalString
        // Tapping the description changes nothing, only typing does
        textView.textColor = shouldUpdateComment ? PwgColor.orange : PwgColor.rightLabel
        return true
    }

    func textViewShouldEndEditing(_ textView: UITextView) -> Bool {
        paramsTableView.endEditing(true)
        return true
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        commonComment = textView.text
    }
}
