//
//  UploadVars.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 25/06/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import Foundation
import PwgKit

// MARK: - File Extension Case
// The raw value is stored in the Core Data persistent store.
// A zero value is adopted in the persistent store when the case should not be changed.
public enum FileExtCase: Int16, Sendable {
    case keep = -1
    case lowercase
    case uppercase
}


// MARK: - Live Photos
// Which halves of a Live Photo the user wants to upload.
// The raw value is stored in the user defaults, not in the persistent store.
public enum pwgUploadLivePhotoAs: Int16, CaseIterable, Sendable {
    case photo = 0
    case movie
    case both
}

// Which half of the asset an upload request carries.
// The raw value is stored in the Core Data persistent store.
// A Live Photo uploaded as both halves produces two requests sharing the same localIdentifier.
public enum pwgUploadAssetPart: Int16, CaseIterable, Sendable {
    case original = 0       // the asset itself: photo, video, PDF… i.e. almost every request
    case pairedVideo        // the video half of a Live Photo
}

extension pwgUploadAssetPart {
    // Distinguishes the upload files of both halves of a same asset
    public var fileKeySuffix: String {
        switch self {
        case .original:     return ""
        case .pairedVideo:  return kLivePhotoMovieSuffix
        }
    }
}


// MARK: - Upload Task Type
public enum UploadTaskType: String, Sendable {      // Task launched by:
    case foreground                                 // - processNextUpload()
    case bckgProcessingTask                         // - the pwgBackgroundUploadTask
    case bckgContinuedProcessingTask                // - the pwgBackgroundContinuedUploadTask
}

public extension UploadTaskType {
    var isForeground: Bool {
        self == .foreground
    }
    
    var isBackground: Bool {
        self == .bckgProcessingTask || self == .bckgContinuedProcessingTask
    }
    
    var isBackgroundAndActive: Bool {
        (self == .bckgProcessingTask && UploadVars.shared.isProcessingTaskActive) ||
        (self == .bckgContinuedProcessingTask && UploadVars.shared.isContinuedProcessingTaskActive)
    }
    
    var isBackgroundAndInactive: Bool {
        (self == .bckgProcessingTask && !UploadVars.shared.isProcessingTaskActive) ||
        (self == .bckgContinuedProcessingTask && !UploadVars.shared.isContinuedProcessingTaskActive)
    }
}


// MARK: - Upload Related Variables
// Mark UploadVars as Sendable since Apple documents UserDefaults as thread-safe
// and pwgImageSort is Sendable
public class UploadVars: NSObject, @unchecked Sendable {
    
    // Singleton
    public static let shared = UploadVars()
    
    // Constants
    public let maxNberOfUploadsPerBckgTask = 100                // i.e. up to 100 requests per bckg task
    public var isPaused = false                                 // Flag used to pause uploads when
                                                                // - sorting local device images
                                                                // - modifying auto-upload settings
                                                                // - cancelling upload tasks
                                                                // - before a CoreData migration
                                                                // - the app is about to become inactive before iOS 26
    
    // Remove deprecated stored objects if needed
    override init() {
        // Deprecated data?
        //        if let _ = UserDefaults.standard.object(forKey: "test") {
        //            UserDefaults.standard.removeObject(forKey: "test")
        //        }
        if let _ = UserDefaults.dataSuite.object(forKey: "photoResize") {
            UserDefaults.dataSuite.removeObject(forKey: "photoResize")
        }
        if let localImagesSort = UserDefaults.dataSuite.object(forKey: "localImagesSort") {
            UserDefaults.dataSuite.removeObject(forKey: "localImagesSort")
            UserDefaults.dataSuite.set(localImagesSort, forKey: "localImagesSortRaw")
        }
        if let defaultPrefix = UserDefaults.dataSuite.object(forKey: "defaultPrefix") as? String {
            UserDefaults.dataSuite.removeObject(forKey: "defaultPrefix")
            // Add prefix to action list if not empty and enabled (as from v3.4)
            if let prefixFileNameBeforeUpload = UserDefaults.dataSuite.object(forKey: "prefixFileNameBeforeUpload") as? Bool,
               prefixFileNameBeforeUpload, defaultPrefix.isEmpty == false,
               let encodedPrefix = defaultPrefix.base64Encoded {
                let encodedAction = "\(RenameAction.ActionType.addText.rawValue):\(encodedPrefix)"
                UserDefaults.dataSuite.set(encodedAction + ",", forKey: "prefixFileNameActionList")
            }
        }
        if let maxNberOfUploadTransfers = UserDefaults.dataSuite.object(forKey: "maxNberOfUploadTransfers") as? Int16 {
            UserDefaults.dataSuite.removeObject(forKey: "maxNberOfUploadTransfers")
            UserDefaults.dataSuite.set(maxNberOfUploadTransfers, forKey: "maxConnectionsPerHost")
        }
    }
    
