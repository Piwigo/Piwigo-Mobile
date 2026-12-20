//
//  SettingsViewController+UITableViewDataSource.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 01/01/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import MessageUI
import PwgKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit

// MARK: UITableViewDataSource Methods
extension SettingsViewController: UITableViewDataSource
{
    // MARK: - Sections
    func activeSection(_ section: Int) -> SettingsSection {
        // User can upload images/videos if he/she is logged in and has:
        // — admin rights
        // — normal rights with upload access to some categories with Community
        var rawSection = section
        if !userData.hasUploadRights, rawSection > SettingsSection.videos.rawValue {
            rawSection += 1
        }
        guard let activeSection = SettingsSection(rawValue: rawSection)
        else { fatalError("Unknown Section index!") }
        return activeSection
    }
    
    func numberOfSections(in tableView: UITableView) -> Int {
        var nberSections = SettingsSection.count.rawValue
        nberSections -= (userData.hasUploadRights ? 0 : 1)
        return nberSections
    }
    
    
    // MARK: - Rows
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        var nberOfRows = 0
        switch activeSection(section) {
        case .server:
            nberOfRows = 2
        case .logout:
            nberOfRows = 1
        case .albums:
            nberOfRows = 4
        case .images:
            // Present default image sort option only when Piwigo server version < 14.0
            nberOfRows = 3 + (defaultSortUnknown ? 1 : 0)
        case .videos:
            nberOfRows = 2
        case .uploads:
            nberOfRows = 9 + (userData.hasAdminRights ? 1 : 0)
            nberOfRows += (UploadVars.shared.resizeImageOnUpload ? 2 : 0)
            nberOfRows += (UploadVars.shared.compressImageOnUpload ? 1 : 0)
            nberOfRows += UIDevice.current.hasCellular ? 1 : 0
        case .privacy:
            nberOfRows = 2
        case .appearance:
            nberOfRows = 1
        case .cache:
            nberOfRows = 4 + (userData.hasUploadRights ? 1 : 0)
        case .clear:
            nberOfRows = 1
        case .about:
            nberOfRows = 6
        case .troubleshoot:
            nberOfRows = 4
        default:
            break
        }
        return nberOfRows
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        var tableViewCell = UITableViewCell()
        let contentSizeCategory = traitCollection.preferredContentSizeCategory
        switch activeSection(indexPath.section) {
        // MARK: Server
        case .server /* Piwigo Server */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell") }
            switch indexPath.row {
            case 0:
                // See https://iosref.com/res
                let title = String(localized: "settings_server", comment: "Address")
                cell.configure(with: title, detail: ServerVars.shared.service)
                cell.accessoryType = UITableViewCell.AccessoryType.none
                cell.accessibilityIdentifier = "server"
            
            case 1:
                let title = String(localized: "settings_username", comment: "Username")
                let detail = ServerVars.shared.username.isEmpty ? String(localized: "settings_notLoggedIn", comment: " - Not Logged In - ") : ServerVars.shared.username
                cell.configure(with: title, detail: detail)
                cell.accessoryType = UITableViewCell.AccessoryType.none
                cell.accessibilityIdentifier = "user"
            
            default:
                break
            }
            tableViewCell = cell

        case .logout /* Login/Logout Button */:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "ButtonTableViewCell", for: indexPath) as? ButtonTableViewCell
            else { preconditionFailure("Could not load ButtonTableViewCell") }
            if ServerVars.shared.username.isEmpty {
                cell.configure(with: String(localized: "login", comment: "Login"))
            } else {
                cell.configure(with: String(localized: "settings_logout", comment: "Logout"))
            }
            cell.accessibilityIdentifier = "logout"
            tableViewCell = cell
        
