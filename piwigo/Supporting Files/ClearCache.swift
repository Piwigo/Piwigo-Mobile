//
//  ClearCache.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 15/02/2020.
//  © 2020—2027 Pigolabs
//

import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUploadKit

final class ClearCache
{    
    @MainActor
    static func closeSessionWithPwgError(from viewController: UIViewController, error: PwgKitError) {
        var title = "", message = ""
        switch error {
        case .incompatiblePwgVersion:
            title = String(localized: "serverVersionNotCompatible_title", comment: "Server Incompatible")
            message = String.localizedStringWithFormat(PwgKitError.incompatiblePwgVersion.localizedDescription, ServerVars.shared.pwgVersion, pwgMinVersion)
        default:
            title = String(localized: "internetErrorGeneral_title", comment: "Connection Error")
        }
        if message.isEmpty {
            viewController.dismissPiwigoError(withTitle: title, message: error.localizedDescription) {
                closeSession()
            }
        } else {
            viewController.dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) {
                closeSession()
            }
        }
    }
    
    /// The credentials are only forgotten on demand because the session is also closed after an error.
    static func closeSession(forgettingCredentials: Bool = false) {
        // Cancel tasks
        cancelTasks {
            // Forget credentials, now that no task needs them
            let status = forgettingCredentials ? KeychainUtilities.forgetCredentialsOfCurrentAccount() : errSecSuccess
            
            // Back to default album settings
            AlbumVars.shared.defaultCategory = 0
            CacheVars.shared.recentCategories = "0"
            CacheVars.shared.shouldFetchImageDetails = true
            AlbumVars.shared.isFetchingAlbumData = Set<Int32>()
            AlbumVars.shared.canShareAlbums = nil
            AlbumVars.shared.shareVisits = [:]
            
            // Back to default server properties
            ServerVars.shared.usesCommunityPluginV29 = false
            ServerVars.shared.usesSetCategory = false
            ServerVars.shared.usesShareAlbum = false
            ServerVars.shared.usesImageRotate = false
            ServerVars.shared.maxNberOfImagesPerRequest = 500
            ServerVars.shared.userCanRate = false
            ServerVars.shared.rateItems = []
            NetworkVars.shared.usesAPIkeys = false
            
            // Disable Auto-Uploading and clear settings
            UploadVars.shared.isAutoUploadActive = false
            UploadVars.shared.autoUploadCategoryId = Int32.min
            UploadVars.shared.autoUploadAlbumId = ""
            UploadVars.shared.autoUploadTagIds = ""
            UploadVars.shared.autoUploadComments = ""
            
            // Display login view
            DispatchQueue.main.async {
                // Forget the rates given by the user
                ImageVars.shared.ratings = [:]
                
                // Get all scenes
                var connectedScenes = UIApplication.shared.connectedScenes
                
                // Disconnect inactive scenes
                let scenesInBackground = connectedScenes
                    .filter({[.background, .unattached, .foregroundInactive].contains($0.activationState)})
                for scene in scenesInBackground {
                    UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
                    connectedScenes.remove(scene)
                }
                
                // Clear external displays
                var externalScenes = [UIScene]()
                if #available(iOS 16.0, *) {
                    externalScenes = connectedScenes.filter({$0.session.role == .windowExternalDisplayNonInteractive})
                } else {
                    // Fallback to previous versions
                    externalScenes = connectedScenes.filter({$0.session.role == .windowExternalDisplay})
                }
                externalScenes.forEach { scene in
                    if let scene = scene as? UIWindowScene,
                       let imageVC = scene.rootViewController() as? ExternalDisplayViewController {
                        imageVC.imageData = nil
                        imageVC.imageView.image = nil
                        imageVC.video = nil
                    }
                }
                
                // Any scene displaying settings (user pressed logout)?
                let settingsScene = connectedScenes.first { scene in
                    if let window = (scene.delegate as? SceneDelegate)?.window,
                       let topMostVC = window.windowScene?.topMostViewController(),
                       topMostVC is SettingsViewController {
                        return true
                    }
                    return false
                }
                
                // Remove scenes except one
                if settingsScene == nil {
                    while connectedScenes.count > 1 {
                        if let scene = connectedScenes.first {
                            UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
                            connectedScenes.removeFirst()
                        }
                    }
                } else {
                    connectedScenes.forEach { scene in
                        if scene !== settingsScene  {
                            UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
                            connectedScenes.remove(scene)
                        }
                    }
                }
                
                // Dismiss current view and present login view in the remaining scene
                if let window = (connectedScenes.first?.delegate as? SceneDelegate)?.window,
                   let topMostVC = window.windowScene?.topMostViewController() {
                    topMostVC.dismiss(animated: true) {
                        let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate
                        appDelegate?.loadLoginView(in: window)
                        
                        // Inform the user if the password is still in the Keychain
                        if status != errSecSuccess {
                            let title = String(localized: "logoutFail_password", comment: "The password could not be deleted.")
                            let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
                            appDelegate?.loginVC.dismissPiwigoError(withTitle: title, message: message) { }
                        }
                    }
                }
            }
        }
    }

    /// Clears the data of the current server, for all its accounts, and the upload requests of the current account.
    /// Locations, i.e. the names of places shared by all servers, are only cleared with the whole cache.
    static func clearData(includingLocations: Bool = false, completion: @escaping @Sendable () -> Void) {
        // Cancel tasks
        cancelTasks {
            // Erase data
            UploadProvider().clearAll()
            if includingLocations {
                LocationProvider.shared.clearAll()
            }
            TagProvider().clearAll()
            ImageProvider().clearAll()
            AlbumProvider().clearAll(ofAllAccounts: true)
            
            // Clean directories (if anything left)
            cleanDirectories {
                // Job done
                completion()
            }
        }
    }

    static func clearUploads(completion: @escaping @Sendable () -> Void) {
        // Cancel tasks
        cancelTasks {
            // Erase Upload database
            UploadProvider().clearAll()
            
            // Clean directories (if anything left)
            cleanDirectories {
                // Job done
                completion()
            }
        }
    }
    
    /// Cancels the uploads of the current account, whose requests are about to be cleared, and the other tasks.
    /// The uploads of the other accounts keep their requests, so their tasks are left running.
    static func cancelTasks(completion: @escaping @Sendable () -> Void) {
        Task(priority: .utility) { @UploadManagerActor in
            UploadVars.shared.isPaused = true
            /// Completed requests are neither queued nor transferred: only pending ones are cancelled
            let uploadIDs = UploadProvider().getIDsOfPendingUploads(
                inContext: DataController.shared.newTaskContext(autoMergingChanges: false)).0
            await UploadManagerActor.shared.removeUploads(withIDs: uploadIDs)
            
            // Cancel the upload tasks of these requests, which carry their identifier, then other tasks
            let uploadURIs = Set(uploadIDs.map { $0.uriRepresentation().absoluteString })
            let allUploadTasks = await UploadSessionManager.shared.allTasks()
            allUploadTasks.filter { task in
                guard let uploadURI = task.originalRequest?.value(forHTTPHeaderField: pwgHTTPuploadID) else { return false }
                return uploadURIs.contains(uploadURI)
            }.forEach { $0.cancel() }

            // Cancel other tasks
            let allDataTasks = await dataSession.allTasks
            allDataTasks.forEach({$0.cancel()})
            
            // Job done
            completion()
        }
    }
    
    static func cleanDirectories(completion: @escaping @Sendable () -> Void) {
        // Clean up Uploads directory (if any left), keeping the files of the uploads of other accounts
        Task { @UploadManagerActor in
            UploadManager.shared.deleteFilesOfNoUploadRequest()

            // Update badge and upload queue button now that the upload requests are deleted
            UploadManager.shared.updateNberOfUploadsToComplete()
            
            // Performs next tasks after emptying the Uploads directory
            completion()
        }
        
        // Clean up /tmp directory in the background in parallel
        DispatchQueue.main.async {
            let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate
            appDelegate?.cleanUpTemporaryDirectory(immediately: true)
        }
    }
}
