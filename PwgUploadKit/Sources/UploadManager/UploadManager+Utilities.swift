//
//  UploadUtilities.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 19/06/2021.
//  Copyright © 2021 Piwigo.org. All rights reserved.
//

import CoreData
import Foundation
import MobileCoreServices
import Photos
import PwgKit
import PwgAPIKit
import PwgCacheKit

@UploadManagerActor
extension UploadManager {
    
    // MARK: - Upload File Utilities
    // Returns the URL of final upload file to be stored into Piwigo/Uploads directory
    // and delete existing file if demanded (case of a failed previous attempt)
    // ******************************************************************************************************
    // * declared "nonisolated" because the compiler returns:
    // * Pattern that the region based isolation checker does not understand how to check. Please file a bug
    // ******************************************************************************************************
    /// NB: The file name is derived from the file key, not from the localIdentifier, so that both
    /// halves of a Live Photo — which share the same identifier — get their own files.
    nonisolated func getUploadFileURL(for uploadData: UploadProperties, withSuffix suffix: String = "",
                                      deleted deleteIt: Bool = false) -> URL {
        // File name of image data to be stored into Piwigo/Uploads directory
        var fileName = ""
        if #available(iOS 16.0, *) {
            fileName = uploadData.fileKey.replacing("/", with: "-")
        } else {
            // Fallback on earlier versions
            fileName = uploadData.fileKey.replacingOccurrences(of: "/", with: "-")
        }
        if fileName.isEmpty {
            fileName = "file-".appending(String(Int64(uploadData.creationDate)))
        }
        fileName.append(suffix)
        let fileURL = DataDirectories.appUploadsDirectory.appendingPathComponent(fileName)
        
        // Should we delete it?
        if deleteIt {
            // Deletes temporary image file if it exists (incomplete previous attempt?)
            try? FileManager.default.removeItem(at: fileURL)
        }
        