        // MARK: Albums
        case .albums /* Albums */:
            switch indexPath.row {
            case 0 /* Default album */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                let title = String(localized: "setDefaultCategory_title", comment: "Default Album")
                cell.configure(with: title, detail: defaultAlbumName())
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "defaultAlbum"
                tableViewCell = cell

            case 1 /* Thumbnail file */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                let title = String(localized: "defaultThumbnailFile", comment: "Thumbnail File")
                let albumImageSize = pwgImageSize(rawValue: AlbumVars.shared.defaultAlbumThumbnailSize) ?? .medium
                cell.configure(with: title, detail: albumImageSize.name)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "defaultAlbumThumbnailFile"
                tableViewCell = cell
                
            case 2 /* Number of recent albums */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "SliderTableViewCell"
                    : "SliderTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? SliderTableViewCell
                else { preconditionFailure("Could not load SliderTableViewCell") }
                // Slider value
                let value = Float(CacheVars.shared.maxNberRecentCategories)

                // Slider configuration
                // See https://iosref.com/res
                cell.configure(with: Localized.recentAlbums, value: value, increment: 1, minValue: 3, maxValue: 10, prefix: "", suffix: "/10")
                cell.cellSliderBlock = { newValue in
                    // Update settings
                    CacheVars.shared.maxNberRecentCategories = Int(newValue)
                }
                cell.accessibilityIdentifier = "maxNberRecentAlbums"
                tableViewCell = cell

            case 3 /* Recent period */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "SliderTableViewCell"
                    : "SliderTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? SliderTableViewCell
                else { preconditionFailure("Could not load SliderTableViewCell") }
                // Slider value is the index of kRecentPeriods
                var value:Float = Float(ServerVars.shared.recentPeriodIndex)
                value = min(value, Float(ServerVars.shared.recentPeriodList.count - 1))
                value = max(0.0, value)

                // Slider configuration
                let title = String(localized: "recentPeriod_title", comment: "Recent Period")
                cell.configure(with: title, value: value, increment: Float(ServerVars.shared.recentPeriodKey),
                               minValue: 0.0, maxValue: Float(ServerVars.shared.recentPeriodList.count - 1),
                               prefix: "", suffix: String(localized: "recentPeriod_days", comment: "%@ days"))
                cell.cellSliderBlock = { newValue in
                    // Update settings in cache
                    // Server settings will be updated when the view will disappear
                    let index = Int(newValue)
                    if index >= 0, index < ServerVars.shared.recentPeriodList.count {
                        ServerVars.shared.recentPeriodIndex = index
                    }
                }
                cell.accessibilityIdentifier = "recentPeriod"
                tableViewCell = cell

            default:
                break
            }
        
        // MARK: Images
        case .images /* Images */:
            let row = indexPath.row + (defaultSortUnknown ? 0 : 1)
            switch row {
            case 0 /* Default Sort */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                // See https://iosref.com/res
                let title = String(localized: "defaultImageSort", comment: "Default Sort")
                cell.configure(with: title, detail: AlbumVars.shared.defaultSort.name)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "defaultSort"
                tableViewCell = cell
 
            case 1 /* Thumbnail file */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                // See https://iosref.com/res
                let title = String(localized: "defaultThumbnailFile", comment: "Thumbnail File")
                let thumbnailSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
                cell.configure(with: title, detail: thumbnailSize.name)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "defaultImageThumbnailFile"
                tableViewCell = cell

            case 2 /* Number of thumbnails */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "SliderTableViewCell"
                    : "SliderTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? SliderTableViewCell
                else { preconditionFailure("Could not load SliderTableViewCell") }
                // Min/max number of thumbnails per row depends on selected file
                let thumbnailSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
                let scale = CGFloat(fmax(1.0, self.view.traitCollection.displayScale))
                let maxWidth = thumbnailSize.minPoints(forScale: scale) * scale // i.e. 1 screen point = 1 image pixel
                let minNberOfImages = Float(AlbumUtilities.imagesPerRowInPortrait(forMaxWidth: maxWidth))
                
                // Slider value, chek that default number fits inside selected range
                if Float(AlbumVars.shared.thumbnailsPerRowInPortrait) > (2 * minNberOfImages) {
                    AlbumVars.shared.thumbnailsPerRowInPortrait = Int(2 * minNberOfImages)
                }
                if Float(AlbumVars.shared.thumbnailsPerRowInPortrait) < minNberOfImages {
                    AlbumVars.shared.thumbnailsPerRowInPortrait = Int(minNberOfImages)
                }
                let value = Float(AlbumVars.shared.thumbnailsPerRowInPortrait)
                
                // Slider configuration
                // See https://iosref.com/res
                let title = String(localized: "defaultNberOfThumbnails", comment: "Number/Row")
                cell.configure(with: title, value: value, increment: 1, minValue: minNberOfImages, maxValue: minNberOfImages * 2, prefix: "", suffix: "/\(Int(minNberOfImages * 2))")
                cell.cellSliderBlock = { newValue in
                    // Update settings
                    AlbumVars.shared.thumbnailsPerRowInPortrait = Int(newValue)
                }
                cell.accessibilityIdentifier = "nberThumbnailFiles"
                tableViewCell = cell
                
            case 3 /* Preview File */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                // See https://iosref.com/res
                let title = String(localized: "defaultPreviewFile", comment: "Preview File")
                let imageSize = pwgImageSize(rawValue: ImageVars.shared.defaultImagePreviewSize) ?? .fullRes
                cell.configure(with: title, detail: imageSize.name)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "defaultImagePreviewSize"
                tableViewCell = cell
                    
            default:
                break
            }
        
