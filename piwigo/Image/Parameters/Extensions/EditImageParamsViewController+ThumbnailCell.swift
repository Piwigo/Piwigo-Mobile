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
        // The placeholder of the title presents the title of the photo shown when the titles differ
        shownImageID = imageID
        updateTitlePlaceholder()
    }

    func updateTitlePlaceholder() {
        let indexPath = IndexPath(row: EditImageParamsOrder.imageName.rawValue - rowOffset, section: 0)
        guard let cell = editImageParamsTableView.cellForRow(at: indexPath) as? TextFieldTableViewCell
        else { return }
        cell.rightTextField.attributedPlaceholder = NSAttributedString(string: titlePlaceholder, attributes: [
            .foregroundColor: PwgColor.placeHolder
        ])
    }

    func didRenameFileOfImage(_ imageData: Image) {
        // Update data source
        mainContext.saveIfNeeded()

        // Update parent image view
        self.delegate?.didChangeImageParameters(imageData)
    }
}
