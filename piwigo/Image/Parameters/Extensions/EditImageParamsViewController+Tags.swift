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

        // Build the lists of added and removed tags, compared with the tags common to all photos
        // when the view appeared, so that the choices made in successive visits add up
        addedTags = Set(selectedTags.filter { tag in originalTags.contains(where: { $0.pwgID == tag.pwgID }) == false })
        removedTags = Set(originalTags.filter { tag in selectedTags.contains(where: { $0.pwgID == tag.pwgID }) == false })

        // Update common tag list and remember to update image info if needed
        let wasUpdating = shouldUpdateTags
        shouldUpdateTags = addedTags.isEmpty == false || removedTags.isEmpty == false
        commonTags = Set(selectedTags)
        if shouldUpdateTags || wasUpdating {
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
