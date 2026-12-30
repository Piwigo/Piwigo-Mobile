//
//  EditImageParamsViewController+DatePicker.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/12/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import Foundation
import PwgKit

// MARK: -  EditImageDatePickerDelegate Methods
extension EditImageParamsViewController: EditImageDatePickerDelegate
{
    func didSelectDate(withPicker date: Date) {
        // Apply new date
        shouldUpdateDateCreated = (date != oldCreationDate)
        commonDateCreated = date
        
        // Update creation date cell
        reloadRows([.date])
    }
    
    func didUnsetImageCreationDate() {
        // Apply new date
        shouldUpdateDateCreated = (oldCreationDate != DateUtilities.unknownDate)
        commonDateCreated = DateUtilities.unknownDate
        
        // Close date picker
        setDatePicker(isShown: false)
        
        // Update creation date and time cells
        reloadRows([.date, .time])
    }
}
