//
//  UploadParametersViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 15/07/2020.
//  Copyright © 2020 Piwigo.org. All rights reserved.
//

import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

enum EditImageDetailsOrder : Int {
    case imageName
    case author
    case privacy
    case tags
    case comment
    case count
}

class UploadParametersViewController: UITableViewController {

    @IBOutlet var paramsTableView: UITableView!

    /// The values applied to the photos to upload, initially the defaults. A value is presented in orange
    /// only when it differs from its default, tapping a field changing nothing.
    var commonTitle = ""
    var shouldUpdateTitle: Bool { commonTitle.isEmpty == false }
    var commonAuthor = UploadVars.shared.defaultAuthor
    var shouldUpdateAuthor: Bool { commonAuthor != UploadVars.shared.defaultAuthor }
    var commonPrivacyLevel = pwgPrivacy(rawValue: UploadVars.shared.defaultPrivacyLevel) ?? .everybody
    var shouldUpdatePrivacyLevel: Bool { commonPrivacyLevel.rawValue != UploadVars.shared.defaultPrivacyLevel }
    var commonTags = Set<Tag>()
    var shouldUpdateTags: Bool { commonTags.isEmpty == false }
    var commonComment = ""
    var shouldUpdateComment: Bool { commonComment.isEmpty == false }
    var userData: UserProperties? {
        return (parent as? UploadSwitchViewController)?.userData
    }
    
    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Table view
        paramsTableView?.accessibilityIdentifier = "org.piwigo.upload.parameters"
        paramsTableView?.rowHeight = UITableView.automaticDimension
        paramsTableView?.estimatedRowHeight = TableViewUtilities.rowHeight
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the views
        view.backgroundColor = PwgColor.background

        // Table view
        paramsTableView.separatorColor = PwgColor.separator
        paramsTableView.indicatorStyle = UIVars.shared.isDarkPaletteActive ? .white : .black
        paramsTableView.reloadData()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // Set colors, fonts, etc.
        applyColorPalette()

        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
    }

    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
}


// MARK: - SelectPrivacyDelegate Methods
extension UploadParametersViewController: SelectPrivacyDelegate {
    func didSelectPrivacyLevel(_ privacyLevel: pwgPrivacy) {
        // Update image parameter
        commonPrivacyLevel = privacyLevel

        // Update cell
        let indexPath = IndexPath(row: EditImageDetailsOrder.privacy.rawValue, section: 0)
        paramsTableView.reloadRows(at: [indexPath], with: .automatic)
    }
}


// MARK: - TagsViewControllerDelegate Methods
extension UploadParametersViewController: TagsViewControllerDelegate {
    func didSelectTags(_ selectedTags: Set<Tag>) {
        // Update image parameter
        commonTags = selectedTags

        // Update cell
        let indexPath = IndexPath(row: EditImageDetailsOrder.tags.rawValue, section: 0)
        paramsTableView.reloadRows(at: [indexPath], with: .automatic)
    }
}
