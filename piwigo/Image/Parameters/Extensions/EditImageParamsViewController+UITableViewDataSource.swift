//
//  EditImageParamsViewController+UITableViewDataSource.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/12/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

// MARK: - UITableViewDataSource Methods
extension EditImageParamsViewController: UITableViewDataSource
{
    func rowAt(indexPath: IndexPath) -> Int {
        var row = indexPath.row + rowOffset
        row += (!hasDatePicker && (row > EditImageParamsOrder.date.rawValue)) ? 1 : 0
        row += (!hasTimePicker && (row > EditImageParamsOrder.time.rawValue)) ? 1 : 0
        row += (!userData.hasAdminRights && (row > EditImageParamsOrder.tags.rawValue)) ? 1 : 0
        return row
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        var nberOfRows = EditImageParamsOrder.count.rawValue - rowOffset
        nberOfRows -= hasDatePicker ? 0 : 1
        nberOfRows -= hasTimePicker ? 0 : 1
        nberOfRows -= userData.hasAdminRights ? 0 : 1
        return nberOfRows
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        var tableViewCell = UITableViewCell()
        let contentSizeCategory = traitCollection.preferredContentSizeCategory
        let row = rowAt(indexPath: indexPath)
        switch EditImageParamsOrder(rawValue: row) {
        case .thumbnails:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "EditImageThumbTableViewCell", for: indexPath) as? EditImageThumbTableViewCell
            else { preconditionFailure("Could not load a EditImageThumbTableViewCell") }
            cell.config(withImages: images)
            cell.delegate = self
            tableViewCell = cell
            
        case .imageName:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "TextFieldTableViewCell"
                : "TextFieldTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? TextFieldTableViewCell
            else { preconditionFailure("Could not load TextFieldTableViewCell") }
            let title = String(localized: "editImageDetails_title", comment: "Title")
            let placeholder = String(localized: "editImageDetails_titlePlaceholder", comment: "Title placeholder")
            cell.configure(with: title, input: commonTitle, placeHolder: placeholder)
            cell.rightTextField.textColor = shouldUpdateTitle ? PwgColor.orange : PwgColor.rightLabel
            cell.rightTextField.tag = row
            cell.rightTextField.delegate = self
            tableViewCell = cell
            
        case .author:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "TextFieldTableViewCell"
                : "TextFieldTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? TextFieldTableViewCell
            else { preconditionFailure("Could not load TextFieldTableViewCell") }
            let title = String(localized: "editImageDetails_author", comment: "Author")
            let placeholder = String(localized: "settings_defaultAuthorPlaceholder", comment: "Author Name")
            cell.configure(with: title, input: commonAuthor, placeHolder: placeholder)
            cell.rightTextField.textColor = shouldUpdateAuthor ? PwgColor.orange : PwgColor.rightLabel
            cell.rightTextField.tag = row
            cell.rightTextField.delegate = self
            tableViewCell = cell
            
        case .date:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "TextFieldTableViewCell"
                : "TextFieldTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? TextFieldTableViewCell
            else { preconditionFailure("Could not load TextFieldTableViewCell") }
            let title = RenameAction.ActionType.addDate.name
            let detail = getDateStringFrom(commonDateCreated)
            cell.configure(with: title, input: detail, placeHolder: "")
            cell.rightTextField.textColor = shouldUpdateDateCreated ? PwgColor.orange : PwgColor.rightLabel
            cell.rightTextField.tag = row
            cell.rightTextField.delegate = self
            tableViewCell = cell
            
        case .datePicker:
            // Same picker for a selection, which shifts all photos by the change made to the first dated one
            // or gives the chosen date to all photos when none has one (no note then)
            var cellIdentifier: String = ""
            switch contentSizeCategory {
            case .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge:
                cellIdentifier = "DatePickerTableCell"
            default:
                cellIdentifier = "DatePickerTableCell2"
            }
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? EditImageDatePickerTableViewCell
            else { preconditionFailure("Could not load a EditImageDatePickerTableViewCell") }
            cell.delegate = self
            cell.config(withDate: commonDateCreated, animated: false)
            cell.setNote(images.count > 1 && hasDatedReference
                ? String(localized: "editImageDetails_dateShiftNote", comment: "The original date of your first dated photo is shown above. Adjust it and all selected photos will be time-shifted accordingly.")
                : "")
            tableViewCell = cell
            
        case .time:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "TextFieldTableViewCell"
                : "TextFieldTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? TextFieldTableViewCell
            else { preconditionFailure("Could not load TextFieldTableViewCell") }
            let title = RenameAction.ActionType.addTime.name
            let detail = getTimeStringFrom(commonDateCreated)
            cell.configure(with: title, input: detail, placeHolder: "")
            cell.rightTextField.textColor = shouldUpdateDateCreated ? PwgColor.orange : PwgColor.rightLabel
            cell.rightTextField.tag = row
            cell.rightTextField.delegate = self
            tableViewCell = cell
            
        case .timePicker:
            // Same picker for a selection, which shifts all photos by the change made to the first dated one
            // or gives the chosen date to all photos when none has one (no note then)
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "TimePickerTableCell", for: indexPath) as? EditImageTimePickerTableViewCell
            else { preconditionFailure("Could not load a EditImageTimePickerTableViewCell") }
            cell.delegate = self
            cell.config(withDate: commonDateCreated, animated: false)
            cell.setNote(images.count > 1 && hasDatedReference
                ? String(localized: "editImageDetails_timeShiftNote", comment: "The original time of your first dated photo is shown above. Adjust it and all selected photos will be time-shifted accordingly.")
                : "")
            tableViewCell = cell
            
