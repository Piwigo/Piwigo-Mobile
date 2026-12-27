//
//  AlbumRenaming.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 18/07/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import CoreData
import Foundation
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit

// MARK: - Rename Album, Update Description
final class AlbumRenaming: NSObject
{
    // Initialisation
    init(album: Album, topViewController: UIViewController) {
        self.album = album
        self.topViewController = topViewController
    }
    
    var album: Album
    lazy var userData: UserProperties = {
        guard let user = album.user?.getProperties()
        else { preconditionFailure("Album has no User instance") }
        return user
    }()
    var topViewController: UIViewController
    
    private var renameAlert: UIAlertController?
    private var renameAction: UIAlertAction?
    /// Description initially presented by the text field, to which the edited one is compared
    private var originalDescription = ""
    private enum textFieldTag: Int {
        case albumName = 1000, albumDescription
    }

    // MARK: - Core Data Objects
    @MainActor
    lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext

    
    // MARK: - Rename Album
    /// The description stored by the server when it is known (since Piwigo 16), as the one rendered
    /// for the user may be limited to one language: saving it would erase the other languages.
    @MainActor
    private var descriptionToEdit: String {
        return album.commentRaw.isEmpty ? album.commentStr : album.commentRaw
    }
    
    @MainActor
    func displayAlert(completion: @escaping (Bool) -> Void)
    {
        renameAlert = UIAlertController(
            title: String(localized: "renameCategory_title", comment: "Rename Album"),
            message: "\(String(localized: "renameCategory_message", comment: "Enter a new name for this album")) (\(album.name)):",
            preferredStyle: .alert)

        renameAlert?.addTextField(configurationHandler: { [self] textField in
            textField.placeholder = String(localized: "createNewAlbum_placeholder", comment: "Album Name")
            textField.text = album.name
            textField.clearButtonMode = .always
            textField.keyboardType = .default
            textField.keyboardAppearance = UIVars.shared.isDarkPaletteActive ? .dark : .default
            textField.autocapitalizationType = .sentences
            textField.autocorrectionType = .yes
            textField.returnKeyType = .continue
            textField.delegate = self
            textField.tag = textFieldTag.albumName.rawValue
        })

        renameAlert?.addTextField(configurationHandler: { [self] textField in
            textField.placeholder = String(localized: "createNewAlbumDescription_placeholder", comment: "Description")
            let attributedStr = NSMutableAttributedString(attributedString: descriptionToEdit.attributedPlain)
            let wholeRange = NSRange(location: 0, length: attributedStr.string.count)
            let style = NSMutableParagraphStyle()
            style.alignment = NSTextAlignment.left
            let attributes = [
                NSAttributedString.Key.foregroundColor: PwgColor.text,
                NSAttributedString.Key.font: renameAlert?.textFields?.first?.font ?? UIFont.systemFont(ofSize: 13),
                NSAttributedString.Key.paragraphStyle: style
            ]
            attributedStr.addAttributes(attributes, range: wholeRange)
            textField.attributedText = attributedStr
            originalDescription = textField.text ?? ""
            textField.clearButtonMode = .always
            textField.keyboardType = .default
            textField.keyboardAppearance = UIVars.shared.isDarkPaletteActive ? .dark : .default
            textField.autocapitalizationType = .sentences
            textField.autocorrectionType = .yes
            textField.returnKeyType = .continue
            textField.delegate = self
            textField.tag = textFieldTag.albumDescription.rawValue
        })

        let cancelAction = UIAlertAction(title: Localized.cancel,
                                         style: .cancel, handler: { action in
            // Hide swipe buttons
            completion(true)
        })

        renameAction = UIAlertAction(
            title: String(localized: "renameCategory_button", comment: "Rename"),
            style: .default, handler: { [self] action in
                // Rename album if possible
                if (self.renameAlert?.textFields?.first?.text?.count ?? 0) > 0 {
                    renameAlbum(withName: self.renameAlert?.textFields?.first?.text,
                                comment: self.renameAlert?.textFields?.last?.text,
                                completion: completion)
                }
            })

        renameAlert?.addAction(cancelAction)
        if let renameAction = renameAction {
            renameAlert?.addAction(renameAction)
        }
        renameAlert?.view.tintColor = PwgColor.tintColor
        renameAlert?.overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
        if let alert = renameAlert {
            topViewController.present(alert, animated: true) { [self] in
                // Bugfix: iOS9 - Tint not fully Applied without Reapplying
                renameAlert?.view.tintColor = PwgColor.tintColor
            }
        }
    }
    