    // MARK: - Vars in UserDefaults / Standard
    // Upload variables stored in UserDefaults / Standard
    @UserDefault("nberOfPendingUploadRequests", defaultValue: 0)
    public var nberOfUploadsToComplete: Int
    
    
    // MARK: - Vars in UserDefaults / App Group
    // Upload variables stored in UserDefaults / App Group
    /// - How the images of the Photo Library are grouped in the picker: 0 by month, 1 by week, 2 by day, 3 not grouped
    ///   (`SectionType` of the picker), as chosen by the user last time
    @UserDefault("localImagesGroupingRaw", defaultValue: 3, userDefaults: UserDefaults.dataSuite)
    public var localImagesGroupingRaw: Int16
    
    /// - Images of the clipboard which were uploaded: "server path|username|MD5 checksum of the data of the
    ///   pasteboard" → identifier of the upload request. The checksum of the uploaded file cannot tell it: it changes as soon as the image
    ///   is modified for the upload (resized, compressed, GPS data removed).
    @UserDefault("uploadedPasteboardImages", defaultValue: [String: String](), userDefaults: UserDefaults.dataSuite)
    public var uploadedPasteboardImages: [String: String]
    
    /// - Default image sort option
    @UserDefault("localImagesSortRaw", defaultValue: pwgImageSort.dateCreatedDescending.rawValue, userDefaults: UserDefaults.dataSuite)
    private var localImagesSortRaw: Int16
    public var localImagesSort: pwgImageSort {
        get { return pwgImageSort(rawValue: localImagesSortRaw) ?? .dateCreatedDescending }
        set(value) {
            if pwgImageSort.allCases.contains(value) {
                localImagesSortRaw = value.rawValue
            }
        }
    }
    
    /// - Default author name
    @UserDefault("defaultAuthor", defaultValue: "", userDefaults: UserDefaults.dataSuite)
    public var defaultAuthor: String
    
    /// - Default privacy level
    @UserDefault("defaultPrivacyLevel", defaultValue: pwgPrivacy.everybody.rawValue, userDefaults: UserDefaults.dataSuite)
    public var defaultPrivacyLevel: Int16
    
    /// - Halves of a Live Photo to upload
    @UserDefault("uploadLivePhotoAs", defaultValue: pwgUploadLivePhotoAs.photo.rawValue, userDefaults: UserDefaults.dataSuite)
    public var uploadLivePhotoAsRaw: Int16
    public var uploadLivePhotoAs: pwgUploadLivePhotoAs {
        get {
            // Fall back on the photo when the server stopped accepting videos
            // after the user made their choice.
            let choice = pwgUploadLivePhotoAs(rawValue: uploadLivePhotoAsRaw) ?? .photo
            return serverAcceptsVideos ? choice : .photo
        }
        set {
            uploadLivePhotoAsRaw = newValue.rawValue
        }
    }

    /// - Whether videos can be uploaded to the Piwigo server
    /// The app converts to MP4 the videos whose format is not accepted,
    /// so MP4 support is what determines this capability.
    public var serverAcceptsVideos: Bool {
        return ServerVars.shared.serverFileTypes.contains("mp4")
    }

