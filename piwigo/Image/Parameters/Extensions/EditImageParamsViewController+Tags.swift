//
//  EditImageParamsViewController+Tags.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/12/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import UIKit
import PwgKit
import PwgCacheKit

// MARK: - TagsViewControllerDelegate Methods
extension EditImageParamsViewController: TagsViewControllerDelegate
{
    func didSelectTags(_ selectedTags: Set<Tag>) {
        // Check if the user decided to leave the Edit mode
        /// The editor of the metadata panel remains on screen when the selector is dismissed
        if isEmbedded == false, !(navigationController?.visibleViewController is EditImageParamsViewController) {
            // Returned to image
            delegate?.didFinishEditingParameters()
            return
        }

        // Build list of added tags
        addedTags = []
        for tag in selectedTags {
            if commonTags.contains(where: { $0.pwgID == tag.pwgID }) == false {
                addedTags.insert(tag)
            }
        }

        // Build list of removed tags
        removedTags = []
        for tag in commonTags {
            if !selectedTags.contains(where: { $0.pwgID == tag.pwgID }) {
                removedTags.insert(tag)
            }
        }

        // Do we need to update images?
        if (addedTags.isEmpty == false) || (removedTags.isEmpty == false) {
            // Update common tag list and remember to update image info
            shouldUpdateTags = true
            commonTags = Set(selectedTags)

            // Refresh table row
            editImageParamsTableView.reloadRows(at: [tagsIndexPath], with: .automatic)
        }
    }
    
    /// The row of the tags, which only administrators have
    var tagsIndexPath: IndexPath {
        var row: Int = EditImageParamsOrder.tags.rawValue
        row -= !hasDatePicker ? 1 : 0
        row -= !hasTimePicker ? 1 : 0
        return IndexPath(row: row - rowOffset, section: 0)
    }
}