        // MARK: Videos
        case .videos /* Videos */:
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
            else { preconditionFailure("Could not load SwitchTableViewCell") }

            switch indexPath.row {
            case 0:
                cell.configure(with: String(localized: "settings_videoAutoPlay", comment: "Auto-Play"))
                
                // Switch status
                cell.cellSwitch.setOn(VideoVars.shared.autoPlayOnDevice, animated: true)
                cell.cellSwitch.accessibilityIdentifier = "switchAutoPlayOnDevice"
                cell.cellSwitchBlock = { switchState in
                    VideoVars.shared.autoPlayOnDevice = switchState
                }
                cell.accessibilityIdentifier = "switchAutoPlayOnDevice"
                tableViewCell = cell

            case 1:
                cell.configure(with: String(localized: "settings_videoLoop", comment: "Loop Videos"))
                
                // Switch status
                cell.cellSwitch.setOn(VideoVars.shared.loopVideosOnDevice, animated: true)
                cell.cellSwitch.accessibilityIdentifier = "switchLoopVideosOnDevice"
                cell.cellSwitchBlock = { switchState in
                    VideoVars.shared.loopVideosOnDevice = switchState
                }
                cell.accessibilityIdentifier = "switchLoopVideosOnDevice"
                tableViewCell = cell

            default:
                break
            }

