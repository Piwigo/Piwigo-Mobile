//
//  EditImageParamsViewController+ThumbnailCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/12/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

// MARK: - EditImageThumbnailCellDelegate Methods
extension EditImageParamsViewController: EditImageThumbnailCellDelegate
{
    func didDeselectImage(withID imageID: Int64) {
        // Hide picker if needed
        let indexPath = IndexPath(row: EditImageParamsOrder.datePicker.rawValue - rowOffset, section: 0)
        if hasDatePicker {
            // Found a picker, so remove it
            hasDatePicker = false
            editImageParamsTableView.beginUpdates()
            editImageParamsTableView.deleteRows(at: [indexPath], with: .fade)
            editImageParamsTableView.endUpdates()
        }

        // Update data source
        let timeInterval = commonDateCreated.timeIntervalSince(oldCreationDate)
        images.removeAll(where: {$0.pwgID == imageID})

        // Update common creation date if needed, the reference photo may have been deselected
        oldCreationDate = referenceCreationDate
        if commonDateCreated != DateUtilities.unknownDate {
            commonDateCreated = oldCreationDate.addingTimeInterval(timeInterval)
        }

        // Refresh table
        editImageParamsTableView.reloadData()

        // Deselect image in album view
        delegate?.didDeselectImage(withID: imageID)
    }

    func didShowImage(withID imageID: Int64) {
        // The placeholders present the title, the author, the description, the tags and the privacy level
        // of the photo shown when they differ
        shownImageID = imageID
        updatePlaceholders()
    }

    func updatePlaceholders() {
        let rows: [(EditImageParamsOrder, String)] = [(.imageName, titlePlaceholder), (.author, authorPlaceholder)]
        for (row, placeholder) in rows {
            let indexPath = IndexPath(row: row.rawValue - rowOffset, section: 0)
            guard let cell = editImageParamsTableView.cellForRow(at: indexPath) as? TextFieldTableViewCell
            else { continue }
            cell.rightTextField.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [
                .foregroundColor: PwgColor.placeHolder
            ])
        }
        if let cell = editImageParamsTableView.cellForRow(at: descriptionIndexPath) as? TextViewTableViewCell {
            cell.setPlaceholder(descriptionPlaceholder)
        }
        if shouldUpdateTags == false,
           let cell = editImageParamsTableView.cellForRow(at: tagsIndexPath) as? LabelTableViewCell {
            let detail = tagsDetail
            cell.detailLabel.text = detail.text
            cell.detailLabel.textColor = detail.isPlaceholder ? PwgColor.placeHolder : PwgColor.rightLabel
        }
        if userData.hasAdminRights, shouldUpdatePrivacyLevel == false,
           let cell = editImageParamsTableView.cellForRow(at: privacyIndexPath) as? LabelTableViewCell {
            let detail = privacyDetail
            cell.detailLabel.text = detail.text
            cell.detailLabel.textColor = detail.isPlaceholder ? PwgColor.placeHolder : PwgColor.rightLabel
        }
    }

    func didRenameFileOfImage(_ imageData: Image) {
        // Update data source
        mainContext.saveIfNeeded()

        // Update parent image view
        self.delegate?.didChangeImageParameters(imageData)
    }
}
