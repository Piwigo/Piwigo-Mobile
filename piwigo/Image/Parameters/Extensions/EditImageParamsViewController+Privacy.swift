//
//  EditImageParamsViewController+Privacy.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/12/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import UIKit
import PwgKit

// MARK: - SelectPrivacyDelegate Methods
extension EditImageParamsViewController: SelectPrivacyDelegate
{
    func didSelectPrivacyLevel(_ privacyLevel: pwgPrivacy) {
        // Check if the user decided to leave the Edit mode
        /// The editor of the metadata panel remains on screen when the selector is dismissed
        if isEmbedded == false, !(navigationController?.visibleViewController is EditImageParamsViewController) {
            // Returned to image
            delegate?.didFinishEditingParameters()
            return
        }

        // Update image parameter?
        if privacyLevel.rawValue != commonPrivacyLevel {
            // Remember to update image info
            shouldUpdatePrivacyLevel = true
            commonPrivacyLevel = privacyLevel.rawValue

            // Refresh table row
            editImageParamsTableView.reloadRows(at: [privacyIndexPath], with: .automatic)
        }
    }
    
    /// The row of the privacy level, after the tags which only administrators have
    var privacyIndexPath: IndexPath {
        var row = EditImageParamsOrder.privacy.rawValue
        row -= hasDatePicker ? 0 : 1
        row -= hasTimePicker ? 0 : 1
        row -= userData.hasAdminRights ? 0 : 1
        return IndexPath(row: row - rowOffset, section: 0)
    }
}
