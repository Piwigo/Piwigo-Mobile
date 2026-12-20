//
//  SettingsViewController+UITableView.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 01/01/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import MessageUI
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit

extension SettingsViewController: UITableViewDelegate
{
    // MARK: - Headers
    private func getContentOfHeader(inSection section: Int) -> (String, String) {
        // Header strings
        var title = "", text = ""
        switch activeSection(section) {
        case .server:
            title = unsafe String(format: "%@ %@",
                           String(localized: "settingsHeader_server", comment: "Piwigo Server"),
                           ServerVars.shared.pwgVersion)
            if (ServerVars.shared.serverProtocol == "http://") {
                title += "\n"
                text = String(localized: "settingsHeader_notSecure", comment: "Website Not Secure!")
            }
            if ServerVars.shared.pwgVersion.compare(pwgRecentVersion, options: .numeric) == .orderedAscending {
                if !title.contains("\n") { title += "\n" }
                if !text.isEmpty { text += " — " }
                text += String(localized: "serverVersionOld_title", comment: "Server Update Available")
            }
        case .albums:
            title = Localized.tabBar_albums
        case .images:
            title = String(localized: "severalImages", comment: "Photos")
        case .videos:
            title = String(localized: "severalVideos", comment: "Videos")
        case .uploads:
            title = String(localized: "settingsHeader_upload", comment: "Default Upload Settings")
        case .appearance:
            title = String(localized: "settingsHeader_appearance", comment: "Appearance")
        case .privacy:
            title = Localized.privacy
        case .cache:
            title = String(localized: "settingsHeader_cache", comment: "Cache Settings")
        case .about:
            title = String(localized: "settingsHeader_about", comment: "Information")
        case .troubleshoot:
            title = String(localized: "settingsHeader_troubleshoot", comment: "Troubleshooting")
        case .logout, .clear:
            fallthrough
        default:
            break
        }
        return (title, text)
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        let (title, text) = getContentOfHeader(inSection: section)
        if title.isEmpty, text.isEmpty {
            return CGFloat(1)
        } else {
            return TableViewUtilities.heightOfHeader(withTitle: title, text: text,
                                                     width: tableView.frame.size.width)
        }
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let (title, text) = getContentOfHeader(inSection: section)
        return TableViewUtilities.viewOfHeader(withTitle: title, text: text)
    }
    
    
    // MARK: - Rows
    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        var result = true
        switch activeSection(indexPath.section) {
            // MARK: Server
        case .server /* Piwigo Server */:
            result = false
        case .logout /* Logout Button */:
            result = true
            
        // MARK: Albums
        case .albums /* Albums */:
            switch indexPath.row {
            case 0 /* Default album */,
                 1 /* Thumbnail File */:
                result = true
            default:
                result = false
            }
            
        // MARK: Images
        case .images /* Images */:
            var row = indexPath.row
            row += defaultSortUnknown ? 0 : 1
            switch row {
            case 0 /* Default Sort */,
                 1 /* Thumbnail File */,
                 3 /* Preview File */:
                result = true
            default:
                result = false
            }
        
        // MARK: Videos
        case .videos /* Videos */:
            switch indexPath.row {
            default:
                result = false
            }
            
        // MARK: Uploads
        case .uploads /* Default Upload Settings */:
            var row = indexPath.row
            row += (!userData.hasAdminRights && (row > 0)) ? 1 : 0
            row += (!UploadVars.shared.resizeImageOnUpload && (row > 4)) ? 2 : 0
            row += (!UploadVars.shared.compressImageOnUpload && (row > 7)) ? 1 : 0
            row += (!UIDevice.current.hasCellular && (row > 9)) ? 1 : 0
            switch row {
            case 1  /* Privacy Level */,
                 2  /* Live Photos */,
                 5  /* Upload Photo Size */,
                 6  /* Upload Video Size */,
                 9  /* Rename Filename Before Upload */,
                 11 /* Auto upload */,
                 13 /* Advanced Settings */:
                result = true
            default:
                result = false
            }
            
            // MARK: Privacy
        case .privacy   /* Privacy */:
            result = true
            
            // MARK: Appearance
        case .appearance /* Appearance */:
            result = true
            
            // MARK: Cache
        case .cache /* Cache Settings */:
            result = false
        case .clear /* Cache Settings */:
            result = true
            
        // MARK: Information
        case .about /* Information */:
            switch indexPath.row {
            case 0 /* Twitter */,
                1 /* Rate Piwigo Mobile */,
                2 /* Translate Piwigo Mobile */,
                3 /* Release Notes */,
                4 /* Acknowledgements */,
                5 /* Privacy Policy */:
                result = true
            default:
                result = false
            }

        // MARK: Troubleshoot
        case .troubleshoot /* Troubleshoot */:
            switch indexPath.row {
            case 0 /* Logs */,
                 1 /* Documentation */,
                 2 /* Support Forum */:
                result = true
            case 3 /* Contact Support */:
                result = MFMailComposeViewController.canSendMail() ? true : false
            default:
                result = false
            }

        default:
            result = false
        }
        return result
    }
    
    
    // MARK: - Footers
    private func getContentOfFooter(inSection section: Int) -> String {
        var footer = ""
        switch activeSection(section) {
        case .logout:
            if ServerVars.shared.serverFileTypes.isEmpty == false {
                if #available(iOS 16.0, *) {
                    footer = "\(String(localized: "settingsFooter_formats", comment: "The server accepts the following file formats")): \(ServerVars.shared.serverFileTypes.replacing(",", with: ", "))."
                } else {
                    // Fallback on earlier versions
                    footer = "\(String(localized: "settingsFooter_formats", comment: "The server accepts the following file formats")): \(ServerVars.shared.serverFileTypes.replacingOccurrences(of: ",", with: ", "))."
                }
            }
        case .albums:
            // Only an admin user can install the ShareAlbum plugin on the server
            if userData.hasAdminRights, ServerVars.shared.usesShareAlbum == false {
                footer = unsafe String(format: String(localized: "settingsFooter_shareAlbum",
                                               comment: "Install the ShareAlbum plugin…"),
                                pwgShareAlbumPluginName)
            }
        case .images:
            // Only an admin user can install the rotateImage plugin on the server
            if userData.hasAdminRights, ServerVars.shared.usesImageRotate == false {
                footer = unsafe String(format: String(localized: "settingsFooter_rotateImage",
                                               comment: "Install the rotateImage plugin…"),
                                pwgRotateImagePluginName)
            }
        case .cache:
            // Data and images are cached per server, uploads per account
            footer = String(localized: "settingsFooter_cache",
                            comment: "Data, thumbnails, photos and videos are cached for this server and shared by its accounts.")
            if userData.hasUploadRights {
                footer += " " + String(localized: "settingsFooter_cacheUploads", comment: "Uploads belong to this account.")
            }
        case .about:
            footer = ServerVars.shared.pwgStatistics
        default:
            footer = ""
        }
        return footer
    }
    
    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        let text = getContentOfFooter(inSection: section)
        return TableViewUtilities.heightOfFooter(withText: text,
                                                 width: tableView.frame.width)
    }
    
    /// Returns the webpage which should be opened when tapping some text of the footer, if any.
    private func getLinkOfFooter(inSection section: Int) -> (url: URL, text: String)? {
        switch activeSection(section) {
        case .albums:
            // Propose to visit the page of the ShareAlbum plugin on piwigo.org
            guard userData.hasAdminRights, ServerVars.shared.usesShareAlbum == false,
                  let url = URL(string: pwgShareAlbumPluginURL)
            else { return nil }
            return (url, pwgShareAlbumPluginName)
        case .images:
            // Propose to visit the page of the rotateImage plugin on piwigo.org
            guard userData.hasAdminRights, ServerVars.shared.usesImageRotate == false,
                  let url = URL(string: pwgRotateImagePluginURL)
            else { return nil }
            return (url, pwgRotateImagePluginName)
        default:
            return nil
        }
    }
    
    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let text = getContentOfFooter(inSection: section)
        let link = getLinkOfFooter(inSection: section)
        return TableViewUtilities.viewOfFooter(withText: text, alignment: .center,
                                               link: link?.url, onText: link?.text ?? "")
    }
    
    
    // MARK: - Cell Management
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch activeSection(indexPath.section) {
        // MARK: Server
        case .server /* Piwigo Server */:
            break

        // MARK: Logout
        case .logout /* Logout */:
            loginLogout()

        // MARK: Albums
        case .albums /* Albums */:
            switch indexPath.row {
            case 0 /* Default album */:
                let categorySB = UIStoryboard(name: "SelectCategoryViewController", bundle: nil)
                guard let categoryVC = categorySB.instantiateViewController(withIdentifier: "SelectCategoryViewController") as? SelectCategoryViewController
                else { preconditionFailure("Could not load SelectCategoryViewController") }
                categoryVC.userData = userData
                if categoryVC.setInput(parameter: AlbumVars.shared.defaultCategory,
                                       for: .setDefaultAlbum) {
                    categoryVC.delegate = self
                    navigationController?.pushViewController(categoryVC, animated: true)
                }
            case 1 /* Thumbnail file selection */:
                let defaultThumbnailSizeSB = UIStoryboard(name: "DefaultAlbumThumbnailSizeViewController", bundle: nil)
                guard let defaultThumbnailSizeVC = defaultThumbnailSizeSB.instantiateViewController(withIdentifier: "DefaultAlbumThumbnailSizeViewController") as? DefaultAlbumThumbnailSizeViewController
                else { preconditionFailure("Could not load DefaultAlbumThumbnailSizeViewController") }
                defaultThumbnailSizeVC.delegate = self
                navigationController?.pushViewController(defaultThumbnailSizeVC, animated: true)
            default:
                break
            }

        // MARK: Images
        case .images /* Images */:
            var row = indexPath.row
            row += defaultSortUnknown ? 0 : 1
            switch row {
            case 0 /* Sort method selection */:
                let categorySB = UIStoryboard(name: "CategorySortViewController", bundle: nil)
                guard let categoryVC = categorySB.instantiateViewController(withIdentifier: "CategorySortViewController") as? CategorySortViewController
                else { preconditionFailure("Could not load CategorySortViewController") }
                categoryVC.sortDelegate = self
                navigationController?.pushViewController(categoryVC, animated: true)
            case 1 /* Thumbnail file selection */:
                let defaultThumbnailSizeSB = UIStoryboard(name: "DefaultImageThumbnailSizeViewController", bundle: nil)
                guard let defaultThumbnailSizeVC = defaultThumbnailSizeSB.instantiateViewController(withIdentifier: "DefaultImageThumbnailSizeViewController") as? DefaultImageThumbnailSizeViewController
                else { preconditionFailure("Could not load DefaultImageThumbnailSizeViewController") }
                defaultThumbnailSizeVC.delegate = self
                navigationController?.pushViewController(defaultThumbnailSizeVC, animated: true)
            case 3 /* Preview file selection */:
                let defaultImageSizeSB = UIStoryboard(name: "DefaultImageSizeViewController", bundle: nil)
                guard let defaultImageSizeVC = defaultImageSizeSB.instantiateViewController(withIdentifier: "DefaultImageSizeViewController") as? DefaultImageSizeViewController
                else { preconditionFailure("Could not load DefaultImageSizeViewController") }
                defaultImageSizeVC.delegate = self
                navigationController?.pushViewController(defaultImageSizeVC, animated: true)
            default:
                break
            }

        // MARK: Videos
        case .videos :
            switch indexPath.row {
            default:
                break
            }
        
        // MARK: Uploads
        case .uploads /* Default upload Settings */:
            var row = indexPath.row
            row += (!userData.hasAdminRights && (row > 0)) ? 1 : 0
            row += (!UploadVars.shared.resizeImageOnUpload && (row > 4)) ? 2 : 0
            row += (!UploadVars.shared.compressImageOnUpload && (row > 7)) ? 1 : 0
            row += (!UIDevice.current.hasCellular && (row > 9)) ? 1 : 0
            switch row {
            case 1 /* Default privacy selection */:
                let privacySB = UIStoryboard(name: "SelectPrivacyViewController", bundle: nil)
                guard let privacyVC = privacySB.instantiateViewController(withIdentifier: "SelectPrivacyViewController") as? SelectPrivacyViewController
                else { preconditionFailure("Could not load SelectPrivacyViewController") }
                privacyVC.delegate = self
                privacyVC.privacy = pwgPrivacy(rawValue: UploadVars.shared.defaultPrivacyLevel) ?? .everybody
                navigationController?.pushViewController(privacyVC, animated: true)

            case 2 /* Live Photos */:
                let livePhotoSB = UIStoryboard(name: "UploadLivePhotoViewController", bundle: nil)
                guard let livePhotoVC = livePhotoSB.instantiateViewController(withIdentifier: "UploadLivePhotoViewController") as? UploadLivePhotoViewController
                else { preconditionFailure("Could not load UploadLivePhotoViewController") }
                livePhotoVC.delegate = self
                livePhotoVC.uploadLivePhotoAs = UploadVars.shared.uploadLivePhotoAs
                navigationController?.pushViewController(livePhotoVC, animated: true)

            case 5 /* Upload Photo Size */:
                let uploadPhotoSizeSB = UIStoryboard(name: "UploadPhotoSizeViewController", bundle: nil)
                guard let uploadPhotoSizeVC = uploadPhotoSizeSB.instantiateViewController(withIdentifier: "UploadPhotoSizeViewController") as? UploadPhotoSizeViewController
                else { preconditionFailure("Could not load UploadPhotoSizeViewController") }
                uploadPhotoSizeVC.delegate = self
                uploadPhotoSizeVC.photoMaxSize = UploadVars.shared.photoMaxSize
                navigationController?.pushViewController(uploadPhotoSizeVC, animated: true)

            case 6 /* Upload Video Size */:
                let uploadVideoSizeSB = UIStoryboard(name: "UploadVideoSizeViewController", bundle: nil)
                guard let uploadVideoSizeVC = uploadVideoSizeSB.instantiateViewController(withIdentifier: "UploadVideoSizeViewController") as? UploadVideoSizeViewController
                else { preconditionFailure("Could not load UploadVideoSizeViewController") }
                uploadVideoSizeVC.delegate = self
                uploadVideoSizeVC.videoMaxSize = UploadVars.shared.videoMaxSize
                navigationController?.pushViewController(uploadVideoSizeVC, animated: true)

            case 9 /* Rename Filename Before Upload */:
                let filenameSB = UIStoryboard(name: "RenameFileViewController", bundle: nil)
                guard let filenameVC = filenameSB.instantiateViewController(withIdentifier: "RenameFileViewController") as? RenameFileViewController
                else { preconditionFailure("Could not load RenameFileViewController") }
                filenameVC.delegate = self
                filenameVC.currentCounter = UploadVars.shared.categoryCounterInit
                filenameVC.prefixBeforeUpload = UploadVars.shared.prefixFileNameBeforeUpload
                filenameVC.prefixActions = UploadVars.shared.prefixFileNameActionList.actions
                filenameVC.replaceBeforeUpload = UploadVars.shared.replaceFileNameBeforeUpload
                filenameVC.replaceActions = UploadVars.shared.replaceFileNameActionList.actions
                filenameVC.suffixBeforeUpload = UploadVars.shared.suffixFileNameBeforeUpload
                filenameVC.suffixActions = UploadVars.shared.suffixFileNameActionList.actions
                filenameVC.changeCaseBeforeUpload = UploadVars.shared.changeCaseOfFileExtension
                filenameVC.caseOfFileExtension = FileExtCase(rawValue: UploadVars.shared.caseOfFileExtension) ?? .keep
                navigationController?.pushViewController(filenameVC, animated: true)

            case 11 /* Auto Upload */:
                let autoUploadSB = UIStoryboard(name: "AutoUploadViewController", bundle: nil)
                guard let autoUploadVC = autoUploadSB.instantiateViewController(withIdentifier: "AutoUploadViewController") as? AutoUploadViewController
                else { preconditionFailure("Could not load AutoUploadViewController") }
                autoUploadVC.userData = userData
                navigationController?.pushViewController(autoUploadVC, animated: true)

            case 13 /* Advanced Options */:
                let advancedOptionsSB = UIStoryboard(name: "AdvancedOptionsViewController", bundle: nil)
                guard let advancedOptionsVC = advancedOptionsSB.instantiateViewController(withIdentifier: "AdvancedOptionsViewController") as? AdvancedOptionsViewController
                else { preconditionFailure("Could not load AdvancedOptionsViewController") }
                navigationController?.pushViewController(advancedOptionsVC, animated: true)
            
            default:
                break
            }

        // MARK: Privacy
        case .privacy   /* Privacy */:
            switch indexPath.row {
            case 0 /* Clear cache */:
                // Display numpad for setting up a passcode
                let appLockSB = UIStoryboard(name: "LockOptionsViewController", bundle: nil)
                guard let appLockVC = appLockSB.instantiateViewController(withIdentifier: "LockOptionsViewController") as? LockOptionsViewController
                else { preconditionFailure("Could not load LockOptionsViewController") }
                appLockVC.delegate = self
                navigationController?.pushViewController(appLockVC, animated: true)

            case 1 /* Clear Clipboard */:
                // Display list of delays
                let delaySB = UIStoryboard(name: "ClearClipboardViewController", bundle: nil)
                guard let delayVC = delaySB.instantiateViewController(withIdentifier: "ClearClipboardViewController") as? ClearClipboardViewController
                else { preconditionFailure("Could not load ClearClipboardViewController") }
                delayVC.delegate = self
                navigationController?.pushViewController(delayVC, animated: true)

            default:
                break
            }

        // MARK: Appearance
        case .appearance /* Appearance */:
            let colorPaletteSB = UIStoryboard(name: "ColorPaletteViewController", bundle: nil)
            guard let colorPaletteVC = colorPaletteSB.instantiateViewController(withIdentifier: "ColorPaletteViewController") as? ColorPaletteViewController
            else { preconditionFailure("Could not load ColorPaletteViewController") }
            navigationController?.pushViewController(colorPaletteVC, animated: true)

        // MARK: Cache
        case .clear /* Cache Clear */:
            switch indexPath.row {
            case 0 /* Clear cache */:
                // Determine position of cell in table view
                let section = SettingsSection.clear.rawValue - (userData.hasUploadRights ? 0 : 1)
                let rowAtIndexPath = IndexPath(row: 0, section: section)
                let rectOfCellInTableView = settingsTableView?.rectForRow(at: rowAtIndexPath)
                
                // Present list of actions
                let alert = getClearCacheAlert()
                alert.view.tintColor = PwgColor.tintColor
                alert.overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
                alert.popoverPresentationController?.sourceView = settingsTableView
                alert.popoverPresentationController?.permittedArrowDirections = [.up, .down]
                alert.popoverPresentationController?.sourceRect = rectOfCellInTableView ?? CGRect.zero
                present(alert, animated: true, completion: {
                    // Bugfix: iOS9 - Tint not fully Applied without Reapplying
                    alert.view.tintColor = PwgColor.tintColor
                })
            default:
                break
            }

        // MARK: Information
        case .about /* About — Informations */:
            switch indexPath.row {
            case 0 /* Open piwigo.org webpage */:
                if let url = URL(string: String(localized: "settings_pwgURL", comment: "https://piwigo.org")) {
                    UIApplication.shared.open(url)
                }
            case 1 /* Open Piwigo App Store page for rating */:
                // See https://itunes.apple.com/us/app/piwigo/id472225196?ls=1&mt=8
                if let url = URL(string: "itms-apps://itunes.apple.com/app/piwigo/id472225196?action=write-review") {
                    UIApplication.shared.open(url)
                }
            case 2 /* Open Piwigo Crowdin page for translating */:
                if let url = URL(string: "https://crowdin.com/project/piwigo-mobile") {
                    UIApplication.shared.open(url)
                }
            case 3 /* Open Release Notes page */:
                let releaseNotesSB = UIStoryboard(name: "ReleaseNotesViewController", bundle: nil)
                guard let releaseNotesVC = releaseNotesSB.instantiateViewController(withIdentifier: "ReleaseNotesViewController") as? ReleaseNotesViewController
                else { preconditionFailure("Could not load ReleaseNotesViewController") }
                navigationController?.pushViewController(releaseNotesVC, animated: true)
            case 4 /* Open Acknowledgements page */:
                let aboutSB = UIStoryboard(name: "AboutViewController", bundle: nil)
                guard let aboutVC = aboutSB.instantiateViewController(withIdentifier: "AboutViewController") as? AboutViewController
                else { preconditionFailure("Could not load AboutViewController") }
                navigationController?.pushViewController(aboutVC, animated: true)
            case 5 /* Open Privacy Policy page */:
                let privacyPolicySB = UIStoryboard(name: "PrivacyPolicyViewController", bundle: nil)
                guard let privacyPolicyVC = privacyPolicySB.instantiateViewController(withIdentifier: "PrivacyPolicyViewController") as? PrivacyPolicyViewController
                else { preconditionFailure("Could not load PrivacyPolicyViewController") }
                navigationController?.pushViewController(privacyPolicyVC, animated: true)
            default:
                break
            }

        // MARK: Troubleshoot
        case .troubleshoot /* Troubleshoot */:
            switch indexPath.row {
            case 0 /* Open Logs page */:
                let errorLogsSB = UIStoryboard(name: "TroubleshootingViewController", bundle: nil)
                guard let errorLogsVC = errorLogsSB.instantiateViewController(withIdentifier: "TroubleshootingViewController") as? TroubleshootingViewController
                else { preconditionFailure("Could not load TroubleshootingViewController") }
                navigationController?.pushViewController(errorLogsVC, animated: true)

            case 1 /* Open Piwigo documentation webpage with default browser */:
                if let url = URL(string: "https://doc.piwigo.org") {
                    UIApplication.shared.open(url)
                }

            case 2 /* Open Piwigo support forum webpage with default browser */:
                if let url = URL(string: "https://piwigo.org/forum") {
                    UIApplication.shared.open(url)
                }

            case 3 /* Prepare draft email */:
                // Get mail composer if possible
                guard let composeVC = SettingsUtilities.getMailComposer() else { return }
                composeVC.mailComposeDelegate = self

                // Present the view controller modally.
                present(composeVC, animated: true)

            default:
                break
            }
        
        default:
            break
        }
    }
}
