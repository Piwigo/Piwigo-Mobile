//
//  EditImageParamsViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 26/12/2019.
//  Copyright © 2019 Piwigo.org. All rights reserved.
//
//  Converted to Swift 5.3 by Eddy Lelièvre-Berna on 31/08/2021.
//

import CoreData
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgMetadataKit
import PwgUIKit

@MainActor
@objc protocol EditImageParamsDelegate: NSObjectProtocol {
    func didDeselectImage(withID imageID: Int64)
    func didChangeImageParameters(_ imageData: Image)
    func didFinishEditingParameters()
}

final class EditImageParamsViewController: UIViewController
{
    var images = [Image]()
    weak var delegate: (any EditImageParamsDelegate)?
    
    @IBOutlet weak var editImageParamsTableView: UITableView!

    /// Edited in the metadata panel of the photo (or its card on iPad) instead of being presented:
    /// no thumbnail, no navigation bar, and the panel proposes the button saving the changes.
    var isEmbedded = false
    /// Called when the properties to update change, so that the panel enables its Save button
    var onParametersChange: (() -> Void)?
    /// Called once the changes have been saved on the server
    var onParametersSaved: (() -> Void)?
    /// Properties modified by the user and not yet saved
    var hasChanges: Bool {
        shouldUpdateTitle || shouldUpdateAuthor || shouldUpdateDateCreated
            || shouldUpdatePrivacyLevel || shouldUpdateTags || shouldUpdateLocation || shouldUpdateComment
    }
    private let kEditImageParamsViewWidth: CGFloat = 512.0
    
    /// The panel enables its Save button and the presented view its own when a property differs from the original
    private func parametersDidChange() {
        onParametersChange?()
        if isEmbedded == false {
            navigationItem.rightBarButtonItem?.isEnabled = hasChanges
        }
    }
    
    var shouldUpdateTitle = false { didSet { parametersDidChange() } }
    var commonTitle = ""
    /// The values presented when the view appeared, and whether they differed between the photos
    private(set) var originalTitle = "", titlesDiffer = false
    /// The first photo fully visible in the collection, whose title, author, description, tags and privacy level
    /// are presented as placeholders when they differ
    var shownImageID: Int64?
    
    var shouldUpdateAuthor = false { didSet { parametersDidChange() } }
    var commonAuthor = ""
    private(set) var originalAuthor = "", authorsDiffer = false
    
    var hasDatePicker = false
    var hasTimePicker = false
    var shouldUpdateDateCreated = false { didSet { parametersDidChange() } }
    var commonDateCreated = DateUtilities.unknownDate
    var oldCreationDate = Date()
    private var timeOffset = TimeInterval.zero
    
    var shouldUpdatePrivacyLevel = false { didSet { parametersDidChange() } }
    var commonPrivacyLevel = pwgPrivacy.everybody.rawValue
    /// The unknown level when the levels of the photos differ
    private(set) var originalPrivacyLevel = pwgPrivacy.everybody.rawValue
    /// The list of privacy levels, which reports whether the user tapped a level
    weak var privacyViewController: SelectPrivacyViewController?
    
    var shouldUpdateTags = false { didSet { parametersDidChange() } }
    var commonTags = Set<Tag>()
    /// The tags common to all photos when the view appeared, to which the selected tags are compared
    private(set) var originalTags = Set<Tag>()
    var addedTags = Set<Tag>()
    var removedTags = Set<Tag>()
    
    var shouldUpdateLocation = false { didSet { parametersDidChange() } }
    /// The location chosen by the user, nil if it must be removed
    var commonLocation: ImageLocation?
    /// The location presented by the table, with its address
    let locationDetails = LocationDetails()
    /// The location is presented if a photo has one or if the server can set it, i.e. since Piwigo 17
    /// It is updated before reloading the table, whose structure must not follow the updates of the cache.
    private(set) var presentsLocation = false
    /// The images whose location was not changed by the server although it returned no error
    private var idsOfUnchangedLocations = Set<Int64>()
    
    var shouldUpdateComment = false { didSet { parametersDidChange() } }
    var commonComment = ""
    private(set) var originalComment = "", commentsDiffer = false
    