    @MainActor
    private func renameAlbum(withName albumName: String?, comment albumComment: String?,
                             completion: @escaping (Bool) -> Void) {
        guard let albumName = albumName,
              let albumComment = albumComment else { return }

        // Only send what changed: the name and the description presented by the app are rendered
        // for the user, sending them back unchanged would erase the other languages.
        let newName = albumName == album.name ? nil : albumName
        let newComment = albumComment == originalDescription ? nil : albumComment
        if newName == nil, newComment == nil {
            completion(true)
            return
        }
        let albumID = album.pwgID

        // Display HUD during the update
        topViewController.showHUD(withTitle: String(localized: "renameCategoryHUD_label", comment: "Renaming Album…"))

        // Rename album, modify comment
        Task {
            do throws(PwgKitError) {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                
                // Update album data
                try await JSONManager.shared.setInfos(albumID, withName: newName, description: newComment)
                
                // Get the new name and description rendered by the server
                /// The album is updated at this stage: a failure is ignored and the name and description
                /// are presented as typed until the next update of the cache.
                var renderedAlbum: CategoryGetInfo?
                if ServerVars.shared.pwgVersion.compare("16.0.0", options: .numeric) != .orderedAscending {
                    renderedAlbum = try? await JSONManager.shared.getAlbums(inParentWithId: albumID, recursively: false,
                                                                            thumbnailSize: .thumb)
                        .first(where: { $0.id == albumID })
                }
                
                // Update cache and UI
                await MainActor.run { [self, renderedAlbum] in
                    // Hide swipe buttons
                    completion(true)

                    // Update album in cache and cell
                    if let newName {
                        album.name = renderedAlbum?.name?.utf8mb4Encoded ?? newName
                    }
                    if let newComment {
                        let commentStr = renderedAlbum?.comment?.utf8mb4Encoded ?? newComment
                        album.commentStr = commentStr
                        album.commentRaw = newComment
                        album.comment = commentStr.attributedPlain
                        album.commentHTML = commentStr.attributedHTML
                    }
                    mainContext.saveIfNeeded()

                    // Hide HUD
                    self.topViewController.updateHUDwithSuccess() {
                        self.topViewController.hideHUD(afterDelay: pwgDelayHUD) {
                            // Update albumData !!!
                        }
                    }
                }
            }
            catch {
                await MainActor.run { [self] in
                    self.renameCategoryError(error, completion: completion)
                }
            }
        }
    }
    
    @MainActor
    private func renameCategoryError(_ error: PwgKitError, completion: @escaping (Bool) -> Void) {
        // Session logout required?
        if error.requiresLogout {
            ClearCache.closeSessionWithPwgError(from: self.topViewController, error: error)
            return
        }

        // Report error
        let title = String(localized: "renameCategoyError_title", comment: "Rename Fail")
        let message = String(localized: "renameCategoyError_message", comment: "Failed to rename your album")
        self.topViewController.hideHUD() { [self] in
            self.topViewController.dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) {
                completion(true)
            }
        }
    }
}


// MARK: - UITextField Delegate Methods
extension AlbumRenaming: UITextFieldDelegate
{
    private func shouldEnableActionWith(newName: String?, newDescription: String?) -> Bool {
        // Renaming the album is not possible with a nil or an empty string.
        guard let newAlbumName = newName, newAlbumName.isEmpty == false
        else { return false }
        
        // Compare with the old album name
        if newAlbumName != album.name {
            return true
        }
        
        // Changing the album description is not possible with a nil.
        guard let newAlbumDesc = newDescription
        else { return false }
        
        // Compare the old and new album descriptions
        return (originalDescription != newAlbumDesc)
    }

    func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool {
        switch textFieldTag(rawValue: textField.tag) {
        case .albumName, .albumDescription:
            // Check both text fields
            let newName = renameAlert?.textFields?.first?.text
            let newDescription = renameAlert?.textFields?.last?.text
            renameAction?.isEnabled = shouldEnableActionWith(newName: newName,
                                                             newDescription: newDescription)
        case .none:
            renameAction?.isEnabled = false
        }
        return true
    }
    
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool {
        switch textFieldTag(rawValue: textField.tag) {
        case .albumName:
            // Check both text fields
            let newName = (textField.text as NSString?)?.replacingCharacters(in: range, with: string)
            let newDescription = renameAlert?.textFields?.last?.text
            renameAction?.isEnabled = shouldEnableActionWith(newName: newName,
                                                             newDescription: newDescription)
        case .albumDescription:
            // Check both text fields
            let newName = renameAlert?.textFields?.first?.text
            let newDescription = (textField.text as NSString?)?.replacingCharacters(in: range, with: string)
            renameAction?.isEnabled = shouldEnableActionWith(newName: newName,
                                                             newDescription: newDescription)
        case .none:
            renameAction?.isEnabled = false
        }
        return true
    }
    
    func textFieldShouldClear(_ textField: UITextField) -> Bool {
        switch textFieldTag(rawValue: textField.tag) {
        case .albumName:
            // The album cannot be renamed with an empty string.
            renameAction?.isEnabled = false
        case .albumDescription:
            // The album cannot be renamed with an empty string or the same name.
            // Check both text fields
            let newName = renameAlert?.textFields?.first?.text
            renameAction?.isEnabled = shouldEnableActionWith(newName: newName,
                                                             newDescription: "")
        case .none:
            renameAction?.isEnabled = false
        }
        return true
    }
    
    func textFieldShouldEndEditing(_ textField: UITextField) -> Bool {
        return true
    }
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        return true
    }
}