        case .tags:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "LabelTableViewCell2", for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell")}
            let title = String(localized: "editImageDetails_tags", comment: "Tags")
            // Retrieve tags and switch to old cache data format
            let tagList: String = commonTags.compactMap({"\($0.name), "}).reduce("", +)
            let tagString = String(tagList.dropLast(2))
            let detail = tagString.isEmpty ? String(localized: "none", comment: "none") : tagString
            cell.configure(with: title, detail: detail)
            cell.detailLabel.textColor = shouldUpdateTags ? PwgColor.orange : PwgColor.rightLabel
            cell.accessoryType = .disclosureIndicator
            tableViewCell = cell
            
        case .privacy:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "LabelTableViewCell2", for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell")}
            let title = String(localized: "editImageDetails_privacyLevel", comment: "Who can see this photo?")
            let privacy = pwgPrivacy(rawValue: commonPrivacyLevel) ?? .everybody
            cell.configure(with: title, detail: privacy.name)
            cell.detailLabel.textColor = shouldUpdatePrivacyLevel ? PwgColor.orange : PwgColor.rightLabel
            cell.accessoryType = .disclosureIndicator
            tableViewCell = cell
            
        case .desc:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "TextViewTableViewCell", for: indexPath) as? TextViewTableViewCell
            else { preconditionFailure("Could not load a TextViewTableViewCell!") }
            cell.config(withText: commonComment,
                        inColor: shouldUpdateComment ? PwgColor.orange : PwgColor.rightLabel)
            
            // Piwigo manages HTML descriptions since v14.0
            // So we disable the editor to prevent a mess when the description contains HTML if needed.
            if ServerVars.shared.pwgVersion.compare("14.0", options: .numeric) == .orderedAscending,
               commonComment.containsHTML {
                cell.textView.isEditable = false
            } else {
                cell.textView.isEditable = true
                cell.textView.tag = row
                cell.textView.delegate = self
            }
            tableViewCell = cell
            
        default:
            break
        }
        
        tableViewCell.backgroundColor = PwgColor.cellBackground
        tableViewCell.tintColor = PwgColor.orange
        return tableViewCell
    }
    
    private func getDateStringFrom(_ date: Date?) -> String {
        guard let date = date, date > DateUtilities.weekAfter else { return "" }
        if hasDatePicker {
            // The picker presents the date
            return ImageDateFormat.weekday(of: date)
        }
        let formats = ImageDateFormat.dates(of: date)
        switch traitCollection.preferredContentSizeCategory {
        case .extraSmall, .small, .medium, .large, .extraLarge:
            return formats[0]
        case .extraExtraLarge, .extraExtraExtraLarge:
            return formats[1]
        default:
            return formats[2]
        }
    }
    
    private func getTimeStringFrom(_ date: Date?) -> String {
        guard let date = date, date > DateUtilities.weekAfter else { return "" }
        return ImageDateFormat.time(of: date)
    }
}


// MARK: - Date and Time Formats
/// Formats of the creation date of the photos, shared by the table and the thumbnails.
/// Dates are stored in UTC.
enum ImageDateFormat {
    private static let style = Date.FormatStyle(timeZone: TimeZone(abbreviation: "UTC")!)

    /// The date with the month in full, abbreviated and in digits, from the longest to the shortest
    static func dates(of date: Date) -> [String] {
        return [date.formatted(style.day(.defaultDigits).month(.wide).year(.defaultDigits)),
                date.formatted(style.day(.defaultDigits).month(.abbreviated).year(.defaultDigits)),
                date.formatted(style.day(.defaultDigits).month(.twoDigits).year(.defaultDigits))]
    }

    static func weekday(of date: Date) -> String {
        return date.formatted(style.weekday(.wide))
    }

    /// The time with hours in two digits, e.g. 09:05:03
    static func time(of date: Date) -> String {
        return date.formatted(style.hour(.twoDigits(amPM: .abbreviated))
            .minute(.twoDigits).second(.twoDigits))
    }
}