    /// The sections of the table, in the order of those presenting the metadata of the file
    enum EditSection : Int, CaseIterable {
        case thumbnails
        case properties
        case location
        case dateTime
        case description
    }
    
    /// The rows of all sections. The text fields are tagged with the raw value of their row.
    enum EditRow : Int {
        case thumbnails
        case imageName, author, tags, privacy
        case map, address, noLocation
        case date, datePicker, time, timePicker
        case desc
    }
    
    // Tell which cell triggered the keyboard appearance
    var editedRow: IndexPath?
    
    
    // MARK: - Core Data Objects
    @MainActor
    lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext
    var userData: UserProperties!
    
    
    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Register cells before using them
        editImageParamsTableView?.register(UINib(nibName: "EditImageThumbTableViewCell", bundle: nil), forCellReuseIdentifier: "EditImageThumbTableViewCell")
        
        // Table view
        editImageParamsTableView?.accessibilityIdentifier = "Edit Image Properties"
        editImageParamsTableView?.rowHeight = UITableView.automaticDimension
        editImageParamsTableView?.estimatedRowHeight = TableViewUtilities.rowHeight
        
        // Title
        title = String(localized: "imageDetailsView_title", comment: "Properties")
        
        // Buttons and navigation bar, which the metadata panel does not have
        if isEmbedded == false {
            let cancel = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(cancelEdit))
            cancel.accessibilityIdentifier = "cancelEdit"
            let done = UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(doneEdit))
            done.accessibilityIdentifier = "Done"
            
            navigationController?.isNavigationBarHidden = false
            navigationItem.leftBarButtonItem = cancel
            navigationItem.rightBarButtonItem = done
            navigationController?.navigationBar.accessibilityIdentifier = "editParams"
        }
        
        // Location and its address
        locationDetails.onAddressChange = { [weak self] in self?.reloadAddressRow() }
        
        // Reset common parameters
        hasDatePicker = false
        resetCommonParameters()
        locationDetails.requestAddress()
        
        // Set colors, fonts, etc.
        applyColorPalette()
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the view
        view.backgroundColor = PwgColor.background
        
        // Navigation bar
        if isEmbedded == false {
            navigationController?.navigationBar.configAppearance(withLargeTitles: false)
        }
        
        // Table view
        editImageParamsTableView?.separatorColor = PwgColor.separator
        editImageParamsTableView?.backgroundColor = PwgColor.background
        editImageParamsTableView?.reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        
        // Register font changes
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeContentSizeCategory),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
        
        // Register keyboard appearance/disappearance
        NotificationCenter.default.addObserver(self, selector: #selector(onKeyboardWillShow(_:)),
                                               name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onKeyboardDidShow(_:)),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onKeyboardWillHide(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        // Display help view only if not already watched
        showHelpIfNeeded()
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        
        // Reload the tableview on orientation change, to match the new width of the table.
        coordinator.animate(alongsideTransition: { [self] _ in
            
            // On iPad, the form is presented in a popover view
            if isEmbedded == false, view.layoutTraitCollection.hasRegularWidthAndHeight {
                let windowBounds = view.windowBounds
                preferredContentSize = CGSize(width: pwgPadSubViewWidth,
                                              height: ceil(windowBounds.height * 2 / 3))
                let navBarHeight = navigationController?.navigationBar.bounds.size.height ?? 0.0
                editImageParamsTableView?.contentInset = UIEdgeInsets(top: CGFloat.zero, left: CGFloat.zero,
                                                                      bottom: navBarHeight, right: CGFloat.zero)
            }
            
            // Reload table view
            editImageParamsTableView?.reloadData()
        })
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // The editor of the metadata panel does not disable the buttons of the photo
        if isEmbedded { return }
        
        // The location panel may cover this view
        if presentedViewController != nil { return }
        
        // Check if the user is still editing parameters
        if (navigationController?.visibleViewController is SelectPrivacyViewController) || (navigationController?.visibleViewController is TagsViewController) {
            return
        }
        
        // Returning to image
        delegate?.didFinishEditingParameters()
    }
    
    deinit {
        #if DEBUG
        debugPrint("EditImageParamsViewController is being deinitialized.")
        #endif
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    
    
    // MARK: - Content Sizes
    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        // Apply changes
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Animated update for smoother experience
                self.editImageParamsTableView?.beginUpdates()
                self.editImageParamsTableView?.endUpdates()
                
                // Update navigation bar
                if self.isEmbedded == false {
                    self.navigationController?.navigationBar.configAppearance(withLargeTitles: true)
                }
            }
        }
    }
    
    
    // MARK: - Edit image Methods
    /// Presents the properties of other images, or those of the same images after a change made elsewhere,
    /// forgetting the changes not saved
    @MainActor
    func configure(with images: [Image]) {
        guard images.isEmpty == false else { return }
        self.images = images
        guard isViewLoaded else { return }
        view.endEditing(true)
        hasDatePicker = false
        hasTimePicker = false
        reloadCommonParameters()
    }
    
    /// Presents the properties of the photos again, forgetting the changes
    @MainActor
    private func reloadCommonParameters() {
        resetCommonParameters()
        editImageParamsTableView?.reloadData()
        locationDetails.requestAddress()
    }

    @MainActor
    private func resetCommonParameters() {
        // Common title?
        shouldUpdateTitle = false
        commonTitle = title(of: images[0])
        titlesDiffer = images.contains(where: { title(of: $0) != commonTitle })
        if titlesDiffer {
            // Images titles are different
            commonTitle = ""
        }
        originalTitle = commonTitle
        
        // Common author?
        shouldUpdateAuthor = false
        commonAuthor = author(of: images[0])
        authorsDiffer = images.contains(where: { author(of: $0) != commonAuthor })
        if authorsDiffer {
            // Images authors are different
            commonAuthor = ""
        }
        originalAuthor = commonAuthor
        
        // Common creation date is the date of the first dated photo, the reference of the time shift
        shouldUpdateDateCreated = false
        timeOffset = TimeInterval.zero
        commonDateCreated = referenceCreationDate
        oldCreationDate = commonDateCreated
        
        // Common privacy?
        shouldUpdatePrivacyLevel = false
        commonPrivacyLevel = images[0].privacyLevel
        if images.contains(where: { $0.privacyLevel != commonPrivacyLevel}) {
            // Images privacy levels are different, display no level
            commonPrivacyLevel = pwgPrivacy.unknown.rawValue
        }
        originalPrivacyLevel = commonPrivacyLevel
        
        // Common tags?
        shouldUpdateTags = false
        commonTags = images[0].tags ?? Set<Tag>()
        for index in 1..<images.count {
            // Get tags of next image
            guard let imageTags = images[index].tags else {
                // No tags —> next image
                continue
            }
            // Remove non-common tags
            commonTags.formIntersection(imageTags)
        }
        originalTags = commonTags
        addedTags = []
        removedTags = []
        
        // Location of the photo shown, or of all photos once the user has chosen one
        shouldUpdateLocation = false
        commonLocation = nil
        idsOfUnchangedLocations = []
        updateLocationOfShownImage()
        
        // Common comment?
        shouldUpdateComment = false
        commonComment = comment(of: images[0])
        commentsDiffer = images.contains(where: { comment(of: $0) != commonComment })
        if commentsDiffer {
            // Images comments are different, display no comment
            commonComment = ""
        }
        originalComment = commonComment
    }
    
    /// To be called before reloading the table
    /// - Returns: true if the address must be requested
    @discardableResult
    func updateLocationOfShownImage() -> Bool {
        presentsLocation = canEditLocation || images.contains(where: { $0.storedLocation != nil })
        guard shouldUpdateLocation == false, images.isEmpty == false else { return false }
        return locationDetails.setCoordinate(shownImage.storedLocation?.coordinate)
    }
    
    // MARK: - Title, Author and Description
    /// Since Piwigo 16, the server returns the description stored in its database in addition to the one
    /// rendered by the plugins for the current user, e.g. in a single language with Extended Description
    static var serverReturnsRawComment: Bool {
        ServerVars.shared.pwgVersion.compare("16.0.0", options: .numeric) != .orderedAscending
    }
    
    /// The description of a photo to edit, i.e. the one stored by the server when it is known:
    /// saving the rendered description would erase the other languages.
    func comment(of image: Image) -> String {
        guard Self.serverReturnsRawComment, image.commentRaw.isEmpty == false
        else { return image.commentStr }
        return image.commentRaw
    }
    
    /// The title of a photo, empty if it has none
    func title(of image: Image) -> String {
        return image.titleStr == "NSNotFound" ? "" : image.titleStr
    }
    
    /// The author of a photo, empty if it has none
    func author(of image: Image) -> String {
        return image.author == "NSNotFound" ? "" : image.author
    }
    
    /// The first photo fully visible in the collection
    var shownImage: Image {
        return images.first(where: { $0.pwgID == shownImageID }) ?? images[0]
    }
    
    /// The placeholders of the title, the author and the description: when they differ, those of the first photo fully visible
    /// in the collection, so that the user does not believe that the photos have none. This holds
    /// after deselecting all photos but one, the values having differed when the view appeared.
    var titlePlaceholder: String {
        let placeholder = String(localized: "editImageDetails_titlePlaceholder", comment: "Title placeholder")
        guard commonTitle.isEmpty, shouldUpdateTitle == false else { return placeholder }
        let title = title(of: shownImage)
        return title.isEmpty ? placeholder : title
    }
    
    var authorPlaceholder: String {
        let placeholder = String(localized: "settings_defaultAuthorPlaceholder", comment: "Author Name")
        guard commonAuthor.isEmpty, shouldUpdateAuthor == false else { return placeholder }
        let author = author(of: shownImage)
        return author.isEmpty ? placeholder : author
    }
    
    /// Without description, the text view presents no placeholder
    var descriptionPlaceholder: String {
        guard commonComment.isEmpty, shouldUpdateComment == false else { return "" }
        return comment(of: shownImage)
    }
    
    /// The tags of the row and whether they are those of the photo shown, presented as a placeholder.
    /// Until the user selects tags, those of the photo shown are presented when the photos have different tags,
    /// instead of the tags common to all photos.
    var tagsDetail: (text: String, isPlaceholder: Bool) {
        let tagIDs = { (image: Image) in Set((image.tags ?? []).map(\.pwgID)) }
        let firstTagIDs = tagIDs(images[0])
        let isPlaceholder = shouldUpdateTags == false && images.contains(where: { tagIDs($0) != firstTagIDs })
        let tags = isPlaceholder ? (shownImage.tags ?? []) : commonTags
        let names = tags.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let text = names.isEmpty ? String(localized: "none", comment: "none") : names.joined(separator: ", ")
        return (text, isPlaceholder)
    }
    
    /// The privacy level of the row and whether it is the one of the photo shown, presented as a placeholder
    /// when the photos have different levels and the user has not chosen one
    var privacyDetail: (text: String, isPlaceholder: Bool) {
        let isPlaceholder = shouldUpdatePrivacyLevel == false && commonPrivacyLevel == pwgPrivacy.unknown.rawValue
        let level = isPlaceholder ? shownImagePrivacyLevel : commonPrivacyLevel
        return ((pwgPrivacy(rawValue: level) ?? .everybody).name, isPlaceholder)
    }
    
    var shownImagePrivacyLevel: Int16 {
        return shownImage.privacyLevel
    }
    
    /// The date of the first photo having one, or the unknown date if none has one.
    /// The pickers present it, and all photos are shifted by the change made to it.
    /// Photos dated before a week after the unknown date are considered undated, see getParameters().
    var referenceCreationDate: Date {
        let image = images.first(where: { $0.dateCreated >= DateUtilities.weekAfterInterval }) ?? images[0]
        return Date(timeIntervalSinceReferenceDate: image.dateCreated)
    }
    
    /// false when no photo has a date: the chosen date is then given to all photos instead of shifting them
    var hasDatedReference: Bool {
        oldCreationDate >= DateUtilities.weekAfter
    }
    
    @MainActor
    @objc func cancelEdit() {
        // No change
        resetCommonParameters()
        
        // Return to image preview
        dismiss(animated: true)
    }
    
    @MainActor
    @objc func doneEdit() {
        // Display HUD during the update
        if images.count > 1 {
            showHUD(withTitle: String(localized: "editImageDetailsHUD_updatingPlural", comment: "Updating Photos…"),
                    inMode: .determinate)
        } else {
            showHUD(withTitle: String(localized: "editImageDetailsHUD_updatingSingle", comment: "Updating Photo…"))
        }
        
        idsOfUnchangedLocations = []
        
        // Determine common time offset to apply
        timeOffset = commonDateCreated.timeIntervalSince(oldCreationDate)
        
        // Update all images
        Task {
            do throws(PwgKitError) {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                
                // Update image properties
                self.updateImageProperties(with: self.getRequests())
            }
            catch {
                await self.hideHUD()
                self.showUpdatePropertiesError(error, remainingRequests: [])
            }
        }
    }
    
    @MainActor
    func didSaveParameters() {
        // The metadata panel presents the saved properties
        if isEmbedded {
            view.endEditing(true)
            hasDatePicker = false
            hasTimePicker = false
            reloadCommonParameters()
            onParametersSaved?()
            return
        }
        // Return to image preview or album view
        self.dismiss(animated: true)
    }
    
    @MainActor
    private func updateImageProperties(with requests: [ImagesSetInfoRequest]) {
        // Any further image to update?
        guard let request = requests.first else {
            // Did the server ignore the location?
            if idsOfUnchangedLocations.isEmpty == false {
                mainContext.saveIfNeeded()
                showLocationError(forImagesWithIDs: idsOfUnchangedLocations)
                return
            }
            // Done, save, hide HUD and dismiss controller
            self.updateHUDwithSuccess { [self] in
                // Save changes
                mainContext.saveIfNeeded()
                // Close HUD
                self.hideHUD(afterDelay: pwgDelayHUD) { [self] in
                    didSaveParameters()
                }
            }
            return
        }
        
        // Update image info on server
        /// The cache will be updated by the parent view controller.
        let nextRequests = Array(requests.dropFirst())
        Task {
            do throws(PwgKitError) {
                // Set image properties
                try await JSONManager.shared.setInfos(with: request)
                
                // Get the new descriptions rendered by the server, if any
                /// The properties are saved at this stage: a failure is ignored and the description
                /// is presented as typed until the next update of the cache.
                var renderedComments = [Int64 : String]()
                if request.params["latitude"] != nil {
                    // The first release candidates of Piwigo 17 ignore the location without error
                    let infos = await self.infos(ofImagesWithIDs: request.imageIDs)
                    idsOfUnchangedLocations.formUnion(infos.filter({
                        ImageLocation.areSame($0.value.storedLocation, commonLocation) == false }).keys)
                    renderedComments = infos.compactMapValues(\.comment)
                } else if request.params["comment"] != nil, Self.serverReturnsRawComment {
                    if request.imageIDs.count > 1 {
                        renderedComments = (try? await JSONManager.shared.getRenderedComments(forIDs: request.imageIDs)) ?? [:]
                    } else if let imageID = request.imageIDs.first {
                        renderedComments[imageID] = try? await JSONManager.shared.getInfos(forID: imageID).comment
                    }
                }
                
                // Update cache
                let imageIDs = Set(request.imageIDs)
                let updatedImages = images.filter({ imageIDs.contains($0.pwgID) })
                for imageData in updatedImages {
                    self.updateProperties(ofImage: imageData, withParameters: request.params,
                                          renderedComment: renderedComments[imageData.pwgID])
                }
                mainContext.saveIfNeeded()
                
                // Notify album/image view of modifications
                updatedImages.forEach { self.delegate?.didChangeImageParameters($0) }
                
                // Next images?
                let nberOfRemainingImages = nextRequests.reduce(0, { $0 + $1.imageIDs.count })
                self.updateHUD(withProgress: 1 - Float(nberOfRemainingImages) / Float(images.count))
                self.updateImageProperties(with: nextRequests)
            }
            catch {
                // An image does not exist anymore? ► Update the others
                if let halves = request.halves(after: error) {
                    self.updateImageProperties(with: halves + nextRequests)
                    return
                }
                await self.hideHUD()
                self.showUpdatePropertiesError(error, remainingRequests: nextRequests)
            }
        }
    }
    
    /// The properties of the photos held by the server after an update, without those which could not be retrieved
    private func infos(ofImagesWithIDs imageIDs: [Int64]) async -> [Int64 : ImageGetInfo] {
        if imageIDs.count > 1 { return await SyncMetadataFiles.infos(ofImagesWithIDs: imageIDs) }
        guard let imageID = imageIDs.first,
              let info = try? await JSONManager.shared.getInfos(forID: imageID) else { return [:] }
        return [imageID : info]
    }
    
    /// The requests changing the properties of the photos. Since Piwigo 17, the photos which must be given
    /// the same values are updated at once. Photos whose properties are unchanged are not sent to the server.
    private func getRequests() -> [ImagesSetInfoRequest] {
        let maxNberOfImages = images.count > 1 ? ImagesSetInfoRequest.maxNberOfImages : 1
        var commonChanges = [(imageID: Int64, params: [String : String])]()
        var otherChanges = [(imageID: Int64, params: [String : String])]()
        for imageData in images {
            if maxNberOfImages > 1, userData.isKnownToEditImages(addedByUserWithID: imageData.addedBy) {
                if let params = getParameters(forImage: imageData, amongOthers: true) {
                    commonChanges.append((imageData.pwgID, params))
                }
            } else if let params = getParameters(forImage: imageData, amongOthers: false) {
                otherChanges.append((imageData.pwgID, params))
            }
        }
        return ImagesSetInfoRequest.requests(for: commonChanges, maxNberOfImages: maxNberOfImages)
            + ImagesSetInfoRequest.requests(for: otherChanges, maxNberOfImages: 1)
    }
    
    /// The parameters changing the properties of a photo, nil when none of its properties change
    /// - Parameter amongOthers: true if the photo may be updated with others by a single request.
    /// The parameters then include the values which the photo already has and the tags are added
    /// instead of being replaced if possible, so that they are the same for as many photos as possible.
    private func getParameters(forImage imageData: Image, amongOthers: Bool) -> [String : String]? {
        // Properties to change
        var paramsDict = [String : String]()
        var hasChanges = false
        func set(_ value: @autoclosure () -> String, forKey key: String, ifChanged isChanged: Bool) {
            if isChanged || amongOthers { paramsDict[key] = value() }
            if isChanged { hasChanges = true }
        }
        
        // Update image title?
        if shouldUpdateTitle {
            set(commonTitle.encodedForServer, forKey: "name", ifChanged: commonTitle != title(of: imageData))
        }
        
        // Update image author?
        if shouldUpdateAuthor {
            set(commonAuthor.encodedForServer, forKey: "author", ifChanged: commonAuthor != author(of: imageData))
        }
        
        // Update image creation date?
        if let dateCreated = newDateCreated(of: imageData) {
            paramsDict["date_creation"] = DateUtilities.string(from: dateCreated)
            hasChanges = true
        }
        
        // Update image privacy level?
        if shouldUpdatePrivacyLevel, commonPrivacyLevel != pwgPrivacy.unknown.rawValue {
            set(String(commonPrivacyLevel), forKey: "level", ifChanged: commonPrivacyLevel != imageData.privacyLevel)
        }
        
        // Update image tags?
        let tagChanges = tagChanges(of: imageData)
        let hasTagChanges = tagChanges.added.isEmpty == false || tagChanges.removed.isEmpty == false
        var tagsMode = "replace"
        if amongOthers, shouldUpdateTags, addedTags.isEmpty == false, removedTags.isEmpty {
            // Add the tags to those of the photos, which may differ
            tagsMode = "append"
            set(addedTags.map(\.pwgID).sorted().map({ String($0) }).joined(separator: ","),
                forKey: "tag_ids", ifChanged: hasTagChanges)
        } else if hasTagChanges {
            let removedIDs = Set(tagChanges.removed.map(\.pwgID))
            var tagIDs = (imageData.tags ?? []).map(\.pwgID).filter { removedIDs.contains($0) == false }
            tagIDs += tagChanges.added.map(\.pwgID)
            paramsDict["tag_ids"] = tagIDs.sorted().map({ String($0) }).joined(separator: ",")
            hasChanges = true
        }
        
        // Update image location?
        if shouldUpdateLocation {
            let isChanged = ImageLocation.areSame(imageData.storedLocation, commonLocation) == false
            if isChanged || amongOthers {
                paramsDict.merge(commonLocation.map({
                    ImagesSetInfoRequest.locationParams(latitude: $0.latitude, longitude: $0.longitude)
                }) ?? ImagesSetInfoRequest.removeLocationParams) { $1 }
            }
            if isChanged { hasChanges = true }
        }
        
        // Update image description?
        /// token required for updating HTML in title/comment
        if shouldUpdateComment {
            set(commonComment.encodedForServer, forKey: "comment", ifChanged: commonComment != comment(of: imageData))
            if paramsDict["comment"] != nil {
                paramsDict["pwg_token"] = ServerVars.shared.pwgToken
            }
        }
        
        // Nothing to change?
        if hasChanges == false { return nil }
        
        // We should never set NSNotFound in the database
        if paramsDict["author"] == nil, imageData.author == "NSNotFound" {
            paramsDict["author"] = commonAuthor.encodedForServer
        }
        paramsDict["single_value_mode"] = "replace"
        paramsDict["multiple_value_mode"] = tagsMode
        return paramsDict
    }
    
    /// The new creation date of a photo, nil if it does not change
    private func newDateCreated(of imageData: Image) -> TimeInterval? {
        guard shouldUpdateDateCreated else { return nil }
        let isUndated = imageData.dateCreated < DateUtilities.weekAfterInterval
        if commonDateCreated == DateUtilities.unknownDate {
            // Unset: the dates of all photos are unset, not shifted
            return isUndated ? nil : DateUtilities.unknownDateInterval
        }
        if isUndated {
            // Without any dated photo, all photos take the chosen date. Otherwise, they keep none.
            return hasDatedReference ? nil : commonDateCreated.timeIntervalSinceReferenceDate
        }
        return timeOffset == .zero ? nil : imageData.dateCreated + timeOffset
    }
    
    /// The tags added to and removed from a photo, i.e. those it does not have yet and those it has
    private func tagChanges(of imageData: Image) -> (added: [Tag], removed: [Tag]) {
        guard shouldUpdateTags else { return ([], []) }
        let tagIDs = Set((imageData.tags ?? []).map(\.pwgID))
        return (addedTags.filter { tagIDs.contains($0.pwgID) == false },
                removedTags.filter { tagIDs.contains($0.pwgID) })
    }
    
    @MainActor
    private func updateProperties(ofImage imageData: Image, withParameters paramsDict: [String : String],
                                  renderedComment: String?) {
        // Update image title?
        if shouldUpdateTitle,
           let newTitle = paramsDict["name"] {
            imageData.titleStr = newTitle.utf8mb4Encoded
            imageData.title = imageData.titleStr.attributedPlain
        }
        
        // Update image author? (We should never set NSNotFound in the database)
        if paramsDict["author"] != nil {
            imageData.author = commonAuthor
        }
        
        // Update image creation date?
        if let dateCreated = newDateCreated(of: imageData) {
            imageData.dateCreated = dateCreated
        }
        
        // Update image privacy level?
        if let level = paramsDict["level"].flatMap({ Int16($0) }) {
            imageData.privacyLevel = level
        }
        
        // Update image tags?
        let tagChanges = tagChanges(of: imageData)
        do {
            // Loop over the removed tags, which the photo had
            for tag in tagChanges.removed {
                // Dissociate tag from image
                imageData.removeFromTags(tag)
                if tag.numberOfImagesUnderTag != Int64.max,
                   tag.numberOfImagesUnderTag > (Int64.min + 1) {   // Avoids possible crash
                    tag.numberOfImagesUnderTag -= 1
                }
                // Remove image from album of tagged images
                let catID = pwgSmartAlbum.tagged.rawValue - Int32(tag.pwgID)
                if let albumData = imageData.albumsOfCurrentUser.first(where: {$0.pwgID == catID}) {
                    imageData.removeFromAlbums(albumData)
                    
                    // Update albums
                    try? AlbumProvider().updateAlbums(removingImages: 1, fromAlbum: albumData,
                                                      inContext: mainContext)
                }
            }
            // Loop over the added tags, which the photo did not have
            for tag in tagChanges.added {
                // Associate tag to image
                imageData.addToTags(tag)
                if tag.numberOfImagesUnderTag < (Int64.max - 1) {   // Avoids possible crash
                    tag.numberOfImagesUnderTag += 1
                }
                // Add image to album of tagged images if it exists
                let catID = pwgSmartAlbum.tagged.rawValue - Int32(tag.pwgID)
                if let albumData = AlbumProvider().getAlbum(withID: catID,
                                                            inContext: mainContext) {
                    imageData.addToAlbums(albumData)
                    
                    // Update albums
                    try? AlbumProvider().updateAlbums(addingImages: 1, toAlbum: albumData,
                                                      inContext: mainContext)
                }
            }
        }
        
        // Update image location? (0, 0) when it is not known
        if paramsDict["latitude"] != nil, idsOfUnchangedLocations.contains(imageData.pwgID) == false {
            imageData.latitude = commonLocation?.latitude ?? 0
            imageData.longitude = commonLocation?.longitude ?? 0
        }
        
        // Update image description?
        if let newComment = paramsDict["comment"] {
            imageData.commentRaw = newComment.utf8mb4Encoded
            imageData.commentStr = renderedComment?.utf8mb4Encoded ?? imageData.commentRaw
            imageData.comment = imageData.commentStr.attributedPlain
            imageData.commentHTML = imageData.commentStr.attributedHTML
        }
    }
    
    @MainActor
    private func showUpdatePropertiesError(_ error: PwgKitError, remainingRequests: [ImagesSetInfoRequest]) {
        // If there are images left, propose in addition to bypass the one creating problems
        // Session logout required?
        if error.requiresLogout, userData.pwgID != 0 {
            ClearCache.closeSessionWithPwgError(from: self, error: error)
            return
        }
        
        // Report error
        let title = String(localized: "editImageDetailsError_title", comment: "Failed to Update")
        let message = String(localized: "editImageDetailsError_message", comment: "Failed to update your changes with your server.")
        if remainingRequests.isEmpty == false {
            cancelDismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) {
                // Stop updating properties
            }
            dismiss: { [self] in
                // Next images
                self.updateImageProperties(with: remainingRequests)
            }
        } else {
            dismissPiwigoError(withTitle: title, message: message,
                               errorMessage: error.localizedDescription) {
            }
        }
    }
    
    
    // MARK: - Help Views
    @MainActor
    private func showHelpIfNeeded() {
        
        // Display help views less than once a day
        let dateOfLastHelpView = AppVars.shared.dateOfLastHelpView
        let diff = Date.timeIntervalSinceReferenceDate - dateOfLastHelpView
        if diff > TimeInterval(86400) { return }
            
        // Determine which help pages should be presented
        var displayHelpPagesWithID: [UInt16] = []
        if (AppVars.shared.didWatchHelpViews & 0b00000010_00000000) == 0 {
            displayHelpPagesWithID.append(10)    // i.e. HTML descriptions
        }
        if displayHelpPagesWithID.count > 0 {
            // Present unseen upload management help views
            let helpVC = HelpUtilities.getHelpViewController(showingPagesWithIDs: displayHelpPagesWithID)
            if view.layoutTraitCollection.hasRegularWidthAndHeight == false {
                helpVC.popoverPresentationController?.permittedArrowDirections = .up
                navigationController?.present(helpVC, animated:true)
            } else {
                helpVC.modalPresentationStyle = .formSheet
                helpVC.modalTransitionStyle = .coverVertical
                helpVC.popoverPresentationController?.sourceView = view
                navigationController?.present(helpVC, animated: true)
            }
        }
    }
}
