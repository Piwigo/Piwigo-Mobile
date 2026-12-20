//
//  UploadSettingsViewController+UITableViewDataSource.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/05/2025.
//  Copyright © 2025 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgUploadKit

extension UploadSettingsViewController {
    
    // MARK: - Rows
    /// Remark: a UIView is added at the bottom of the table view in the storyboard
    /// to eliminate extra separators below the cells.
    override func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return 5 + (resizeImageOnUpload ? 2 : 0)
                 + (compressImageOnUpload ? 1 : 0)
                 + (canDeleteImages ? 1 : 0)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        var tableViewCell = UITableViewCell()
        let contentSizeCategory = traitCollection.preferredContentSizeCategory
        var row = indexPath.row
        row += (!resizeImageOnUpload && (row > 2)) ? 2 : 0
        row += (!compressImageOnUpload && (row > 5)) ? 1 : 0
        switch row {
        case 0 /* Live Photos */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load a LabelTableViewCell!") }
            cell.configure(with: String(localized: "settings_livePhotos", comment: "Live Photos"),
                           detail: uploadLivePhotoAs.name)
            cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
            cell.accessibilityIdentifier = "uploadLivePhotoAs"
            tableViewCell = cell
            
        case 1 /* Strip private Metadata? */:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
            else { preconditionFailure("Could not load a SwitchTableViewCell!") }
            // See https://iosref.com/res
            cell.configure(with: String(localized: "settings_stripGPSdataLong", comment: "Strip Private Metadata"))
            cell.cellSwitch.setOn(stripGPSdataOnUpload, animated: true)
            cell.cellSwitchBlock = { switchState in
                self.stripGPSdataOnUpload = switchState
            }
            cell.accessibilityIdentifier = "stripMetadataBeforeUpload"
            tableViewCell = cell
            
        case 2 /* Resize Before Upload? */:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
            else { preconditionFailure("Could not load a SwitchTableViewCell!") }
            cell.configure(with: String(localized: "settings_photoResize", comment: "Downsize"))
            cell.cellSwitch.setOn(resizeImageOnUpload, animated: true)
            cell.cellSwitchBlock = { switchState in
                // Number of rows will change accordingly
                self.resizeImageOnUpload = switchState
                // Position of the row that should be added/removed
                let photoAtIndexPath = IndexPath(row: 3, section: 0)
                let videoAtIndexPath = IndexPath(row: 4, section: 0)
                if switchState {
                    // Insert row in existing table
                    self.settingsTableView?.insertRows(at: [photoAtIndexPath, videoAtIndexPath], with: .automatic)
                } else {
                    // Remove row in existing table
                    self.settingsTableView?.deleteRows(at: [photoAtIndexPath, videoAtIndexPath], with: .automatic)
                }
            }
            cell.accessibilityIdentifier = "resizeBeforeUpload"
            tableViewCell = cell
            
        case 3 /* Upload Photo Max Size */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load a LabelTableViewCell!") }
            cell.configure(with: "… " + String(localized: "severalImages", comment: "Photos"),
                           detail: pwgPhotoMaxSizes(rawValue: photoMaxSize)?.name ?? pwgPhotoMaxSizes(rawValue: 0)!.name)
            cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
            cell.accessibilityIdentifier = "uploadPhotoSize"
            tableViewCell = cell

        case 4 /* Upload Max Video Size */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load a LabelTableViewCell!") }
            cell.configure(with: "… " + String(localized: "severalVideos", comment: "Videos"),
                           detail: pwgVideoMaxSizes(rawValue: videoMaxSize)?.name ?? pwgVideoMaxSizes(rawValue: 0)!.name)
            cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
            cell.accessibilityIdentifier = "defaultUploadVideoSize"
            tableViewCell = cell
            
        case 5 /* Compress before Upload? */:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
            else { preconditionFailure("Could not load a SwitchTableViewCell!") }
            // See https://iosref.com/res
            cell.configure(with: String(localized: "settings_photoCompress", comment: "Compress"))
            cell.cellSwitch.setOn(compressImageOnUpload, animated: true)
            cell.cellSwitchBlock = { switchState in
                // Number of rows will change accordingly
                self.compressImageOnUpload = switchState
                // Position of the row that should be added/removed
                let rowAtIndexPath = IndexPath(row: 4 + (self.resizeImageOnUpload ? 2 : 0), section: 0)
                if switchState {
                    // Insert row in existing table
                    self.settingsTableView?.insertRows(at: [rowAtIndexPath], with: .automatic)
                } else {
                    // Remove row in existing table
                    self.settingsTableView?.deleteRows(at: [rowAtIndexPath], with: .automatic)
                }
            }
            cell.accessibilityIdentifier = "compressBeforeUpload"
            tableViewCell = cell
            
        case 6 /* Image Quality slider */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "SliderTableViewCell"
                : "SliderTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? SliderTableViewCell
            else { preconditionFailure("Could not load a SliderTableViewCell!") }
            // Slider value
            let value = Float(photoQuality)

            // Slider configuration
            let title = unsafe String(format: "… %@", String(localized: "settings_photoQuality", comment: "Quality"))
            cell.configure(with: title, value: value, increment: 1, minValue: 50, maxValue: 98, prefix: "", suffix: "%")
            cell.cellSliderBlock = { newValue in
                // Update settings
                self.photoQuality = Int16(newValue)
            }
            cell.accessibilityIdentifier = "compressionRatio"
            tableViewCell = cell
            
        case 7 /* Rename Filename Before Upload */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell") }
            let title: String
            // See https://iosref.com/res
            if view.bounds.size.width > 440 {
                title = String(localized: "settings_renameFileLong", comment: "Rename File")
            } else {
                title = String(localized: "settings_renameFile", comment: "Rename")
            }
            let detail: String
            if prefixBeforeUpload || replaceBeforeUpload || suffixBeforeUpload || changeCaseBeforeUpload {
                detail = String(localized: "settings_autoUploadEnabled", comment: "On")
            } else {
                detail = String(localized: "settings_autoUploadDisabled", comment: "Off")
            }
            cell.configure(with: title, detail: detail)
            cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
            cell.accessibilityIdentifier = "modifyFilename"
            tableViewCell = cell

        case 8 /* Delete image after upload? */:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
            else { preconditionFailure("Could not load a SwitchTableViewCell!") }
            cell.configure(with: String(localized: "settings_deleteImage", comment: "Delete After"))
            cell.cellSwitch.setOn(deleteImageAfterUpload, animated: true)
            cell.cellSwitchBlock = { switchState in
                self.deleteImageAfterUpload = switchState
            }
            cell.accessibilityIdentifier = "deleteAfterUpload"
            tableViewCell = cell
            
        default:
            break
        }
    
        tableViewCell.isAccessibilityElement = true
        return tableViewCell
    }
}