        return fileURL
    }
    
    /// - Delete the files which belong to no upload request
    /// The Uploads directory is shared by all servers and accounts: once the upload requests of the current
    /// account are cleared or completed, only the files which belong to no remaining request, of any account,
    /// are deleted, so that the uploads of the other accounts keep their files.
    public func deleteFilesOfNoUploadRequest() {
        let prefixes = UploadProvider().getFilePrefixes(ofAllAccounts: true,
                                                        inContext: DataController.shared.newTaskContext(autoMergingChanges: false))
        let fileManager = FileManager.default
        do {
            let files = try fileManager.contentsOfDirectory(at: DataDirectories.appUploadsDirectory, includingPropertiesForKeys: nil,
                                                            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
            for file in files {
                let fileName = file.lastPathComponent
                guard prefixes.contains(where: { fileName.hasPrefix($0) }) == false else { continue }
                try fileManager.removeItem(at: file)
            }
        } catch {
            UploadManager.logger.notice("Could not clean the Uploads folder: \(error)")
        }
    }

    /// - Delete Upload files w/ or w/o prefix
    /// The excluded prefix protects the files of the video half of a Live Photo, whose names
    /// start with those of the photo half followed by kLivePhotoMovieSuffix.
    public func deleteFilesInUploadsDirectory(withPrefix prefix: String = "",
                                              excludingPrefix excluded: String = "") {
        let fileManager = FileManager.default
        do {
            // Get list of files
            let uploadsDirectory = DataDirectories.appUploadsDirectory
            var filesToDelete = try fileManager.contentsOfDirectory(at: uploadsDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
            if prefix.isEmpty == false {
                // Will delete files with given prefix only
                filesToDelete.removeAll(where: { !$0.lastPathComponent.hasPrefix(prefix) })
            }
            if excluded.isEmpty == false {
                // Will spare the files of the sibling upload request
                filesToDelete.removeAll(where: { $0.lastPathComponent.hasPrefix(excluded) })
            }
            
            // Delete files
            for file in filesToDelete {
                try fileManager.removeItem(at: file)
            }
            
            // Release memory
            filesToDelete.removeAll()
            
            // For debugging
            //            let leftFiles = try fileManager.contentsOfDirectory(at: uploadsDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
            //            debugPrint("\(dbg()) Remaining files in cache: \(leftFiles)")
        } catch {
            UploadManager.logger.notice("Could not clear the Uploads folder: \(error)")
        }
    }
    
    
    // MARK: - Piwigo Session Management
    /// Re-login if the session was closed.
    ///
    /// Concurrent calls are joined instead of being performed in parallel, see PwgSessionChecker.
    /// The upload manager checks the session before every transfer, before emptying the lounge
    /// and before moderating images, and the album refresh task does the same, so several checks
    /// can easily be requested at the same moment — as when a scene becomes active and resumes
    /// the pending upload requests.
    public func checkSession(ofUser userData: inout UserProperties) async throws(PwgKitError) {
        // Perform the check, or join the one which is already running
        let userURIstr = userData.URIstr
        try await PwgSessionChecker.shared.check {
            do throws(PwgKitError) {
                try await UploadManager.performSessionCheck(ofUserWithURIstr: userURIstr)
                return .success(())
            }
            catch {
                return .failure(error)
            }
        }
        
        // Adopt the user properties stored by the check
        /// The check may have been performed by another caller, i.e. with its own copy of the
        /// properties, so the ones of this caller are refreshed. A new context is used because
        /// it fetches from the store, while an existing one may still serve the values it
        /// cached before the check stored the login data.
        let readContext = DataController.shared.newTaskContext()
        if let checkedData = try? UserProvider().getPropertiesOfUser(withURIstr: userURIstr,
                                                                     inContext: readContext) {
            userData = checkedData
        }
    }
    
    /// Not isolated to the UploadManager actor: the check is joined by callers of any priority,
    /// e.g. the album view on the main thread, and a joining caller escalates the priority of
    /// the check. Were the check isolated to the actor, it would also escalate the job the actor
    /// is running at that moment, e.g. a utility Core Data fetch which then waits on another
    /// utility thread, i.e. a priority inversion.
    nonisolated fileprivate static func performSessionCheck(ofUserWithURIstr userURIstr: String) async throws(PwgKitError) {
        // Retrieve the properties of the user owning the upload requests
        let bckgContext = DataController.shared.newTaskContext()
        var userData = try UserProvider().getPropertiesOfUser(withURIstr: userURIstr, inContext: bckgContext)
        
        // Check if the session is still active and re-login every 60 seconds or more
        let secondsSinceLastCheck = Date.timeIntervalSinceReferenceDate - userData.lastUsed
        if ServerVars.shared.hasNetworkConnectionChanged == false,
           secondsSinceLastCheck < 60 {
            return
        }
        
        // Determine if the session is still active
        ServerVars.shared.hasNetworkConnectionChanged = false
        #if DEBUG
        debugPrint("Session: starting checking… \(ServerVars.shared.isConnectedToWiFi ? "WiFi" : "Cellular")")
        #endif
        let oldToken = ServerVars.shared.pwgToken
        var sessionData = userData
        try await JSONManager.shared.sessionGetStatus(&sessionData)
#if DEBUG
        debugPrint("Session: \"\(ServerVars.shared.username)\" vs \"\(sessionData.username)\", \"\(oldToken)\" vs \"\(ServerVars.shared.pwgToken)\"")
#endif
        if sessionData.username != ServerVars.shared.username || oldToken.isEmpty || ServerVars.shared.pwgToken != oldToken {
            // Collect list of methods supplied by Piwigo server
            // => Determine if Community extension 2.9a or later is installed and active
            try await JSONManager.shared.getMethods()
            
            // Perform login
            let username = ServerVars.shared.login
            let password = KeychainUtilities.password(forService: ServerVars.shared.serverPath, account: username)
            try await JSONManager.shared.sessionLogin(withUsername: username, password: password)
#if DEBUG
            debugPrint("Session: logged as \(ServerVars.shared.login)")
#endif
            // Check Piwigo version, get token, available sizes, etc.
            if ServerVars.shared.usesCommunityPluginV29 {
                try await JSONManager.shared.communityGetStatus(&userData)
            }
            else {
                userData.createAlbumRights = nil
            }
            try await getPiwigoStatusForUser(&userData)
        }
        
        // Remember the date of this check
        /// Stored whichever branch was taken above: a session which the server confirmed
        /// is as good a reason to skip the next check as one which had to be re-opened.
        /// Storing it only after a re-login left 'lastUsed' in the past for ever, so that
        /// the 60 seconds short-circuit never fired and every caller queried the server.
        userData.lastUsed = Date.timeIntervalSinceReferenceDate
        try UserProvider().updateUser(withProperties: userData, inContext: bckgContext)
    }
            
    nonisolated fileprivate static func getPiwigoStatusForUser(_ userData: inout UserProperties) async throws(PwgKitError)
    {
        // Retrieve the username
        try await JSONManager.shared.sessionGetStatus(&userData)
                
        // Are cached data associated to an API public key?
        // (pursue logging in without waiting for the fix to complete)
        if ServerVars.shared.fixUserIsAPIKeyV412 {
            let userURIstr = userData.URIstr
            DispatchQueue.global(qos: .background).async {
                // Retrieve background context
                let bckgContext = DataController.shared.newTaskContext()
                
                // Attribute upload requests to appropriate user if necessary
                #if DEBUG
                debugPrint("Session: attributing API Key upload requests to user…")
                #endif
                UploadProvider().attributeAPIKeyUploadRequests(toUserWithID: userURIstr,
                                                               inContext: bckgContext)
                
                // Delete API Key user (and albums in cascade)
                #if DEBUG
                debugPrint("Session: deleting API Key user…")
                #endif
                UserProvider().deleteUser(withUsername: ServerVars.shared.login,
                                          inContext: bckgContext)
                
                // Job completed
                #if DEBUG
                debugPrint("Session: API Key user deleted")
                #endif
                ServerVars.shared.fixUserIsAPIKeyV412 = false
                
                // Try to resume upload requests if the low power mode is not enabled
                let name = Notification.Name.NSProcessInfoPowerStateDidChange
                NotificationCenter.default.post(name: name, object: nil)
            }
        }
    }
}
