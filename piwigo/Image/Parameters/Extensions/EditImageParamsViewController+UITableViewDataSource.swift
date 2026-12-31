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
    // MARK: - Sections and Rows
    /// The sections presented: the thumbnails are not in the metadata panel
    var sections: [EditSection] {
        return EditSection.allCases.filter { section in
            switch section {
            case .thumbnails:   return isEmbedded == false
            case .location:     return presentsLocation
            default:            return true
            }
        }
    }
    
    func rows(of section: EditSection) -> [EditRow] {
        switch section {
        case .thumbnails:
            return [.thumbnails]
        case .properties:
            return [.imageName, .author, .tags] + (userData.hasAdminRights ? [.privacy] : [])
        case .location:
            return locationDetails.coordinate == nil ? [.noLocation] : [.map, .address]
        case .dateTime:
            return [.date] + (hasDatePicker ? [.datePicker] : []) + [.time] + (hasTimePicker ? [.timePicker] : [])
        case .description:
            return [.desc]
        }
    }
    
    func row(at indexPath: IndexPath) -> EditRow? {
        guard sections.indices.contains(indexPath.section) else { return nil }
        let rows = rows(of: sections[indexPath.section])
        return rows.indices.contains(indexPath.row) ? rows[indexPath.row] : nil
    }
    
    /// Where a row is presented, nil if it is not
    func indexPath(of row: EditRow) -> IndexPath? {
        for (index, section) in sections.enumerated() {
            if let position = rows(of: section).firstIndex(of: row) {
                return IndexPath(row: position, section: index)
            }
        }
        return nil
    }
    
    func reloadRows(_ rows: [EditRow]) {
        editImageParamsTableView.reloadRows(at: rows.compactMap { indexPath(of: $0) }, with: .automatic)
    }
    
    
    // MARK: - UITableViewDataSource Methods
    func numberOfSections(in tableView: UITableView) -> Int {
        return sections.count
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return rows(of: sections[section]).count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        var tableViewCell = UITableViewCell()
        let contentSizeCategory = traitCollection.preferredContentSizeCategory
        let row = row(at: indexPath)
        switch row {
        case .thumbnails:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "EditImageThumbTableViewCell", for: indexPath) as? EditImageThumbTableViewCell
            else { preconditionFailure("Could not load a EditImageThumbTableViewCell") }
            // Only admins can rename the original files
            cell.config(withImages: images, renameOption: userData.hasAdminRights)
            cell.delegate = self
            tableViewCell = cell
            
        case .imageName:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "TextFieldTableViewCell"
                : "TextFieldTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? TextFieldTableViewCell
            else { preconditionFailure("Could not load TextFieldTableViewCell") }
            let title = String(localized: "editImageDetails_title", comment: "Title")
            cell.configure(with: title, input: commonTitle, placeHolder: titlePlaceholder)
            cell.rightTextField.textColor = shouldUpdateTitle ? PwgColor.orange : PwgColor.rightLabel
            cell.rightTextField.tag = row!.rawValue
            cell.rightTextField.delegate = self
            tableViewCell = cell
            
        case .author:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "TextFieldTableViewCell"
                : "TextFieldTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? TextFieldTableViewCell
            else { preconditionFailure("Could not load TextFieldTableViewCell") }
            let title = String(localized: "editImageDetails_author", comment: "Author")
            cell.configure(with: title, input: commonAuthor, placeHolder: authorPlaceholder)
            cell.rightTextField.textColor = shouldUpdateAuthor ? PwgColor.orange : PwgColor.rightLabel
            cell.rightTextField.tag = row!.rawValue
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
            cell.rightTextField.tag = row!.rawValue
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
            cell.rightTextField.tag = row!.rawValue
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
            let detail = tagsDetail
            cell.configure(with: title, detail: detail.text)
            cell.detailLabel.textColor = shouldUpdateTags ? PwgColor.orange
                : detail.isPlaceholder ? PwgColor.placeHolder : PwgColor.rightLabel
            // Pushed on the navigation stack, except from the metadata panel which presents it
            cell.accessoryType = isEmbedded ? .none : .disclosureIndicator
            tableViewCell = cell
            
        case .privacy:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "LabelTableViewCell2", for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell")}
            let title = String(localized: "editImageDetails_privacyLevel", comment: "Who can see this photo?")
            let detail = privacyDetail
            cell.configure(with: title, detail: detail.text)
            cell.detailLabel.textColor = shouldUpdatePrivacyLevel ? PwgColor.orange
                : detail.isPlaceholder ? PwgColor.placeHolder : PwgColor.rightLabel
            // Pushed on the navigation stack, except from the metadata panel which presents it
            cell.accessoryType = isEmbedded ? .none : .disclosureIndicator
            tableViewCell = cell
            
        case .desc:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "TextViewTableViewCell", for: indexPath) as? TextViewTableViewCell
            else { preconditionFailure("Could not load a TextViewTableViewCell!") }
            cell.config(withText: commonComment,
                        inColor: shouldUpdateComment ? PwgColor.orange : PwgColor.rightLabel, showsLabel: false)
            cell.setPlaceholder(descriptionPlaceholder)
            
            // Piwigo manages HTML descriptions since v14.0
            // So we disable the editor to prevent a mess when the description contains HTML if needed.
            if ServerVars.shared.pwgVersion.compare("14.0", options: .numeric) == .orderedAscending,
               commonComment.isHTMLDocument {
                cell.textView.isEditable = false
            } else {
                cell.textView.isEditable = true
                cell.textView.tag = row!.rawValue
                cell.textView.delegate = self
            }
            tableViewCell = cell
            
        case .map:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: MapTableViewCell.reuseIdentifier, for: indexPath) as? MapTableViewCell
            else { preconditionFailure("Could not load MapTableViewCell") }
            locationDetails.configure(cell)
            tableViewCell = cell
            
        case .address:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: AddressTableViewCell.reuseIdentifier, for: indexPath) as? AddressTableViewCell
            else { preconditionFailure("Could not load AddressTableViewCell") }
            locationDetails.configure(cell)
            if shouldUpdateLocation { cell.titleLabel.textColor = PwgColor.orange }
            tableViewCell = cell
            
        case .noLocation:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "LabelTableViewCell", for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell")}
            let none = String(localized: "none", comment: "none")
            if canEditLocation {
                cell.configure(with: String(localized: "imageOptions_addLocation", comment: "Add Location"), detail: none)
                cell.accessibilityIdentifier = "Add Location"
            } else {
                cell.configure(with: none, detail: "")
            }
            // Orange when the location will be removed
            cell.detailLabel.textColor = shouldUpdateLocation ? PwgColor.orange : PwgColor.rightLabel
            cell.accessoryType = .none
            tableViewCell = cell
            
        case nil:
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