    /// - Strip GPS metadata before uploading
    @UserDefault("stripGPSdataOnUpload", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var stripGPSdataOnUpload: Bool
    
    /// - Resize photo before uploading
    @UserDefault("resizeImageOnUpload", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var resizeImageOnUpload: Bool
    
    /// - Max photo size to apply when downsizing
    /// - before version 2.7, we stored in 'photoResize' the fraction of the photo size to apply when resizing.
    @UserDefault("photoMaxSize", defaultValue: 0, userDefaults: UserDefaults.dataSuite)
    public var photoMaxSize: Int16
    
    /// - Max video size to apply when downsizing
    /// - before version 2.7, we stored in 'photoResize' the fraction of the photo or video size to apply when resizing.
    @UserDefault("videoMaxSize", defaultValue: 0, userDefaults: UserDefaults.dataSuite)
    public var videoMaxSize: Int16
    
    /// - Compress photo before uploading
    @UserDefault("compressImageOnUpload", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var compressImageOnUpload: Bool
    
    /// - Quality factor to adopt when compressing
    @UserDefault("photoQuality", defaultValue: 98, userDefaults: UserDefaults.dataSuite)
    public var photoQuality: Int16
    
    /// - Delete photo after upload
    @UserDefault("deleteImageAfterUpload", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var deleteImageAfterUpload: Bool
    
    /// - Latest year format chosen by the user
    @UserDefault("defaultYearFormat", defaultValue: pwgDateFormat.year(format: .yyyy).asString, userDefaults: UserDefaults.dataSuite)
    public var defaultYearFormat: String
    
    /// - Latest month format chosen by the user
    @UserDefault("defaultMonthFormat", defaultValue: pwgDateFormat.month(format: .MM).asString, userDefaults: UserDefaults.dataSuite)
    public var defaultMonthFormat: String
    
    /// - Latest day format chosen by the user
    @UserDefault("defaultDayFormat", defaultValue: pwgDateFormat.day(format: .dd).asString, userDefaults: UserDefaults.dataSuite)
    public var defaultDayFormat: String
    
    /// - Latest hour format chosen by the user
    @UserDefault("defaultHourFormat", defaultValue: pwgTimeFormat.hour(format: .HH).asString, userDefaults: UserDefaults.dataSuite)
    public var defaultHourFormat: String
    
    /// - Latest minute format chosen by the user
    @UserDefault("defaultMinuteFormat", defaultValue: pwgTimeFormat.minute(format: .mm).asString, userDefaults: UserDefaults.dataSuite)
    public var defaultMinuteFormat: String
    
    /// - Latest second format chosen by the user
    @UserDefault("defaultSecondFormat", defaultValue: pwgTimeFormat.second(format: .ss).asString, userDefaults: UserDefaults.dataSuite)
    public var defaultSecondFormat: String
    
    /// - First counter value used by each album to name uploaded files
    @UserDefault("categoryCounterInit", defaultValue: Int64(1), userDefaults: UserDefaults.dataSuite)
    public var categoryCounterInit: Int64
    
    /// - Prefix file name before upload
    @UserDefault("prefixFileNameBeforeUpload", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var prefixFileNameBeforeUpload: Bool
    
    /// - Prefix action list in user's selected order
    @UserDefault("prefixFileNameActionList", defaultValue: "", userDefaults: UserDefaults.dataSuite)
    public var prefixFileNameActionList: String
    
    /// - Replace file name before upload
    @UserDefault("replaceFileNameBeforeUpload", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var replaceFileNameBeforeUpload: Bool
    
    /// - Replace action list in user's selected order
    @UserDefault("replaceFileNameActionList", defaultValue: "", userDefaults: UserDefaults.dataSuite)
    public var replaceFileNameActionList: String
    
    /// - Suffix file name before upload
    @UserDefault("suffixFileNameBeforeUpload", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var suffixFileNameBeforeUpload: Bool
    
    /// - Suffix action list in user's selected order
    @UserDefault("suffixFileNameActionList", defaultValue: "", userDefaults: UserDefaults.dataSuite)
    public var suffixFileNameActionList: String
    
    /// - Change case of file extension or not
    @UserDefault("changeCaseOfFileExtension", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var changeCaseOfFileExtension: Bool
    
    /// - Case of the file extension
    @UserDefault("caseOfFileExtension", defaultValue: FileExtCase.keep.rawValue, userDefaults: UserDefaults.dataSuite)
    public var caseOfFileExtension: Int16
        
    /// - Only upload photos when a Wi-Fi network is available
    @UserDefault("wifiOnlyUploading", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var wifiOnlyUploading: Bool
    
    /// - Is auto-upload mode active?
    @UserDefault("isAutoUploadActive", defaultValue: false, userDefaults: UserDefaults.dataSuite)
    public var isAutoUploadActive: Bool
    
    /// - Local identifier of the Photo Library album containing photos to upload (i.e. source album)
    @UserDefault("autoUploadAlbumId", defaultValue: "", userDefaults: UserDefaults.dataSuite)
    public var autoUploadAlbumId: String
    
    /// - Category ID of the Piwigo album to upload photos into (i.e. destination album)
    @UserDefault("autoUploadCategoryId", defaultValue: Int32.zero, userDefaults: UserDefaults.dataSuite)
    public var autoUploadCategoryId: Int32
    
    /// - IDs of the tags applied to the photos to auto-upload
    @UserDefault("autoUploadTagIds", defaultValue: "", userDefaults: UserDefaults.dataSuite)
    public var autoUploadTagIds: String
    
    /// - Comments to add to the photos to auto-upload
    @UserDefault("autoUploadComments", defaultValue: "", userDefaults: UserDefaults.dataSuite)
    public var autoUploadComments: String
    
    /// - When the latest deletion of Photo Library images was accomplished
    @UserDefault("dateOfLastPhotoLibraryDeletion", defaultValue: Date.distantPast.timeIntervalSinceReferenceDate, userDefaults: UserDefaults.dataSuite)
    public var dateOfLastPhotoLibraryDeletion: TimeInterval
    
    /// - Maximum number of uploads that can be prepared in advanced
    @UserDefault("maxNberOfPreparedUploads", defaultValue: 5, userDefaults: UserDefaults.dataSuite)
    public var maxNberOfPreparedUploads: Int16
    
    /// - Maximum number of simultaneous connections per host
    @UserDefault("maxConnectionsPerHost", defaultValue: 2, userDefaults: UserDefaults.dataSuite)
    public var maxConnectionsPerHost: Int
    
    
    // MARK: - Vars in Memory
    // Variables kept in memory
    /// Remembers that upload activities were resumed at launch
    public var didResumeUploads = false
    
    /// Tells if the upload processing task is active or not
    public var isProcessingTaskActive = false
    
    /// Tells if the upload continued processing task is active or not
    public var isContinuedProcessingTaskActive = false

    /// Tells if a background task is uploading images, during which the background tasks
    /// fetching image data pause so that the network and the server serve the uploads first
    public var isUploadTaskActive: Bool {
        isProcessingTaskActive || isContinuedProcessingTaskActive
    }
    
    /// To prevent the background processing upload task from running when the app is active,
    /// stop the network monitoring when ending the background continued processing upload task,
    /// resume upload activities after the completion iof a background task.
    public var isApplicationActive: Bool = false
}
