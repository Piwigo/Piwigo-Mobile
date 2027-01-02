//
//  EditImageParamsViewController+TimePicker.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 11/10/2025.
//  © 2025—2027 Pigolabs
//

import Foundation

// MARK: -  EditImageTimePickerDelegate Methods
extension EditImageParamsViewController: EditImageTimePickerDelegate
{
    func didSelectTime(withPicker date: Date) {
        // Apply new date
        shouldUpdateDateCreated = (date != oldCreationDate)
        commonDateCreated = date

        // Update cell
        reloadRows([.time])
    }
}
