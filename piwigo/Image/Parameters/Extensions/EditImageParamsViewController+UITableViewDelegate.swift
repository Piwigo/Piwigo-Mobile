//
//  EditImageParamsViewController+UITableViewDelegate.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 31/12/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import PwgKit
import UIKit
import PwgMetadataKit
import PwgUIKit

// MARK: - UITableViewDelegate Methods
extension EditImageParamsViewController: UITableViewDelegate
{
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        let title = headerTitle(of: sections[section])
        if title.isEmpty == false {
            return TableViewUtilities.heightOfHeader(withTitle: title, width: tableView.bounds.width)
        }
        // Below the segmented control of the metadata panel, the same space as above the metadata
        if isEmbedded || section > 0 { return ImageMetadataViewController.sectionGap }
        return 0.0 // To hide the section header
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        return TableViewUtilities.viewOfHeader(withTitle: headerTitle(of: sections[section]))
    }

    /// Same titles as the sections presenting the metadata of the file
    private func headerTitle(of section: EditSection) -> String {
        switch section {
        case .thumbnails, .properties:  return ""
        case .location:                 return MetadataGroup.location.title
        case .dateTime:                 return MetadataGroup.dateTime.title
        case .description:              return MetadataGroup.description.title
        }
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        return 0.0 // To hide the section footer
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        switch row(at: indexPath) {
        case .map, .address:
            // Copy the coordinates, open Maps, adjust or remove the location
            tableView.deselectRow(at: indexPath, animated: true)
            view.endEditing(true)
            presentLocationActions()
            
        case .noLocation:
            // Add a location
            tableView.deselectRow(at: indexPath, animated: true)
            view.endEditing(true)
            editLocation()
            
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
            privacyVC.title = String(localized: "editImageDetails_privacyLevel", comment: "Who can see this photo?")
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
        switch row(at: indexPath) {
        case .noLocation:
                result = canEditLocation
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
        if #available(iOS 26.0, *) {
            // The prominent style fills the button with the tint colour, which hides its checkmark
            done.style = .plain
        }
        viewController.navigationItem.leftBarButtonItem = done
        let navController = UINavigationController(rootViewController: viewController)
        navController.modalPresentationStyle = .formSheet
        if let privacyVC = viewController as? SelectPrivacyViewController {
            fitSheet(of: navController, to: privacyVC)
        }
        present(navController, animated: true)
    }

    /// Limits the height of the sheet to the one needed to show the few privacy levels.
    @MainActor
    private func fitSheet(of navController: UINavigationController, to privacyVC: SelectPrivacyViewController) {
        // iPhone and compact windows
        if let sheet = navController.sheetPresentationController {
            if #available(iOS 16.0, *) {
                sheet.detents = [.custom { [weak privacyVC] context in
                    guard let height = privacyVC?.fittingHeight, height > 0
                    else { return context.maximumDetentValue / 2 }
                    return min(height, context.maximumDetentValue)
                }]
            } else {
                sheet.detents = [.medium(), .large()]
            }
        }

        // Update the height when the content is laid out
        privacyVC.onFittingHeightChange = { [weak navController, weak privacyVC] in
            guard let navController, let privacyVC else { return }
            // iPad
            navController.preferredContentSize = CGSize(width: pwgPadSubViewWidth, height: privacyVC.fittingHeight)
            // iPhone and compact windows
            if #available(iOS 16.0, *) {
                navController.sheetPresentationController?.invalidateDetents()
            }
        }
    }
}
