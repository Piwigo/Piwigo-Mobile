//
//  EditImageParamsViewController+UITableViewDelegate.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/12/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import PwgKit
import UIKit

// MARK: - UITableViewDelegate Methods
extension EditImageParamsViewController: UITableViewDelegate
{
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        // Below the segmented control of the metadata panel, the same space as above the metadata
        if isEmbedded { return ImageMetadataViewController.sectionGap }
        return 0.0 // To hide the section header
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        return 0.0 // To hide the section footer
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let row = rowAt(indexPath: indexPath)
        switch EditImageParamsOrder(rawValue: row) {
        case .privacy:
            // Deselect row
            tableView.deselectRow(at: indexPath, animated: true)

            // Dismiss the keyboard
            view.endEditing(true)

            // Hide picker if necessary
            removePickersIfNeeded()

            // Create view controller
            let privacySB = UIStoryboard(name: "SelectPrivacyViewController", bundle: nil)
            guard let privacyVC = privacySB.instantiateViewController(withIdentifier: "SelectPrivacyViewController") as? SelectPrivacyViewController
            else { preconditionFailure("Could not load SelectPrivacyViewController") }
            privacyVC.delegate = self
            // The level presented in the row, i.e. the one of the photo shown when the levels differ
            let isPlaceholder = privacyDetail.isPlaceholder
            let level = isPlaceholder ? shownImagePrivacyLevel : commonPrivacyLevel
            privacyVC.privacy = pwgPrivacy(rawValue: level) ?? .everybody
            privacyViewController = privacyVC
            show(selector: privacyVC)
            
        case .tags:
            // Deselect row
            tableView.deselectRow(at: indexPath, animated: true)

            // Dismiss the keyboard
            view.endEditing(true)

            // Hide picker if necessary
            removePickersIfNeeded()

            // Create view controller
            let tagsSB = UIStoryboard(name: "TagsViewController", bundle: nil)
            guard let tagsVC = tagsSB.instantiateViewController(withIdentifier: "TagsViewController") as? TagsViewController
            else { preconditionFailure("Could not load TagsViewController") }
            tagsVC.delegate = self
            tagsVC.userData = userData
            let tagList: [Int32] = commonTags.compactMap { Int32($0.pwgID) }
            tagsVC.setPreselectedTagIds(Set(tagList))
            show(selector: tagsVC)
            
        default:
            break
        }
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        var result: Bool
        let row = rowAt(indexPath: indexPath)
        switch EditImageParamsOrder(rawValue: row) {
        case .imageName, .author,
             .date, .datePicker,
             .time, .timePicker,
             .desc:
                result = false
            default:
                result = true
        }

        return result
    }

    /// Pushes the view selecting the tags or the privacy level, or presents it in a navigation controller
    /// when the properties are edited in the metadata panel, which belongs to the navigation of the photo.
    @MainActor
    private func show(selector viewController: UIViewController) {
        guard isEmbedded else {
            navigationController?.pushViewController(viewController, animated: true)
            return
        }
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak viewController] _ in
            viewController?.dismiss(animated: true)
        })
        viewController.navigationItem.leftBarButtonItem = done
        let navController = UINavigationController(rootViewController: viewController)
        navController.modalPresentationStyle = .formSheet
        present(navController, animated: true)
    }
}