        // MARK: Uploads
        case .uploads /* Default Upload Settings */:
            var row = indexPath.row
            row += (!userData.hasAdminRights && (row > 0)) ? 1 : 0
            row += (!UploadVars.shared.resizeImageOnUpload && (row > 4)) ? 2 : 0
            row += (!UploadVars.shared.compressImageOnUpload && (row > 7)) ? 1 : 0
            row += (!UIDevice.current.hasCellular && (row > 9)) ? 1 : 0
            switch row {
            case 0 /* Author Name? */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "TextFieldTableViewCell"
                    : "TextFieldTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? TextFieldTableViewCell
                else { preconditionFailure("Could not load TextFieldTableViewCell") }
                // See https://iosref.com/res
                var title: String
                let input: String = UploadVars.shared.defaultAuthor
                let placeHolder: String = String(localized: "settings_defaultAuthorPlaceholder", comment: "Author Name")
                if view.bounds.size.width > 375 {
                    title = String(localized: "settings_defaultAuthorLong", comment: "Author Name")
                } else {
                    title = String(localized: "settings_defaultAuthor", comment: "Author")
                }
                cell.configure(with: title, input: input, placeHolder: placeHolder)
                cell.rightTextField.delegate = self
                cell.rightTextField.tag = TextFieldTag.author.rawValue
                cell.accessibilityIdentifier = "defaultAuthorName"
                tableViewCell = cell
                
            case 1 /* Privacy Level? */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell")}
                let defaultLevel = pwgPrivacy(rawValue: UploadVars.shared.defaultPrivacyLevel)!.name
                // See https://iosref.com/res
                if view.bounds.size.width > 440 {
                    cell.configure(with: String(localized: "privacyLevel", comment: "Privacy Level"), detail: defaultLevel)
                } else {
                    cell.configure(with: String(localized: "settings_defaultPrivacy", comment: "Privacy"), detail: defaultLevel)
                }
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "defaultPrivacyLevel"
                tableViewCell = cell
                
            case 2 /* Live Photos */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                cell.configure(with: String(localized: "settings_livePhotos", comment: "Live Photos"),
                               detail: UploadVars.shared.uploadLivePhotoAs.name)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "uploadLivePhotoAs"
                tableViewCell = cell

            case 3 /* Strip private Metadata? */:
                guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
                else { preconditionFailure("Could not load SwitchTableViewCell") }
                // See https://iosref.com/res
                if view.bounds.size.width > 440 {
                    cell.configure(with: String(localized: "settings_stripGPSdataLong", comment: "Strip Private Metadata"))
                } else {
                    cell.configure(with: String(localized: "settings_stripGPSdata", comment: "Strip Metadata"))
                }
                cell.cellSwitch.setOn(UploadVars.shared.stripGPSdataOnUpload, animated: true)
                cell.cellSwitchBlock = { switchState in
                    UploadVars.shared.stripGPSdataOnUpload = switchState
                }
                cell.accessibilityIdentifier = "stripMetadataBeforeUpload"
                tableViewCell = cell
                
            case 4 /* Resize Before Upload? */:
                guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
                else { preconditionFailure("Could not load SwitchTableViewCell") }
                if view.bounds.size.width > 440 {
                    cell.configure(with: String(localized: "settings_photoResizeLong", comment: "Downsize Photo"))
                } else {
                    cell.configure(with: String(localized: "settings_photoResize", comment: "Downsize"))
                }
                cell.cellSwitch.setOn(UploadVars.shared.resizeImageOnUpload, animated: true)
                cell.cellSwitchBlock = { switchState in
                    // Number of rows will change accordingly
                    UploadVars.shared.resizeImageOnUpload = switchState
                    // Position of the row that should be added/removed
                    let photoAtIndexPath = IndexPath(row: 4 + (self.userData.hasAdminRights ? 1 : 0),
                                                   section: SettingsSection.uploads.rawValue)
                    let videoAtIndexPath = IndexPath(row: 5 + (self.userData.hasAdminRights ? 1 : 0),
                                                   section: SettingsSection.uploads.rawValue)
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
                
            case 5 /* Upload Photo Size */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                cell.configure(with: "… " + String(localized: "severalImages", comment: "Photos"),
                               detail: pwgPhotoMaxSizes(rawValue: UploadVars.shared.photoMaxSize)?.name ?? pwgPhotoMaxSizes(rawValue: 0)!.name)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "defaultUploadPhotoSize"
                tableViewCell = cell
                
            case 6 /* Upload Video Size */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                cell.configure(with: "… " + String(localized: "severalVideos", comment: "Videos"),
                               detail: pwgVideoMaxSizes(rawValue: UploadVars.shared.videoMaxSize)?.name ?? pwgVideoMaxSizes(rawValue: 0)!.name)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "defaultUploadVideoSize"
                tableViewCell = cell
                
            case 7 /* Compress before Upload? */:
                guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
                else { preconditionFailure("Could not load SwitchTableViewCell") }
                // See https://iosref.com/res
                if view.bounds.size.width > 440 {
                    cell.configure(with: String(localized: "settings_photoCompressLong", comment: "Compress Photo"))
                } else {
                    cell.configure(with: String(localized: "settings_photoCompress", comment: "Compress"))
                }
                cell.cellSwitch.setOn(UploadVars.shared.compressImageOnUpload, animated: true)
                cell.cellSwitchBlock = { switchState in
                    // Number of rows will change accordingly
                    UploadVars.shared.compressImageOnUpload = switchState
                    // Position of the row that should be added/removed
                    let rowAtIndexPath = IndexPath(row: 5 + (self.userData.hasAdminRights ? 1 : 0)
                                                          + (UploadVars.shared.resizeImageOnUpload ? 2 : 0),
                                                   section: SettingsSection.uploads.rawValue)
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
                
            case 8 /* Image Quality slider */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "SliderTableViewCell"
                    : "SliderTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? SliderTableViewCell
                else { preconditionFailure("Could not load SliderTableViewCell") }
                // Slider value
                let value = Float(UploadVars.shared.photoQuality)

                // Slider configuration
                let title = unsafe String(format: "… %@", String(localized: "settings_photoQuality", comment: "Quality"))
                cell.configure(with: title, value: value, increment: 1, minValue: 50, maxValue: 98, prefix: "", suffix: "%")
                cell.cellSliderBlock = { newValue in
                    // Update settings
                    UploadVars.shared.photoQuality = Int16(newValue)
                }
                cell.accessibilityIdentifier = "compressionRatio"
                tableViewCell = cell
                
            case 9 /* Rename Filename Before Upload */:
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
                if isRenameFileAtiveByDefault == true {
                    detail = String(localized: "settings_autoUploadEnabled", comment: "On")
                } else {
                    detail = String(localized: "settings_autoUploadDisabled", comment: "Off")
                }
                cell.configure(with: title, detail: detail)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "modifyFilename"
                tableViewCell = cell

            case 10 /* Wi-Fi Only? */:
                guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
                else { preconditionFailure("Could not load SwitchTableViewCell") }
                cell.configure(with: String(localized: "settings_wifiOnly", comment: "Wi-Fi Only"))
                cell.cellSwitch.setOn(UploadVars.shared.wifiOnlyUploading, animated: true)
                cell.cellSwitchBlock = { switchState in
                    // Change option
                    UploadVars.shared.wifiOnlyUploading = switchState
                    // Relaunch uploads in background queue if disabled
                    if switchState == false {
                        // Resume upload operations in background queue
                        UploadVars.shared.isPaused = false
                        Task(priority: .utility) { @UploadManagerActor in
                            #if os(iOS) && !targetEnvironment(macCatalyst) && !targetEnvironment(simulator)
                            if #available(iOS 26.0, *) {
                                // Launch new continued upload task if possible
                                if UploadVars.shared.isContinuedProcessingTaskActive == false {
                                    UploadManager.shared.runContinuedUploadTask()
                                }
                            }
                            else {
                                // Process next uploads if possible
                                await UploadManagerActor.shared.processNextUpload()
                            }
                            #elseif targetEnvironment(macCatalyst) || targetEnvironment(simulator)
                            // Process next uploads if possible
                            await UploadManagerActor.shared.processNextUpload()
                            #endif
                        }
                    }
                }
                cell.accessibilityIdentifier = "wifiOnly"
                tableViewCell = cell

            case 11 /* Auto-upload */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                let title: String
                if view.bounds.size.width > 440 {
                    title = String(localized: "settings_autoUploadLong", comment: "Auto Upload Photos")
                } else {
                    title = String(localized: "settings_autoUpload", comment: "Auto Upload")
                }
                let detail: String
                if UploadVars.shared.isAutoUploadActive == true {
                    detail = String(localized: "settings_autoUploadEnabled", comment: "On")
                } else {
                    detail = String(localized: "settings_autoUploadDisabled", comment: "Off")
                }
                cell.configure(with: title, detail: detail)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "autoUpload"
                tableViewCell = cell

            case 12 /* Delete image after upload? */:
                guard let cell = tableView.dequeueReusableCell(withIdentifier: "SwitchTableViewCell", for: indexPath) as? SwitchTableViewCell
                else { preconditionFailure("Could not load SwitchTableViewCell") }
                // See https://iosref.com/res
                if view.bounds.size.width > 430 {
                    cell.configure(with: String(localized: "settings_deleteImageLong", comment: "Delete Image After"))
                } else {
                    cell.configure(with: String(localized: "settings_deleteImage", comment: "Delete After"))
                }
                cell.cellSwitch.setOn(UploadVars.shared.deleteImageAfterUpload, animated: true)
                cell.cellSwitchBlock = { switchState in
                    UploadVars.shared.deleteImageAfterUpload = switchState
                }
                cell.accessibilityIdentifier = "deleteAfterUpload"
                tableViewCell = cell
                
            case 13 /* Advanced Options */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell3"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                // See https://iosref.com/res
                cell.configure(with: String(localized: "settings_advancedOptions", comment: "Advanced Options"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "advancedOptions"
                tableViewCell = cell
                
            default:
                break
        }
        
        // MARK: Privacy
        case .privacy   /* Privacy */:
            switch indexPath.row {
            case 0 /* App Lock */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                let title = String(localized: "settings_appLock", comment: "App Lock")
                let detail: String
                if UIVars.shared.isAppLockActive == true {
                    detail = String(localized: "settings_autoUploadEnabled", comment: "On")
                } else {
                    detail = String(localized: "settings_autoUploadDisabled", comment: "Off")
                }
                cell.configure(with: title, detail: detail)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "appLock"
                tableViewCell = cell
            
            case 1 /* Clear Clipboard */:
                let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                    ? "LabelTableViewCell"
                    : "LabelTableViewCell2"
                guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
                else { preconditionFailure("Could not load LabelTableViewCell") }
                let title = String(localized: "settings_clearClipboard", comment: "Clear Clipboard")
                let detail = pwgClearClipboard(rawValue: AppVars.shared.clearClipboardDelay)?.delayUnit ?? ""
                cell.configure(with: title, detail: detail)
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "clearClipboard"
                tableViewCell = cell
                
            default:
                break
            }

        // MARK: Appearance
        case .appearance /* Appearance */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell") }
            let title = String(localized: "settingsHeader_colorPalette", comment: "Color Palette")
            let detail: String
            if UIVars.shared.isLightPaletteModeActive == true {
                detail = String(localized: "settings_lightColor", comment: "Light")
            } else if UIVars.shared.isDarkPaletteModeActive == true {
                detail = String(localized: "settings_darkColor", comment: "Dark")
            } else {
                detail = String(localized: "settings_switchPalette", comment: "Automatic")
            }
            cell.configure(with: title, detail: detail)
            cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
            cell.accessibilityIdentifier = "colorPalette"
            tableViewCell = cell

        // MARK: Cache
        case .cache /* Cache Settings */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell2"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell") }
            switch indexPath.row {
            case 0 /* Core Data store */:
                let title = String(localized: "settings_database", comment: "Data")
                cell.configure(with: title, detail: self.dataCacheSize)
                cell.accessoryType = UITableViewCell.AccessoryType.none
                cell.accessibilityIdentifier = "dataCache"
                tableViewCell = cell
                
            case 1 /* Album and Photo Thumbnails */:
                let title = String(localized: "settingsHeader_thumbnails", comment: "Thumbnails")
                cell.configure(with: title, detail: self.thumbCacheSize)
                cell.accessoryType = UITableViewCell.AccessoryType.none
                cell.accessibilityIdentifier = "thumbnailCache"
                tableViewCell = cell
                
            case 2 /* Photos */:
                let title = String(localized: "severalImages", comment: "Photos")
                cell.configure(with: title, detail: self.photoCacheSize)
                cell.accessoryType = UITableViewCell.AccessoryType.none
                cell.accessibilityIdentifier = "photoCache"
                tableViewCell = cell
                
            case 3 /* Videos */:
                let title = String(localized: "severalVideos", comment: "Videos")
                cell.configure(with: title, detail: self.videoCacheSize)
                cell.accessoryType = UITableViewCell.AccessoryType.none
                cell.accessibilityIdentifier = "videoCache"
                tableViewCell = cell
                
            case 4 /* Upload Requests */:
                let title = String(localized: "UploadRequests_cache", comment: "Uploads")
                cell.configure(with: title, detail: self.uploadCacheSize)
                cell.accessoryType = UITableViewCell.AccessoryType.none
                cell.accessibilityIdentifier = "uploadCache"
                tableViewCell = cell
                
            default:
                break
            }

        case .clear /* Clear Cache Button */:
            switch indexPath.row {
            case 0 /* Clear */:
                guard let cell = tableView.dequeueReusableCell(withIdentifier: "ButtonTableViewCell", for: indexPath) as? ButtonTableViewCell
                else { preconditionFailure("Could not load ButtonTableViewCell") }
                cell.configure(with: String(localized: "settings_cacheClear", comment: "Clear Cache"))
                cell.accessibilityIdentifier = "clearCache"
                tableViewCell = cell
                
            default:
                break
            }

        // MARK: Information
        case .about /* Information */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell3"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell") }
            switch indexPath.row {
            case 0 /* Piwigo.org website */:
                cell.configure(with: String(localized: "settings_about", comment: "About Piwigo"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "piwigoWebsite"
                tableViewCell = cell
                
            case 1 /* Rate Piwigo Mobile */:
                if let object = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") {
                    cell.configure(with: "\(String(localized: "settings_rateInAppStore", comment: "Rate Piwigo Mobile")) \(object)", detail: "")
                }
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "ratePiwigo"
                tableViewCell = cell
                
            case 2 /* Translate Piwigo Mobile */:
                cell.configure(with: String(localized: "settings_translateWithCrowdin", comment: "Translate Piwigo Mobile"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                tableViewCell = cell
                
            case 3 /* Release Notes */:
                cell.configure(with: String(localized: "settings_releaseNotes", comment: "Release Notes"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "releaseNotes"
                tableViewCell = cell
                
            case 4 /* Acknowledgements */:
                cell.configure(with: String(localized: "settings_acknowledgements", comment: "Acknowledgements"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "acknowledgements"
                tableViewCell = cell
                
            case 5 /* Privacy Policy */:
                cell.configure(with: String(localized: "settings_privacy", comment: "Privacy Policy"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "privacyPolicy"
                tableViewCell = cell
                
            default:
                break
            }

        // MARK: Troubleshoot
        case .troubleshoot /* Troubleshoot */:
            let cellIdentifier: String = contentSizeCategory < .accessibilityMedium
                ? "LabelTableViewCell"
                : "LabelTableViewCell3"
            guard let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as? LabelTableViewCell
            else { preconditionFailure("Could not load LabelTableViewCell") }
            switch indexPath.row {
            case 0 /* Logs */:
                cell.configure(with: String(localized: "settings_logs", comment: "Logs"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "errorLogs"
                tableViewCell = cell
                
            case 1 /* Documentation */:
                cell.configure(with: String(localized: "settings_supportDocumentation", comment: "Documentation"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "documentation"
                tableViewCell = cell
                
            case 2 /* Support Forum */:
                cell.configure(with: String(localized: "settings_supportForum", comment: "Support Forum"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                cell.accessibilityIdentifier = "supportForum"
                tableViewCell = cell
                
            case 3 /* Contact Support */:
                cell.configure(with: String(localized: "settings_contact", comment: "Contact Support"), detail: "")
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
                if !MFMailComposeViewController.canSendMail() {
                    cell.titleLabel.textColor = PwgColor.rightLabel
                }
                cell.accessibilityIdentifier = "mailContact"
                tableViewCell = cell
                
            default:
                break
            }
            
        default:
            break
        }

        tableViewCell.isAccessibilityElement = true
        return tableViewCell
    }
}
