//
//  AutoUploadViewController+UITableViewDataSource.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 02/01/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Photos
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

extension AutoUploadViewController: UITableViewDataSource
{
    // MARK: - Sections
    func numberOfSections(in tableView: UITableView) -> Int {
        return 3
    }
    
    // MARK: - Rows
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0:
            return 1
        case 1:
            return 2
        case 2:
            return 2
        default:
            preconditionFailure("Unknown section")
        }
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        var tableViewCell = UITableViewCell()
        let contentSizeCategory = traitCollection.preferredContentSizeCategory
        switch indexPath.section {
        case 0:     // Auto-Upload On/Off
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
            else { preconditionFailure("Could not load SwitchTableViewCell") }
            let title = String(localized: "settings_autoUpload", comment: "Auto Upload")
            cell.configure(with: title)
            cell.cellSwitch.setOn(UploadVars.shared.isAutoUploadActive, animated: true)
            cell.cellSwitchBlock = { switchState in
                // Enable/disable auto-upload option
                Task(priority: .utility) { @UploadManagerActor in
                    if switchState {
                        // Enable auto-uploading
                        UploadVars.shared.isAutoUploadActive = true
                        await UploadManager.shared.appendAutoUploadRequests(inBckgTask: false)
                        
                        // Update Settings tableview
                        DispatchQueue.main.async {
                            NotificationCenter.default.post(name: .pwgAutoUploadChanged, object: nil, userInfo: nil)
                        }
                    } else {
                        // Disable auto-uploading
                        await UploadManager.shared.disableAutoUpload(inBckgTask: false)
                    }
                    // Reload cells
                    DispatchQueue.main.async {
                        let indexPaths = [IndexPath(row: 0, section: 1), IndexPath(row: 1, section: 1)]
                        tableView.reloadRows(at: indexPaths, with: .automatic)
                    }
                }
            }
            tableViewCell = cell
            
        case 1:     // Source & destination albums
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell")}
            var title = "", detail = ""
            switch indexPath.row {
            case 0 /* Select Photos Library album */ :
                title = String(localized: "settings_autoUploadSource", comment: "Source")
                let collectionID = UploadVars.shared.autoUploadAlbumId
                if collectionID.isEmpty == false,
                   let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [collectionID], options: nil).firstObject {
                    detail = collection.localizedTitle ?? ""
                } else {
                    // Did not find the Photo Library album
                    UploadVars.shared.autoUploadAlbumId = ""
                    UploadVars.shared.isAutoUploadActive = false
                }
                cell.configure(with: title, detail: detail)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.isUserInteractionEnabled = !UploadVars.shared.isAutoUploadActive
                cell.detailLabel.alpha = UploadVars.shared.isAutoUploadActive ? 0.5 : 1.0
                tableViewCell = cell

            case 1 /* Select Piwigo album*/ :
                title = String(localized: "settings_autoUploadDestination", comment: "Destination")
                let categoryId = UploadVars.shared.autoUploadCategoryId
                if let albumData = AlbumProvider().getProperties(ofAlbumWithID: categoryId,
                                                                 inContext: mainContext) {
                    detail = albumData.name
                } else {
                    // Did not find the Piwigo album
                    UploadVars.shared.autoUploadCategoryId = Int32.min
                    UploadVars.shared.isAutoUploadActive = false
                }
                cell.configure(with: title, detail: detail)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.isUserInteractionEnabled = !UploadVars.shared.isAutoUploadActive
                cell.detailLabel.alpha = UploadVars.shared.isAutoUploadActive ? 0.5 : 1.0
                tableViewCell = cell
            default:
                break
            }
            cell.configure(with: title, detail: detail)
            cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
            tableViewCell = cell
            
        case 2:     // Properties
            switch indexPath.row {
            case 0 /* Tags */ :
                guard let cell = tableView.dequeueReusableCell(withIdentifier: "LabelTableViewCell2", for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell")}
                // Retrieve tags and switch to old cache data format
                let title = String(localized: "editImageDetails_tags", comment: "Tags")
                let tags = (try? TagProvider().getTags(withIDs: UploadVars.shared.autoUploadTagIds,
                                                       taskContext: mainContext)) ?? []
                let tagList: String = tags.compactMap({"\($0.name), "}).reduce("", +)
                let tagString = String(tagList.dropLast(2))
                let detail = tagString.isEmpty ? String(localized: "none", comment: "none") : tagString
                cell.configure(with: title, detail: detail)
                cell.accessoryType = .disclosureIndicator
                tableViewCell = cell
                
            case 1 /* Comments */ :
                guard let cell = tableView.dequeueReusableCell(withIdentifier: "TextViewTableViewCell", for: indexPath) as? TextViewTableViewCell
                else { preconditionFailure("Could not load a TextViewTableViewCell!") }
                cell.config(withText: UploadVars.shared.autoUploadComments,
                            inColor: PwgColor.rightLabel)
                cell.textView.delegate = self
                tableViewCell = cell
                
            default:
                break
            }
            
        default:
            break
        }
        
        tableViewCell.backgroundColor = PwgColor.cellBackground
        tableViewCell.tintColor = PwgColor.orange
        return tableViewCell
    }
}
