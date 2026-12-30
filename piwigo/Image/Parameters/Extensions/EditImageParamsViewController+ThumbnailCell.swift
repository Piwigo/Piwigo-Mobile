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
        setDatePicker(isShown: false)

        // Update data source
        let timeInterval = commonDateCreated.timeIntervalSince(oldCreationDate)
        images.removeAll(where: {$0.pwgID == imageID})

        // Update common creation date if needed, the reference photo may have been deselected
        oldCreationDate = referenceCreationDate
        if commonDateCreated != DateUtilities.unknownDate {
            commonDateCreated = oldCreationDate.addingTimeInterval(timeInterval)
        }

        // Refresh table, whose photo shown may have been deselected
        let isNewLocation = updateLocationOfShownImage()
        editImageParamsTableView.reloadData()
        if isNewLocation { locationDetails.requestAddress() }

        // Deselect image in album view
        delegate?.didDeselectImage(withID: imageID)
    }

    func didShowImage(withID imageID: Int64) {
        // The placeholders present the title, the author, the description, the tags and the privacy level
        // of the photo shown when they differ
        shownImageID = imageID
        updatePlaceholders()

        // The location is the one of the photo shown until the user chooses one for all photos
        /// The cell of the thumbnails may be reporting its photo while it is being laid out
        DispatchQueue.main.async { [weak self] in
            guard let self, self.shouldUpdateLocation == false, self.images.isEmpty == false else { return }
            self.presentLocation(self.shownImage.storedLocation)
        }
    }

    func updatePlaceholders() {
        let rows: [(EditRow, String)] = [(.imageName, titlePlaceholder), (.author, authorPlaceholder)]
        for (row, placeholder) in rows {
            guard let indexPath = indexPath(of: row),
                  let cell = editImageParamsTableView.cellForRow(at: indexPath) as? TextFieldTableViewCell
            else { continue }
            cell.rightTextField.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [
                .foregroundColor: PwgColor.placeHolder
            ])
        }
        if let indexPath = indexPath(of: .desc),
           let cell = editImageParamsTableView.cellForRow(at: indexPath) as? TextViewTableViewCell {
            cell.setPlaceholder(descriptionPlaceholder)
        }
        if shouldUpdateTags == false, let indexPath = indexPath(of: .tags),
           let cell = editImageParamsTableView.cellForRow(at: indexPath) as? LabelTableViewCell {
            let detail = tagsDetail
            cell.detailLabel.text = detail.text
            cell.detailLabel.textColor = detail.isPlaceholder ? PwgColor.placeHolder : PwgColor.rightLabel
        }
        if shouldUpdatePrivacyLevel == false, let indexPath = indexPath(of: .privacy),
           let cell = editImageParamsTableView.cellForRow(at: indexPath) as? LabelTableViewCell {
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
