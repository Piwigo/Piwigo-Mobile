//
//  SyncMetadataViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 27/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Compares the title, author, tags, location, date taken and description held by Piwigo with the ones written in the files
//  of the selected photos, and copies the values the user keeps to the other side: the Sync Metadata command.
//  Values going to Piwigo are set with pwg.images.setInfo. Values going to a file are written in a copy of its
//  original, which then replaces the file of the image on the server (see ImageFileReplacer.swift).
//

import CoreData
import CoreImage.CIFilterBuiltins
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit
import PwgUploadKit
import PwgMetadataKit

@MainActor
protocol SyncMetadataDelegate: AnyObject {
    func didDeselectImage(withID imageID: Int64)
    func didSyncMetadata(ofImageWithID imageID: Int64)
    func didFinishSyncingMetadata()
}

final class SyncMetadataViewController: UIViewController
{
    typealias Property = MetadataSyncComparison.Property
    typealias Choice = MetadataSyncComparison.Choice
    typealias BatchRule = MetadataSyncComparison.BatchRule

    // MARK: - Parameters
    /// The photos to sync. Videos and PDF files are listed but skipped.
    var images = [Image]()
    /// The album presented by the parent view, which may be a smart album
    var albumID = Int32.zero
    var userData: UserProperties!
    weak var delegate: (any SyncMetadataDelegate)?

    @IBOutlet weak var syncMetadataTableView: UITableView!


    // MARK: - Data
    /// The photos read, by image ID
    private var items = [Int64: SyncMetadataItem]()
    /// Photos whose data or file could not be read
    private var unreadableIDs = Set<Int64>()
    private var isLoading = true
    /// One photo: the user taps the value to keep. Several photos: the user picks a rule per property.
    private var isBatch = false
    /// Tags of the server by MetadataSyncComparison.key(name)
    private var tagIDsByKey = [String: Int64]()

    /// Choices for a single photo
    private var choices = [Property: Choice]()
    /// Rules applied to the selection: none of the defaults removes a value
    private var rules: [Property: BatchRule] = [.title: .fillEmpty, .author: .fillEmpty, .dateTaken: .fillEmpty,
                                                .caption: .fillEmpty, .tags: .both, .location: .fillEmpty]
    /// Same order as in the table of the properties. Servers older than Piwigo 17 cannot change the location.
    private let properties: [Property] = ImagesSetInfoRequest.canSetLocation
        ? [.title, .author, .tags, .location, .dateTaken, .caption] : [.title, .author, .tags, .dateTaken, .caption]
    /// The locations which the server should hold once the photos are synced
    private var expectedLocations = [Int64: ImageLocation?]()

    private var canCreateTags: Bool { userData.hasAdminRights }

    /// The label of the header presenting what will be done, updated after each choice
    private weak var planLabel: UILabel?
    /// Positions of the collections of photos, kept when their sections are reloaded
    private var comparisonOffsets = [Property: CGFloat]()


    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()

        // Mode chosen once, so that removing photos from the selection keeps the rules
        isBatch = images.count > 1

        // Table view
        syncMetadataTableView.register(SyncMetadataComparisonTableViewCell.self,
                                       forCellReuseIdentifier: "SyncMetadataComparisonTableViewCell")
        syncMetadataTableView.register(UITableViewCell.self, forCellReuseIdentifier: "SyncMetadataValueCell")
        syncMetadataTableView.register(SyncMetadataChoiceCell.self, forCellReuseIdentifier: "SyncMetadataChoiceCell")
        syncMetadataTableView.register(SyncMetadataRuleCell.self, forCellReuseIdentifier: "SyncMetadataRuleCell")
        syncMetadataTableView.accessibilityIdentifier = "Sync Metadata"
        syncMetadataTableView.rowHeight = UITableView.automaticDimension
        syncMetadataTableView.estimatedRowHeight = TableViewUtilities.rowHeight
        syncMetadataTableView.dataSource = self
        syncMetadataTableView.delegate = self

        // Title and buttons
        title = String(localized: "syncMetadata_title", comment: "Sync Metadata")
        let cancel = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(cancelSync))
        cancel.accessibilityIdentifier = "cancelSync"
        navigationController?.isNavigationBarHidden = false
        navigationItem.leftBarButtonItem = cancel
        let sync = UIBarButtonItem(title: String(localized: "syncMetadata_sync", comment: "Sync"),
                                   style: .done, target: self, action: #selector(syncMetadata))
        sync.accessibilityIdentifier = "syncMetadata"
        sync.isEnabled = false
        navigationItem.rightBarButtonItem = sync
        navigationController?.navigationBar.accessibilityIdentifier = "syncMetadata"

        // Set colors, fonts, etc.
        applyColorPalette()

        // Read the properties held by Piwigo and the files
        loadData()
    }

    @MainActor
    @objc func applyColorPalette() {
        view.backgroundColor = PwgColor.background
        navigationController?.navigationBar.configAppearance(withLargeTitles: false)
        syncMetadataTableView.separatorColor = PwgColor.separator
        syncMetadataTableView.backgroundColor = PwgColor.background
        syncMetadataTableView.reloadData()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeContentSizeCategory),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [self] _ in
            syncMetadataTableView.reloadData()
        })
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        delegate?.didFinishSyncingMetadata()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        DispatchQueue.main.async { [weak self] in
            self?.syncMetadataTableView.reloadData()
        }
    }

    @objc func cancelSync() {
        dismiss(animated: true)
    }


    // MARK: - Loading
    /// Reads the tags of the server, the properties of each photo held by Piwigo and those of its file.
    /// The file is the one previewed when it has metadata, the original otherwise.
    private func loadData() {
        let sources = images.filter { $0.isVideo == false && $0.isPDF == false }.map(SyncMetadataSource.init)
        let isAdmin = userData.hasAdminRights
        let canCreateTags = canCreateTags
        Task {
            do {
                try await LoginUtilities().checkSessionOfCurrentUser()

                // Tags of the server
                let tags = try await JSONManager.shared.fetchTags(asAdmin: isAdmin)
                var tagIDsByKey = [String: Int64]()
                for tag in tags {
                    guard let name = tag.name?.utf8mb4Encoded, name.isEmpty == false,
                          let id = tag.id?.int64Value else { continue }
                    tagIDsByKey[MetadataSyncComparison.key(name)] = id
                }
                self.tagIDsByKey = tagIDsByKey
                let tagNames = tags.compactMap { $0.name?.utf8mb4Encoded }

                // Properties of the photos held by Piwigo, with as few requests as possible
                let infos = await SyncMetadataFiles.infos(ofImagesWithIDs: sources.map(\.imageID))

                // Properties of the files, four at a time
                var results = [(Int64, Result<SyncMetadataItem, any Error>)]()
                await withTaskGroup(of: (Int64, Result<SyncMetadataItem, any Error>).self) { group in
                    var pending = sources[...]
                    func addNext() {
                        guard let source = pending.popFirst() else { return }
                        let info = infos[source.imageID]
                        group.addTask {
                            (source.imageID, await SyncMetadataFiles.item(for: source, info: info, existingTags: tagNames,
                                                                         canCreateTags: canCreateTags))
                        }
                    }
                    for _ in 0..<4 { addNext() }
                    while let result = await group.next() {
                        results.append(result)
                        addNext()
                    }
                }
                didLoad(results)
            }
            catch {
                didFailLoading(error)
            }
        }
    }

    private func didLoad(_ results: [(Int64, Result<SyncMetadataItem, any Error>)]) {
        var lastError: (any Error)?
        for (imageID, result) in results {
            switch result {
            case .success(let item):
                items[imageID] = item
            case .failure(let error):
                unreadableIDs.insert(imageID)
                lastError = error
            }
        }

        // A single photo which could not be read: nothing to show
        if isBatch == false, items.isEmpty {
            didFailLoading(lastError ?? PwgKitError.fetchImageFailed)
            return
        }

        // Default choices of a single photo
        if isBatch == false, let item = items.values.first {
            for property in properties {
                choices[property] = adjusted(item.comparison.row(property).defaultChoice, for: item)
            }
        }

        // Rules of a selection: nothing to do where the file and Piwigo hold the same data in all photos
        if isBatch, items.isEmpty == false {
            for property in properties
            where items.values.allSatisfy({ $0.comparison.row(property).isIdentical }) {
                rules[property] = .skip
            }
            // A location missing in Piwigo may have been removed on purpose: it is copied only if the user chooses so
            if properties.contains(.location), items.values.contains(where: {
                let row = $0.comparison.row(.location)
                return row.piwigoValue == nil && row.fileValue != nil }) {
                rules[.location] = .skip
            }
        }
        isLoading = false
        syncMetadataTableView.reloadData()
        updateSyncButton()
    }

    /// The Sync button is enabled when something will be done
    private func updateSyncButton() {
        navigationItem.rightBarButtonItem?.isEnabled = isLoading == false && plan.isEmpty == false
    }

    private func didFailLoading(_ error: any Error) {
        if let error = error as? PwgKitError, error.requiresLogout {
            ClearCache.closeSessionWithPwgError(from: self, error: error)
            return
        }
        let title = String(localized: "imageDetailsFetchError_title", comment: "Image Details Fetch Failed")
        let message = String(localized: "imageDetailsFetchError_message", comment: "Fetching the photo data failed.")
        dismissPiwigoError(withTitle: title, message: message, errorMessage: error.localizedDescription) { [self] in
            dismiss(animated: true)
        }
    }


    // MARK: - Choices
    /// A file whose metadata cannot be written keeps its values: the Piwigo value cannot go to it
    private func adjusted(_ choice: Choice, for item: SyncMetadataItem) -> Choice {
        return item.canWriteFile == false && choice == .piwigo ? .skip : choice
    }

    /// A value which can be kept. The Piwigo value cannot go to a file whose metadata cannot be written.
    /// An empty file date removes the date of Piwigo, but the dates of a file are not removed.
    private func isSelectable(_ choice: Choice, for property: Property, of item: SyncMetadataItem) -> Bool {
        if choice == .piwigo, item.canWriteFile == false { return false }
        if property == .dateTaken, choice == .piwigo, item.comparison.row(property).piwigoValue == nil { return false }
        return true
    }

    private func choice(for property: Property, of item: SyncMetadataItem) -> Choice {
        let choice = isBatch
            ? item.comparison.choice(for: property, applying: rules[property] ?? .skip)
            : choices[property] ?? .skip
        return adjusted(choice, for: item)
    }

    /// What changes in the file and in Piwigo for the photo
    private func changes(of item: SyncMetadataItem) -> (file: ImageFilePropertyChanges, piwigo: PiwigoPropertyChanges) {
        var itemChoices = [Property: Choice]()
        for property in properties { itemChoices[property] = choice(for: property, of: item) }
        let fileChanges = item.canWriteFile ? item.comparison.fileChanges(for: itemChoices) : ImageFilePropertyChanges()
        return (fileChanges, item.comparison.piwigoChanges(for: itemChoices))
    }

    /// The photos read, in the order of the selection
    private var orderedItems: [SyncMetadataItem] {
        return images.compactMap { items[$0.pwgID] }
    }

    private struct Plan {
        var piwigoCount = 0
        var fileCount = 0
        var uploadSize = Int64.zero
        var isEmpty: Bool { piwigoCount == 0 && fileCount == 0 }
    }

    private var plan: Plan {
        var plan = Plan()
        for item in orderedItems {
            let (fileChanges, piwigoChanges) = changes(of: item)
            if piwigoChanges.isEmpty == false { plan.piwigoCount += 1 }
            if fileChanges.isEmpty == false {
                plan.fileCount += 1
                plan.uploadSize += item.source.fileSize
            }
        }
        return plan
    }


    // MARK: - Texts
    private func name(of property: Property) -> String {
        switch property {
        case .title:
            return String(localized: "editImageDetails_title", comment: "Title")
        case .author:
            return String(localized: "editImageDetails_author", comment: "Author")
        case .dateTaken:
            return String(localized: "syncMetadata_date", comment: "Date and Time")
        case .caption:
            return String(localized: "editImageDetails_description", comment: "Description")
        case .tags:
            return String(localized: "editImageDetails_tags", comment: "Tags")
        case .location:
            return MetadataGroup.location.title
        }
    }

    private func text(of value: String?, for property: Property) -> String {
        /// No value: an empty text, clearer than a word whose gender would depend on the property
        guard let value, value.isEmpty == false else { return "" }
        guard property == .dateTaken, let moment = ImageFileDateTime(piwigo: value) else { return value }
        let components = DateComponents(year: moment.year, month: moment.month, day: moment.day,
                                        hour: moment.hour, minute: moment.minute, second: moment.second)
        guard let date = Calendar.current.date(from: components) else { return value }
        return Self.dateFormatter.string(from: date)
    }

    /// Abbreviated month and seconds, e.g. "Sep 15, 2022, 6:49:28 PM", short enough to fit next to the icons
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("yMMMdjmmss")
        return formatter
    }()

    private func label(of choice: Choice) -> String {
        switch choice {
        case .file:
            return String(localized: "syncMetadata_file", comment: "File")
        case .piwigo:
            return String(localized: "syncMetadata_piwigo", comment: "Piwigo")
        case .both:
            return String(localized: "syncMetadata_both", comment: "Both")
        case .skip:
            return String(localized: "syncMetadata_skip", comment: "Skip")
        }
    }

    /// A list of names, shortened when long
    private func list(_ names: [String]) -> String {
        let shown = names.prefix(10).joined(separator: ", ")
        return names.count > 10 ? shown + ", …" : shown
    }

    private func uniqueNames(_ names: [String]) -> [String] {
        var keys = Set<String>()
        return names.filter { keys.insert(MetadataSyncComparison.key($0)).inserted }
    }


    // MARK: - Sections and Rows
    fileprivate enum Section: Equatable {
        case photos, loading, property(Property)
    }

    fileprivate enum Row {
        case loading
        /// Selection: the values of Piwigo and of the file of every photo
        case comparisons(Property)
        /// Single photo: the same value on both sides
        case identical(Property)
        /// Single photo: a value to keep
        case value(Property, Choice)
        /// Selection: the rule applied to every photo
        case rule(Property)
        case warning(String, Severity)
    }

    fileprivate enum Severity {
        case info, caution, danger
    }

    private var sections: [Section] {
        if isLoading { return [.photos, .loading] }
        return [.photos] + properties.map { .property($0) }
    }

    private func rows(in section: Section) -> [Row] {
        switch section {
        case .photos:
            // Only the plan in the header, the photos being presented in each section of a selection
            return []
        case .loading:
            return [.loading]
        case .property(let property):
            return isBatch ? [.comparisons(property), .rule(property)]
                                + batchWarnings(for: property).map { .warning($0.0, $0.1) }
                           : singleRows(for: property)
        }
    }

    private func singleRows(for property: Property) -> [Row] {
        guard let item = orderedItems.first else { return [] }
        let row = item.comparison.row(property)
        if row.isIdentical { return [.identical(property)] }
        var rows: [Row] = [.value(property, .piwigo), .value(property, .file)]
        if property == .tags { rows.append(.value(property, .both)) }
        return rows + singleWarnings(for: property, of: item).map { .warning($0.0, $0.1) }
    }

    /// Lossy choices, new and locked tags, kept time zone
    private func singleWarnings(for property: Property, of item: SyncMetadataItem) -> [(String, Severity)] {
        let comparison = item.comparison
        let row = comparison.row(property)
        let choice = choice(for: property, of: item)
        var warnings = [(String, Severity)]()
        switch property {
        case .title, .author, .caption, .location:
            if choice == .file, row.fileValue == nil, row.piwigoValue != nil {
                warnings.append((String(localized: "syncMetadata_removesFromPiwigo", comment: "Removes the value from Piwigo."), .danger))
            }
            if choice == .piwigo, row.piwigoValue == nil, row.fileValue != nil {
                warnings.append((String(localized: "syncMetadata_removesFromFile", comment: "Removes the value from the file."), .danger))
            }
        case .dateTaken:
            if choice == .file, row.fileValue == nil, row.piwigoValue != nil {
                warnings.append((String(localized: "syncMetadata_removesFromPiwigo", comment: "Removes the value from Piwigo."), .danger))
            }
            if choice == .piwigo, let offset = comparison.file.dateTaken?.offset {
                warnings.append((String.localizedStringWithFormat(
                    String(localized: "syncMetadata_keepsTimeZone", comment: "The time zone %@ of the file is kept."), offset), .info))
            }
        case .tags:
            let removedTags = comparison.tagsRemovedFromPiwigo(with: choice)
            if removedTags.isEmpty == false {
                warnings.append((String.localizedStringWithFormat(
                    String(localized: "syncMetadata_removedFromPiwigo", comment: "Removed from Piwigo: %@"), list(removedTags)), .caution))
            }
            let removedKeywords = comparison.keywordsRemovedFromFile(with: choice)
            if removedKeywords.isEmpty == false {
                warnings.append((String.localizedStringWithFormat(
                    String(localized: "syncMetadata_removedFromFile", comment: "Removed from the file: %@"), list(removedKeywords)),
                                 comparison.removesLockedKeywords(with: choice) ? .danger : .caution))
            }
            let newTags = changes(of: item).piwigo.tagsToCreate
            if newTags.isEmpty == false {
                warnings.append((String.localizedStringWithFormat(
                    String(localized: "syncMetadata_newTags", comment: "New tags to create: %@"), list(newTags)), .info))
            }
            if comparison.lockedKeywords.isEmpty == false {
                warnings.append((String.localizedStringWithFormat(
                    String(localized: "syncMetadata_lockedKeywords", comment: "Not Piwigo tags, kept in the file only: %@. An administrator can create them."),
                    list(comparison.lockedKeywords)), .info))
            }
        }
        return warnings
    }

    /// Lossy rules, new and locked tags, counted over the selection
    private func batchWarnings(for property: Property) -> [(String, Severity)] {
        var removedFromPiwigo = 0, removedFromFiles = 0
        var newTags = [String](), lockedKeywords = [String]()
        for item in orderedItems {
            let comparison = item.comparison
            let row = comparison.row(property)
            let choice = choice(for: property, of: item)
            switch property {
            case .title, .author, .caption, .location:
                if choice == .file, row.fileValue == nil, row.piwigoValue != nil { removedFromPiwigo += 1 }
                if choice == .piwigo, row.piwigoValue == nil, row.fileValue != nil { removedFromFiles += 1 }
            case .dateTaken:
                if choice == .file, row.fileValue == nil, row.piwigoValue != nil { removedFromPiwigo += 1 }
            case .tags:
                if comparison.tagsRemovedFromPiwigo(with: choice).isEmpty == false { removedFromPiwigo += 1 }
                if comparison.keywordsRemovedFromFile(with: choice).isEmpty == false { removedFromFiles += 1 }
                newTags += changes(of: item).piwigo.tagsToCreate
                lockedKeywords += comparison.lockedKeywords
            }
        }
        var warnings = [(String, Severity)]()
        if removedFromPiwigo > 0 {
            warnings.append((String.localizedStringWithFormat(
                String(localized: "syncMetadata_removedFromPiwigoCount", comment: "Photos losing values in Piwigo: %lld"),
                removedFromPiwigo), property == .tags ? .caution : .danger))
        }
        if removedFromFiles > 0 {
            warnings.append((String.localizedStringWithFormat(
                String(localized: "syncMetadata_removedFromFilesCount", comment: "Files losing values: %lld"),
                removedFromFiles), property == .tags ? .caution : .danger))
        }
        newTags = uniqueNames(newTags)
        if newTags.isEmpty == false {
            warnings.append((String.localizedStringWithFormat(
                String(localized: "syncMetadata_newTags", comment: "New tags to create: %@"), list(newTags)), .info))
        }
        lockedKeywords = uniqueNames(lockedKeywords)
        if lockedKeywords.isEmpty == false {
            warnings.append((String.localizedStringWithFormat(
                String(localized: "syncMetadata_lockedKeywords", comment: "Not Piwigo tags, kept in the file only: %@. An administrator can create them."),
                list(lockedKeywords)), .info))
        }
        return warnings
    }

    // Headers
    private func header(of section: Section) -> (String, String) {
        switch section {
        case .photos:
            // What will be done, once the metadata are read
            if isLoading { return ("", "") }
            let details = detailsOfPlan()
            return (titleOfPlan() + (details.isEmpty ? "" : "\n"), details)
        case .loading:
            return ("", "")
        case .property(let property):
            var text = ""
            if isBatch {
                // Selection: the instruction where there is a choice, then the count below
                if orderedItems.contains(where: { $0.comparison.row(property).isIdentical == false }) {
                    text = chooseInstruction(for: property)
                }
            } else if let item = orderedItems.first, item.comparison.row(property).isIdentical == false {
                // Single photo: only where there is a value to tap
                text = tapInstruction(for: property)
            }
            if isBatch {
                let differences = orderedItems.filter { $0.comparison.row(property).isIdentical == false }.count
                let count = differences == 0
                    ? String(localized: "syncMetadata_identicalAll", comment: "Identical in all photos")
                    : String.localizedStringWithFormat(
                        String(localized: "syncMetadata_differences", comment: "Differences: %1$lld of %2$lld"),
                        differences, orderedItems.count)
                text = text.isEmpty ? count : text + "\n" + count
            }
            return (name(of: property) + (text.isEmpty ? "" : "\n"), text)
        }
    }

    private func chooseInstruction(for property: Property) -> String {
        switch property {
        case .title:
            return String(localized: "syncMetadata_chooseTitle", comment: "Choose the title to keep in every photo.")
        case .author:
            return String(localized: "syncMetadata_chooseAuthor", comment: "Choose the author to keep in every photo.")
        case .dateTaken:
            return String(localized: "syncMetadata_chooseDate", comment: "Choose the date and time to keep in every photo.")
        case .caption:
            return String(localized: "syncMetadata_chooseDescription", comment: "Choose the description to keep in every photo.")
        case .tags:
            return String(localized: "syncMetadata_chooseTags", comment: "Choose the tags to keep in every photo.")
        case .location:
            return String(localized: "syncMetadata_chooseLocation", comment: "Choose the location to keep in every photo.")
        }
    }

    private func tapInstruction(for property: Property) -> String {
        switch property {
        case .title:
            return String(localized: "syncMetadata_tapTitle", comment: "Tap the title to keep.")
        case .author:
            return String(localized: "syncMetadata_tapAuthor", comment: "Tap the author to keep.")
        case .dateTaken:
            return String(localized: "syncMetadata_tapDate", comment: "Tap the date and time to keep.")
        case .caption:
            return String(localized: "syncMetadata_tapDescription", comment: "Tap the description to keep.")
        case .tags:
            return String(localized: "syncMetadata_tapTags", comment: "Tap the tags to keep.")
        case .location:
            return String(localized: "syncMetadata_tapLocation", comment: "Tap the location to keep.")
        }
    }

    // Details of what will be done
    private func detailsOfPlan() -> String {
        let plan = plan
        var lines = [String]()
        let size = ByteCountFormatter.string(fromByteCount: plan.uploadSize, countStyle: .file)
        if isBatch {
            if plan.piwigoCount > 0 {
                lines.append(String.localizedStringWithFormat(
                    String(localized: "syncMetadata_piwigoCount", comment: "Photos updated in Piwigo: %lld"), plan.piwigoCount))
            }
            if plan.fileCount > 0 {
                lines.append(String.localizedStringWithFormat(
                    String(localized: "syncMetadata_filesCount", comment: "Files replaced: %1$lld (%2$@ upload). Their other metadata are kept."),
                    plan.fileCount, size))
            }
            let skipped = images.filter { image in
                image.isVideo || image.isPDF || (items[image.pwgID].map { $0.canWriteFile == false } ?? false)
            }.count
            if skipped > 0 {
                lines.append(String.localizedStringWithFormat(
                    String(localized: "syncMetadata_skippedFiles", comment: "Files not modified: %lld (videos, PDF files and formats whose metadata cannot be written)."),
                    skipped))
            }
            if unreadableIDs.isEmpty == false {
                lines.append(String.localizedStringWithFormat(
                    String(localized: "syncMetadata_unreadable", comment: "Photos which could not be read: %lld"),
                    unreadableIDs.count))
            }
        } else {
            if plan.fileCount > 0 {
                lines.append(String.localizedStringWithFormat(
                    String(localized: "syncMetadata_fileCost", comment: "The original file is replaced on the server (%@ upload). Its other metadata are kept."),
                    size))
            } else if plan.piwigoCount > 0 {
                lines.append(String(localized: "syncMetadata_piwigoOnly", comment: "Only Piwigo is updated. The file is not modified."))
            }
            if let item = orderedItems.first, item.canWriteFile == false {
                lines.append(String(localized: "syncMetadata_cannotWriteFile", comment: "The metadata of this file format cannot be written: only Piwigo can be updated."))
            }
        }
        return lines.joined(separator: "\n")
    }

    private func titleOfPlan() -> String {
        let plan = plan
        switch (plan.piwigoCount > 0, plan.fileCount > 0) {
        case (false, false):
            return String(localized: "syncMetadata_nothing", comment: "Nothing to Sync")
        case (true, false):
            return String(localized: "syncMetadata_updatePiwigo", comment: "Update Piwigo")
        case (false, true):
            return isBatch ? String(localized: "syncMetadata_replaceFiles", comment: "Replace Files")
                           : String(localized: "syncMetadata_replaceFile", comment: "Replace File")
        case (true, true):
            return isBatch ? String(localized: "syncMetadata_updatePiwigoAndFiles", comment: "Update Piwigo and Replace Files")
                           : String(localized: "syncMetadata_updatePiwigoAndFile", comment: "Update Piwigo and Replace File")
        }
    }


    // MARK: - Sync
    /// What must be done for a photo
    private struct SyncWork {
        let item: SyncMetadataItem
        let fileChanges: ImageFilePropertyChanges
        let piwigoChanges: PiwigoPropertyChanges
    }
    
    /// Creates the missing tags and sets the properties held by Piwigo, then replaces the files if values go to them.
    /// The properties are set first: a Community user who may not edit a photo learns it before any download.
    @objc private func syncMetadata() {
        let work = orderedItems.compactMap { item -> SyncWork? in
            let (fileChanges, piwigoChanges) = changes(of: item)
            return fileChanges.isEmpty && piwigoChanges.isEmpty ? nil
                : SyncWork(item: item, fileChanges: fileChanges, piwigoChanges: piwigoChanges)
        }
        guard work.isEmpty == false else { return }

        // The location is changed by the user, or must survive the replacement of the file
        expectedLocations = [:]
        if ImagesSetInfoRequest.canSetLocation {
            for work in work {
                switch work.piwigoChanges.location {
                case .set(let location):
                    expectedLocations.updateValue(location, forKey: work.item.imageID)
                case .remove:
                    expectedLocations.updateValue(nil, forKey: work.item.imageID)
                case nil:
                    if work.fileChanges.isEmpty { continue }
                    expectedLocations.updateValue(work.item.info.storedLocation, forKey: work.item.imageID)
                }
            }
        }

        let title = String(localized: "syncMetadataHUD_syncing", comment: "Syncing Metadata…")
        showHUD(withTitle: title, inMode: .determinate)
        Task {
            do {
                try await LoginUtilities().checkSessionOfCurrentUser()
            } catch {
                didFailSync([(0, error)], total: work.count)
                return
            }
            var failures = [(Int64, any Error)]()
            do throws(PwgKitError) {
                // Properties held by Piwigo
                try await syncProperties(of: work, failures: &failures)

                // Files of the photos whose properties could be set
                let failedIDs = Set(failures.map(\.0))
                try await syncFiles(of: work.filter { failedIDs.contains($0.item.imageID) == false },
                                    total: work.count, failures: &failures)
            } catch {
                // Logout required: no use trying the next photos
                await hideHUD()
                ClearCache.closeSessionWithPwgError(from: self, error: error)
                return
            }
            if failures.isEmpty {
                updateHUDwithSuccess { [self] in
                    hideHUD(afterDelay: pwgDelayHUD) { [self] in
                        dismiss(animated: true)
                    }
                }
            } else {
                didFailSync(failures, total: work.count)
            }
        }
    }

    /// Remembers the photos which could not be synced, or throws the error if the user is logged out
    private func didFail(_ imageIDs: [Int64], with error: any Error,
                         failures: inout [(Int64, any Error)]) throws(PwgKitError) {
        if let error = error as? PwgKitError, error.requiresLogout { throw error }
        failures += imageIDs.map { ($0, error) }
    }

    /// Sets the properties held by Piwigo. Since Piwigo 17, the photos which must be given the same values
    /// are updated at once. The cache is updated unless the file will be replaced.
    private func syncProperties(of work: [SyncWork], failures: inout [(Int64, any Error)]) async throws(PwgKitError) {
        // Properties to set
        let maxNberOfImages = work.count > 1 ? ImagesSetInfoRequest.maxNberOfImages : 1
        var commonChanges = [(imageID: Int64, params: [String: String])]()
        var otherChanges = [(imageID: Int64, params: [String: String])]()
        for work in work {
            let item = work.item
            let canBeGrouped = maxNberOfImages > 1
                && userData.isKnownToEditImages(addedByUserWithID: item.info.addedBy?.int16Value ?? 0)
            do {
                guard let params = try await parameters(for: work, amongOthers: canBeGrouped) else { continue }
                if canBeGrouped {
                    commonChanges.append((item.imageID, params))
                } else {
                    otherChanges.append((item.imageID, params))
                }
            } catch {
                try didFail([item.imageID], with: error, failures: &failures)
            }
        }

        // Set properties
        let replacedIDs = Set(work.filter { $0.fileChanges.isEmpty == false }.map(\.item.imageID))
        var requests = ImagesSetInfoRequest.requests(for: commonChanges, maxNberOfImages: maxNberOfImages)
            + ImagesSetInfoRequest.requests(for: otherChanges, maxNberOfImages: 1)
        var progress = Float.zero
        /// Photos whose cached data must be updated, retrieved at once even if they were not given the same values
        var updatedIDs = [Int64]()
        while requests.isEmpty == false {
            let request = requests.removeFirst()
            do throws(PwgKitError) {
                try await JSONManager.shared.setInfos(with: request)
            } catch {
                // A photo does not exist anymore? ► Update the others
                if let halves = request.halves(after: error) {
                    requests.insert(contentsOf: halves, at: 0)
                    continue
                }
                try didFail(request.imageIDs, with: error, failures: &failures)
                continue
            }
            updatedIDs += request.imageIDs.filter { replacedIDs.contains($0) == false }
            while updatedIDs.count >= maxNberOfImages {
                try await updateCache(ofImagesWithIDs: Array(updatedIDs.prefix(maxNberOfImages)), failures: &failures)
                updatedIDs.removeFirst(maxNberOfImages)
            }
            for imageID in request.imageIDs {
                progress += replacedIDs.contains(imageID) ? 0.1 : 1
            }
            updateHUD(withProgress: progress / Float(work.count))
        }
        try await updateCache(ofImagesWithIDs: updatedIDs, failures: &failures)
    }

    /// The parameters setting the properties of a photo held by Piwigo, nil if there is nothing to set.
    /// Administrators create the missing tags.
    /// - Parameter amongOthers: true if the photo may be updated with others by a single request.
    /// The tags are then added instead of being replaced if possible, because the photos may already have different tags.
    private func parameters(for work: SyncWork, amongOthers: Bool) async throws(PwgKitError) -> [String: String]? {
        let piwigoChanges = work.piwigoChanges
        /// A Community user's rights are checked by setting the current title when only the file changes,
        /// so that nothing is downloaded for a photo the user may not edit.
        if piwigoChanges.isEmpty, work.fileChanges.isEmpty || userData.hasAdminRights { return nil }

        var params = ["single_value_mode": "replace", "multiple_value_mode": "replace"]
        if let title = piwigoChanges.title { params["name"] = title.encodedForServer }
        if let author = piwigoChanges.author { params["author"] = author.encodedForServer }
        if let comment = piwigoChanges.comment {
            params["comment"] = comment.encodedForServer
            params["pwg_token"] = ServerVars.shared.pwgToken
        }
        if let date = piwigoChanges.dateCreated { params["date_creation"] = date }
        switch piwigoChanges.location {
        case .set(let location):
            params.merge(ImagesSetInfoRequest.locationParams(latitude: location.latitude, longitude: location.longitude)) { $1 }
        case .remove:
            params.merge(ImagesSetInfoRequest.removeLocationParams) { $1 }
        case nil:
            break
        }
        if piwigoChanges.isEmpty { params["name"] = (work.item.info.title ?? "").encodedForServer }
        guard var tags = piwigoChanges.tags else { return params }

        // Tags created by administrators
        for name in piwigoChanges.tagsToCreate where tagIDsByKey[MetadataSyncComparison.key(name)] == nil {
            let tag = try await JSONManager.shared.addTag(with: name)
            guard let id = tag.id?.int64Value else { throw PwgKitError.missingTagData }
            tagIDsByKey[MetadataSyncComparison.key(name)] = id
            _ = try? TagProvider().importOneBatch([tag], tagIDs: Set<Int32>())
        }

        // Only add the new tags if the photo keeps those it has
        if amongOthers {
            let currentKeys = Set(work.item.comparison.piwigo.tags.map(MetadataSyncComparison.key))
            if currentKeys.isSubset(of: tags.map(MetadataSyncComparison.key)) {
                tags.removeAll { currentKeys.contains(MetadataSyncComparison.key($0)) }
                params["multiple_value_mode"] = "append"
            }
        }
        let tagIDs = Set(tags.compactMap { tagIDsByKey[MetadataSyncComparison.key($0)] })
        params["tag_ids"] = tagIDs.sorted().map(String.init).joined(separator: ",")
        return params
    }

    /// Updates the cache with the properties set, as returned by the server
    private func updateCache(ofImagesWithIDs imageIDs: [Int64],
                             failures: inout [(Int64, any Error)]) async throws(PwgKitError) {
        // All photos at once if possible (since Piwigo 17)
        var remainingIDs = imageIDs
        if imageIDs.count > 1,
           let imagesData = try? await JSONManager.shared.getInfos(forIDs: imageIDs, content: .all),
           (try? await ImageProvider().importImages(imagesData, inAlbum: albumID, sort: .albumDefault)) != nil {
            let updatedIDs = Set(imagesData.compactMap(\.id))
            remainingIDs.removeAll { updatedIDs.contains($0) }
            for imageID in imageIDs where updatedIDs.contains(imageID) {
                delegate?.didSyncMetadata(ofImageWithID: imageID)
            }
            for imageData in imagesData where hasExpectedLocation(imageData) == false {
                guard let imageID = imageData.id else { continue }
                try didFail([imageID], with: PwgKitError.unexpectedError, failures: &failures)
            }
        }

        // Photos which could not be retrieved with the others
        for imageID in remainingIDs {
            do throws(PwgKitError) {
                let newInfo = try await JSONManager.shared.getInfos(forID: imageID)
                try await updateCache(with: newInfo)
            } catch {
                try didFail([imageID], with: error, failures: &failures)
            }
        }
    }

    private func updateCache(with imageData: ImageGetInfo) async throws(PwgKitError) {
        guard let imageID = imageData.id else { throw .missingImageData }
        var newInfo = imageData
        newInfo.fixingUnknowns()
        try await ImageProvider().importImages([newInfo], inAlbum: albumID, sort: .albumDefault)
        delegate?.didSyncMetadata(ofImageWithID: imageID)
        if hasExpectedLocation(imageData) == false { throw .unexpectedError }
    }

    /// The first release candidates of Piwigo 17 ignore the location without returning an error
    private func hasExpectedLocation(_ imageData: ImageGetInfo) -> Bool {
        guard let imageID = imageData.id, let location = expectedLocations[imageID] else { return true }
        return ImageLocation.areSame(imageData.storedLocation, location)
    }

    /// Replaces the files to which values go, one after the other
    private func syncFiles(of work: [SyncWork], total: Int, failures: inout [(Int64, any Error)]) async throws(PwgKitError) {
        let work = work.filter { $0.fileChanges.isEmpty == false }
        // The replacement of a file represents 90% of the work done for a photo
        let span = 0.9 / Float(total)
        let nberOfFiles = work.count
        for (index, work) in work.enumerated() {
            let start = 1 - span * Float(nberOfFiles - index)
            do {
                let newInfo = try await SyncMetadataFiles.replaceFile(of: work.item.source, with: work.fileChanges,
                                                                      albumID: albumID) { fraction in
                    Task { @MainActor in self.updateHUD(withProgress: start + span * fraction) }
                }
                // The checksum changed: the files in cache are deleted
                try await updateCache(with: newInfo)
            } catch {
                try didFail([work.item.imageID], with: error, failures: &failures)
            }
            updateHUD(withProgress: start + span)
        }
    }

    private func didFailSync(_ failures: [(Int64, any Error)], total: Int) {
        hideHUD { [self] in
            let title = String(localized: "syncMetadataError_title", comment: "Metadata Not Synced")
            var message = String(localized: "syncMetadataError_message", comment: "The metadata could not be synced.")
            if total > 1 {
                message += "\n" + String.localizedStringWithFormat(
                    String(localized: "syncMetadataError_count", comment: "Photos not synced: %1$lld of %2$lld"),
                    failures.count, total)
            }
            let errorMessage = failures.last.map { $0.1.localizedDescription } ?? ""
            dismissPiwigoError(withTitle: title, message: message, errorMessage: errorMessage) { [self] in
                dismiss(animated: true)
            }
        }
    }
}


// MARK: - UITableViewDataSource Methods
extension SyncMetadataViewController: UITableViewDataSource
{
    func numberOfSections(in tableView: UITableView) -> Int {
        return sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return rows(in: sections[section]).count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = rows(in: sections[indexPath.section])[indexPath.row]
        switch row {
        case .comparisons(let property):
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SyncMetadataComparisonTableViewCell", for: indexPath) as? SyncMetadataComparisonTableViewCell
            else { preconditionFailure("Could not load SyncMetadataComparisonTableViewCell") }
            cell.configure(with: comparisonEntries(for: property), canRemove: images.count > 1,
                           offset: comparisonOffsets[property] ?? 0) { [weak self] imageID in
                self?.didDeselectImage(withID: imageID)
            } onScroll: { [weak self] offset in
                self?.comparisonOffsets[property] = offset
            }
            cell.accessibilityIdentifier = "\(property)-comparisons"
            return cell

        case .rule(let property):
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SyncMetadataRuleCell", for: indexPath) as? SyncMetadataRuleCell
            else { preconditionFailure("Could not load SyncMetadataRuleCell") }
            let options: [BatchRule] = property == .tags ? [.piwigo, .file, .both, .skip] : [.piwigo, .file, .fillEmpty, .skip]
            // Icons of the single mode, the names being read by VoiceOver
            let segments = options.map { rule -> SyncMetadataRuleCell.Segment in
                switch rule {
                case .file:      return .init(icons: [.file], label: label(of: .file))
                case .piwigo:    return .init(icons: [.piwigo], label: label(of: .piwigo))
                case .both:      return .init(icons: [.piwigo, .file], label: label(of: .both))
                case .fillEmpty: return .init(icons: [.piwigo, .file],
                                              label: String(localized: "syncMetadata_fillEmpty", comment: "Fill Empty"))
                case .skip:      return .init(icons: [.skip], label: label(of: .skip))
                }
            }
            cell.configure(with: segments, selectedIndex: options.firstIndex(of: rules[property] ?? .skip) ?? 0) { [weak self] index in
                guard let self else { return }
                rules[property] = options[index]
                refreshAfterChange()
            }
            return cell

        case .identical(let property):
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SyncMetadataChoiceCell", for: indexPath) as? SyncMetadataChoiceCell
            else { preconditionFailure("Could not load SyncMetadataChoiceCell") }
            let value = text(of: orderedItems.first?.comparison.row(property).piwigoValue, for: property)
            cell.configure(with: [.piwigo, .file], value: value, isChosen: false, isEnabled: false, stacksIcons: true,
                           canStackVertically: property != .dateTaken)
            cell.accessibilityLabel = String(localized: "syncMetadata_identical", comment: "Identical") + ", " + value
            cell.accessibilityIdentifier = "\(property)-identical"
            return cell

        case .value(let property, let choice):
            guard let cell = tableView.dequeueReusableCell(withIdentifier: "SyncMetadataChoiceCell", for: indexPath) as? SyncMetadataChoiceCell
            else { preconditionFailure("Could not load SyncMetadataChoiceCell") }
            guard let item = orderedItems.first else { return cell }
            let comparisonRow = item.comparison.row(property)
            let value: String?
            let icons: [SyncMetadataChoiceCell.Icon]
            switch choice {
            case .file:
                value = comparisonRow.fileValue
                icons = [.file]
            case .piwigo:
                value = comparisonRow.piwigoValue
                icons = [.piwigo]
            default:
                var tags = item.comparison.piwigo.tags
                let keys = Set(tags.map(MetadataSyncComparison.key))
                tags += item.comparison.fileTags.filter { keys.contains(MetadataSyncComparison.key($0)) == false }
                value = tags.joined(separator: ", ")
                icons = [.piwigo, .file]
            }
            let isChosen = self.choice(for: property, of: item) == choice
            let isEnabled = isSelectable(choice, for: property, of: item)
            let text = text(of: value, for: property)
            cell.configure(with: icons, value: text, isChosen: isChosen, isEnabled: isEnabled, stacksIcons: false)
            cell.accessibilityLabel = label(of: choice) + ", " + text
            cell.accessibilityIdentifier = "\(property)-\(choice)"
            return cell

        default:
            let cell = tableView.dequeueReusableCell(withIdentifier: "SyncMetadataValueCell", for: indexPath)
            configure(cell, for: row)
            return cell
        }
    }

    private func configure(_ cell: UITableViewCell, for row: Row) {
        cell.backgroundColor = PwgColor.cellBackground
        cell.accessoryType = .none
        cell.accessoryView = nil
        cell.selectionStyle = .none
        cell.accessibilityIdentifier = nil
        var content = UIListContentConfiguration.subtitleCell()
        content.textProperties.color = PwgColor.leftLabel
        content.secondaryTextProperties.color = PwgColor.rightLabel
        content.secondaryTextProperties.numberOfLines = 8
        content.textToSecondaryTextVerticalPadding = 4

        switch row {
        case .loading:
            content = UIListContentConfiguration.cell()
            content.text = String(localized: "syncMetadata_reading", comment: "Reading Metadata…")
            content.textProperties.color = PwgColor.rightLabel
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner

        case .warning(let message, let severity):
            content = UIListContentConfiguration.cell()
            content.text = message
            content.textProperties.font = .preferredFont(forTextStyle: .footnote)
            content.textProperties.numberOfLines = 0
            let color: UIColor
            switch severity {
            case .info:    color = PwgColor.rightLabel
            case .caution: color = .systemOrange
            case .danger:  color = .systemRed
            }
            content.textProperties.color = color
            content.image = UIImage(systemName: severity == .info ? "info.circle" : "exclamationmark.triangle")
            content.imageProperties.tintColor = color
            content.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)

        default:
            break
        }
        cell.contentConfiguration = content
    }
}


// MARK: - UITableViewDelegate Methods
extension SyncMetadataViewController: UITableViewDelegate
{
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        let (title, text) = header(of: sections[section])
        if title.isEmpty, text.isEmpty { return sections[section] == .photos ? 0 : 16 }
        return TableViewUtilities.heightOfHeader(withTitle: title, text: text, width: tableView.frame.size.width)
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let (title, text) = header(of: sections[section])
        let view = TableViewUtilities.viewOfHeader(withTitle: title, text: text)
        if sections[section] == .photos {
            planLabel = view?.subviews.first as? UILabel
        }
        return view
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        let text = footer(of: sections[section])
        if text.isEmpty { return 8 }
        return TableViewUtilities.heightOfFooter(withText: text, width: tableView.frame.size.width)
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let text = footer(of: sections[section])
        return text.isEmpty ? nil : TableViewUtilities.viewOfFooter(withText: text)
    }

    /// Single photo: what happens to the value kept
    private func footer(of section: Section) -> String {
        guard isBatch == false, case .property(let property) = section,
              let item = orderedItems.first, item.comparison.row(property).isIdentical == false
        else { return "" }
        switch choice(for: property, of: item) {
        case .file:
            return String(localized: "syncMetadata_footerFile", comment: "Piwigo will take the value of the file.")
        case .piwigo:
            return String(localized: "syncMetadata_footerPiwigo", comment: "The file will take the value of Piwigo and be replaced on the server.")
        case .both:
            return String(localized: "syncMetadata_footerBoth", comment: "Piwigo and the file will both have all the tags.")
        case .skip:
            return ""
        }
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        switch rows(in: sections[indexPath.section])[indexPath.row] {
        case .value(let property, let choice):
            guard let item = orderedItems.first else { return false }
            return isSelectable(choice, for: property, of: item)
        default:
            return false
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch rows(in: sections[indexPath.section])[indexPath.row] {
        case .value(let property, let choice):
            // Tapping the kept value again leaves both sides as they are
            guard let item = orderedItems.first else { return }
            choices[property] = self.choice(for: property, of: item) == choice ? .skip : choice
            refreshAfterChange()
        default:
            break
        }
    }

    /// The icons, the warnings, the plan and the Sync button depend on every choice.
    /// The header of the photos is updated in place so that the collection keeps its position.
    private func refreshAfterChange() {
        updateSyncButton()
        UIView.performWithoutAnimation {
            let (title, text) = header(of: .photos)
            let label = TableViewUtilities.viewOfHeader(withTitle: title, text: text)?.subviews.first as? UILabel
            planLabel?.attributedText = label?.attributedText
            let indexes = IndexSet(integersIn: 1..<sections.count)
            syncMetadataTableView.performBatchUpdates {
                syncMetadataTableView.reloadSections(indexes, with: .none)
            }
        }
    }
}


// MARK: - Selection
extension SyncMetadataViewController
{
    /// The values of a property held by Piwigo and written in the file of every photo of the selection.
    /// Photos which are not synced, e.g. videos or files which could not be read, present a dash.
    private func comparisonEntries(for property: Property) -> [SyncMetadataComparisonTableViewCell.Entry] {
        return images.map { image in
            guard let item = items[image.pwgID] else {
                return .init(image: image, piwigoValue: "—", fileValue: "—", direction: nil)
            }
            let row = item.comparison.row(property)
            return .init(image: image, piwigoValue: text(of: row.piwigoValue, for: property),
                         fileValue: text(of: row.fileValue, for: property), direction: direction(of: property, for: item))
        }
    }

    /// What the sync does with the values of the property, from the changes made in the file and in Piwigo
    private func direction(of property: Property, for item: SyncMetadataItem) -> SyncMetadataComparisonTableViewCell.Direction {
        if item.comparison.row(property).isIdentical { return .identical }
        let (fileChanges, piwigoChanges) = changes(of: item)
        let changesFile: Bool
        let changesPiwigo: Bool
        switch property {
        case .title:
            changesFile = fileChanges.title != nil
            changesPiwigo = piwigoChanges.title != nil
        case .author:
            changesFile = fileChanges.author != nil
            changesPiwigo = piwigoChanges.author != nil
        case .caption:
            changesFile = fileChanges.caption != nil
            changesPiwigo = piwigoChanges.comment != nil
        case .dateTaken:
            changesFile = fileChanges.dateTaken != nil
            changesPiwigo = piwigoChanges.dateCreated != nil
        case .tags:
            changesFile = fileChanges.keywords != nil
            changesPiwigo = piwigoChanges.tags != nil
        case .location:
            changesFile = fileChanges.location != nil
            changesPiwigo = piwigoChanges.location != nil
        }
        switch (changesFile, changesPiwigo) {
        case (true, true):   return .both
        case (true, false):  return .toFile
        case (false, true):  return .toPiwigo
        case (false, false): return .unchanged
        }
    }

    func didDeselectImage(withID imageID: Int64) {
        images.removeAll(where: { $0.pwgID == imageID })
        items[imageID] = nil
        unreadableIDs.remove(imageID)
        syncMetadataTableView.reloadData()
        updateSyncButton()
        delegate?.didDeselectImage(withID: imageID)
    }
}


// MARK: - Choice Cell
/// A value of the file or of Piwigo: its icons on the left, greyed unless the value is kept, the value on the right.
/// Identical values show both icons, side by side when the value fits on one line, one above the other otherwise.
final class SyncMetadataChoiceCell: UITableViewCell
{
    enum Icon {
        case file, piwigo
    }

    private let iconStack = UIStackView()
    private let valueLabel = UILabel()
    private var stacksIcons = false
    /// false keeps the icons side by side, the value wrapping if needed, e.g. for dates
    private var canStackVertically = true
    private var iconCount = 0

    /// The icons follow the size of the text
    private var iconSize: CGFloat { UIFontMetrics(forTextStyle: .body).scaledValue(for: 26) }
    private let iconSpacing: CGFloat = 6
    private let valueSpacing: CGFloat = 16

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        // Fixed margins: the height is measured before the cell inherits those of the table,
        // and the icons must be laid out as they were measured
        preservesSuperviewLayoutMargins = false
        contentView.preservesSuperviewLayoutMargins = false
        contentView.insetsLayoutMarginsFromSafeArea = false
        contentView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
        iconStack.translatesAutoresizingMaskIntoConstraints = false
        iconStack.axis = .horizontal
        iconStack.alignment = .center
        iconStack.spacing = iconSpacing
        iconStack.setContentHuggingPriority(.required, for: .horizontal)
        iconStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        contentView.addSubview(iconStack)

        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.font = .preferredFont(forTextStyle: .body)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.numberOfLines = 0
        valueLabel.textAlignment = .right
        contentView.addSubview(valueLabel)

        let margins = contentView.layoutMarginsGuide
        let vertMargin = TableViewUtilities.vertMargin
        let labelTop = valueLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: vertMargin)
        let labelBottom = valueLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -vertMargin)
        labelBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            iconStack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            iconStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconStack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: vertMargin),
            iconStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -vertMargin),
            valueLabel.leadingAnchor.constraint(equalTo: iconStack.trailingAnchor, constant: valueSpacing),
            valueLabel.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            valueLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            labelTop, labelBottom
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with icons: [Icon], value: String, isChosen: Bool, isEnabled: Bool, stacksIcons: Bool,
                   canStackVertically: Bool = true) {
        backgroundColor = PwgColor.cellBackground
        selectionStyle = isEnabled && stacksIcons == false ? .default : .none
        accessibilityTraits = isChosen ? [.button, .selected] : .button

        // Icons, in colour when the value is kept
        iconStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for icon in icons {
            let imageView = UIImageView()
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.contentMode = .scaleAspectFit
            let isColored = isChosen && isEnabled
            switch icon {
            case .file:
                imageView.image = UIImage(systemName: "doc.richtext")
                imageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: iconSize * 0.8)
                imageView.tintColor = isColored ? PwgColor.orange : PwgColor.rightLabel
                imageView.alpha = isColored ? 1 : 0.6
            case .piwigo:
                imageView.image = isColored ? SyncMetadataIcons.piwigo : SyncMetadataIcons.greyPiwigo
                imageView.alpha = isColored ? 1 : 0.5
                imageView.layer.cornerRadius = iconSize * 0.22
                imageView.layer.masksToBounds = true
            }
            NSLayoutConstraint.activate([
                imageView.widthAnchor.constraint(equalToConstant: iconSize),
                imageView.heightAnchor.constraint(equalToConstant: iconSize)
            ])
            iconStack.addArrangedSubview(imageView)
        }
        iconCount = icons.count
        self.stacksIcons = stacksIcons
        self.canStackVertically = canStackVertically
        iconStack.axis = .horizontal

        // Value, highlighted when it is kept
        valueLabel.text = value
        valueLabel.textColor = isChosen && isEnabled ? PwgColor.leftLabel : PwgColor.rightLabel
    }

    /// Icons side by side when the value fits on one line next to them, one above the other otherwise
    private func updateIconAxis(forWidth width: CGFloat) {
        guard stacksIcons, canStackVertically, iconCount > 1, width > 0 else { return }
        let iconsWidth = CGFloat(iconCount) * iconSize + CGFloat(iconCount - 1) * iconSpacing
        let margins = contentView.directionalLayoutMargins
        let available = width - margins.leading - margins.trailing - iconsWidth - valueSpacing
        let textWidth = ((valueLabel.text ?? "") as NSString).size(withAttributes: [.font: valueLabel.font as Any]).width
        let axis: NSLayoutConstraint.Axis = ceil(textWidth) <= available ? .horizontal : .vertical
        if iconStack.axis != axis { iconStack.axis = axis }
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
                                          verticalFittingPriority: UILayoutPriority) -> CGSize {
        updateIconAxis(forWidth: targetSize.width)
        return super.systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: horizontalFittingPriority,
                                             verticalFittingPriority: verticalFittingPriority)
    }

    override func layoutSubviews() {
        updateIconAxis(forWidth: bounds.width)
        super.layoutSubviews()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        iconStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        valueLabel.text = nil
        accessibilityLabel = nil
    }

}


// MARK: - Icons
/// The icons of the file, of Piwigo and of skipping (nosign), in colour for the value kept and grey otherwise
@MainActor
enum SyncMetadataIcons
{
    enum Item {
        case file, piwigo, skip
    }

    static let piwigo = UIImage(named: "piwigo-url")

    /// The Piwigo icon without its colours
    static let greyPiwigo: UIImage? = {
        guard let image = piwigo, let input = CIImage(image: image) else { return nil }
        let filter = CIFilter.colorControls()
        filter.inputImage = input
        filter.saturation = 0
        guard let output = filter.outputImage,
              let cgImage = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: cgImage, scale: image.scale, orientation: .up)
    }()

    /// The Piwigo icon as a mask: its white ring is cut out, the rest is kept
    static let piwigoMask: UIImage? = {
        guard let image = piwigo, let input = CIImage(image: image) else { return nil }
        /// Alpha = 2 × (alpha − blue): 1 for the orange and the dark disc, 0 for the white ring
        let filter = CIFilter.colorMatrix()
        filter.inputImage = input
        filter.rVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        filter.aVector = CIVector(x: 0, y: 0, z: -2, w: 2)
        filter.biasVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cgImage = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: cgImage, scale: image.scale, orientation: .up)
    }()

    /// The icon of the file or of Piwigo as a template image, tinted by the view presenting it
    static func monochromeImage(of item: Item, size: CGFloat) -> UIImage? {
        switch item {
        case .file, .skip:
            let configuration = UIImage.SymbolConfiguration(pointSize: size * 0.8)
            return UIImage(systemName: item == .file ? "doc.richtext" : "nosign", withConfiguration: configuration)?
                .withRenderingMode(.alwaysTemplate)
        case .piwigo:
            guard let mask = piwigoMask else { return nil }
            let side = size * 0.9
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
            return renderer.image { _ in
                mask.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            }.withRenderingMode(.alwaysTemplate)
        }
    }

    /// The icons side by side in one image, drawn in their own colours
    static func image(of items: [Item], colored: Bool, size: CGFloat) -> UIImage {
        let spacing: CGFloat = 4
        let width = CGFloat(items.count) * size + CGFloat(max(items.count - 1, 0)) * spacing
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: size))
        let image = renderer.image { _ in
            for (index, item) in items.enumerated() {
                let rect = CGRect(x: CGFloat(index) * (size + spacing), y: 0, width: size, height: size)
                switch item {
                case .file, .skip:
                    let name = item == .file ? "doc.richtext" : "nosign"
                    let configuration = UIImage.SymbolConfiguration(pointSize: size * 0.8)
                    // Skipping is not a warning: the chosen Skip is drawn in the label colour, not in orange
                    let chosenColor = item == .file ? PwgColor.orange : PwgColor.leftLabel
                    let color = colored ? chosenColor : PwgColor.rightLabel
                    guard let symbol = UIImage(systemName: name, withConfiguration: configuration)?
                        .withTintColor(color, renderingMode: .alwaysOriginal) else { continue }
                    let scale = min(size / symbol.size.width, size / symbol.size.height, 1)
                    let symbolSize = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                    let origin = CGPoint(x: rect.midX - symbolSize.width / 2, y: rect.midY - symbolSize.height / 2)
                    symbol.draw(in: CGRect(origin: origin, size: symbolSize), blendMode: .normal, alpha: colored ? 1 : 0.6)
                case .piwigo:
                    guard let icon = colored ? piwigo : greyPiwigo else { continue }
                    UIGraphicsGetCurrentContext()?.saveGState()
                    UIBezierPath(roundedRect: rect, cornerRadius: size * 0.22).addClip()
                    icon.draw(in: rect, blendMode: .normal, alpha: colored ? 1 : 0.5)
                    UIGraphicsGetCurrentContext()?.restoreGState()
                }
            }
        }
        return image.withRenderingMode(.alwaysOriginal)
    }
}


// MARK: - Rule Cell
/// The rule applied to a property of every photo of the selection: a segmented control of icons,
/// as large as the one of Settings › Rename File, the icons of the rule chosen being in colour
final class SyncMetadataRuleCell: UITableViewCell
{
    struct Segment {
        let icons: [SyncMetadataIcons.Item]
        /// Read by VoiceOver
        let label: String
    }

    private let segmentedControl = UISegmentedControl()
    private var segmentHeight: NSLayoutConstraint!
    private var segments = [Segment]()
    private var onChange: ((Int) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        segmentedControl.addTarget(self, action: #selector(segmentDidChange), for: .valueChanged)
        contentView.addSubview(segmentedControl)
        let margins = contentView.layoutMarginsGuide
        let vertMargin = TableViewUtilities.vertMargin
        segmentHeight = segmentedControl.heightAnchor.constraint(equalToConstant: 32)
        let bottom = segmentedControl.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -vertMargin)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            segmentedControl.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            segmentedControl.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            segmentedControl.topAnchor.constraint(equalTo: contentView.topAnchor, constant: vertMargin),
            bottom, segmentHeight
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with segments: [Segment], selectedIndex: Int, onChange: @escaping (Int) -> Void) {
        backgroundColor = PwgColor.cellBackground
        // Height of the case selector of Settings › Rename File
        let font = UIFont.preferredFont(forTextStyle: .body)
        segmentHeight.constant = font.lineHeight + TableViewUtilities.vertMargin
        self.segments = segments
        segmentedControl.removeAllSegments()
        for index in segments.indices {
            segmentedControl.insertSegment(with: UIImage(), at: index, animated: false)
        }
        segmentedControl.selectedSegmentIndex = selectedIndex
        updateImages()
        self.onChange = onChange
    }

    /// The icons follow the size of the text
    private func updateImages() {
        let size = UIFontMetrics(forTextStyle: .body).scaledValue(for: 22)
        for (index, segment) in segments.enumerated() {
            let image = SyncMetadataIcons.image(of: segment.icons, colored: index == segmentedControl.selectedSegmentIndex,
                                                size: size)
            image.accessibilityLabel = segment.label
            segmentedControl.setImage(image, forSegmentAt: index)
        }
    }

    @objc private func segmentDidChange() {
        updateImages()
        onChange?(segmentedControl.selectedSegmentIndex)
    }
}


// MARK: - Photos and Files
/// What is needed to read and replace the file of a photo, taken from its managed object on the main thread
struct SyncMetadataSource: Sendable {
    let imageID: Int64
    let fileName: String
    let serverID: String?
    /// Files in cache, from the largest to the smallest
    let cachedURLs: [URL]
    /// The original: the URL of the full resolution, or the one for downloading (since Piwigo 14)
    let originalURL: URL?
    /// Bytes
    let fileSize: Int64
    let canWriteFile: Bool

    @MainActor
    init(_ image: Image) {
        imageID = image.pwgID
        fileName = image.fileName
        serverID = image.server?.uuid
        cachedURLs = pwgImageSize.allCases.sorted { $0.rawValue > $1.rawValue }.compactMap { image.cacheURL(ofSize: $0) }
        let fullResURL = (image.fullRes?.url as URL?).flatMap { $0.absoluteString.isEmpty ? nil : $0 }
        originalURL = fullResURL ?? (image.downloadUrl as URL?)
        fileSize = image.fileSize
        canWriteFile = image.isVideo == false && image.isPDF == false && image.fileName.isEmpty == false
            && ImagePropertiesWriter.canWriteProperties(inFileWithExtension: URL(fileURLWithPath: image.fileName).pathExtension)
    }
}

/// A photo read: the properties held by Piwigo compared with those of its file
struct SyncMetadataItem: Sendable {
    let source: SyncMetadataSource
    let info: ImageGetInfo
    let comparison: MetadataSyncComparison
    var imageID: Int64 { source.imageID }
    var canWriteFile: Bool { source.canWriteFile }
}

enum SyncMetadataFiles
{
    /// Retrieves the properties of several photos held by Piwigo with pwg.images.getList (since Piwigo 17).
    /// - Returns: the properties by image ID, without those of the photos which must be retrieved one by one, i.e. all
    /// photos before Piwigo 17 or if the request failed, and those left out by the server (e.g. deleted since).
    @concurrent
    static func infos(ofImagesWithIDs imageIDs: [Int64]) async -> [Int64: ImageGetInfo] {
        let maxNberOfImages = ImagesSetInfoRequest.maxNberOfImages
        guard maxNberOfImages > 1, imageIDs.count > 1 else { return [:] }
        var infos = [Int64: ImageGetInfo]()
        for start in stride(from: 0, to: imageIDs.count, by: maxNberOfImages) {
            let nextIDs = Array(imageIDs[start..<min(start + maxNberOfImages, imageIDs.count)])
            guard let imagesData = try? await JSONManager.shared.getInfos(forIDs: nextIDs, content: .all) else { break }
            for var imageData in imagesData {
                guard let imageID = imageData.id else { continue }
                // Same default values as with pwg.images.getInfo
                imageData.fixingUnknowns()
                infos[imageID] = imageData
            }
        }
        return infos
    }

    /// Reads the properties of the photo held by Piwigo, unless they are already known, and those of its file
    @concurrent
    static func item(for source: SyncMetadataSource, info knownInfo: ImageGetInfo?, existingTags: [String],
                     canCreateTags: Bool) async -> Result<SyncMetadataItem, any Error> {
        do {
            let info: ImageGetInfo
            if let knownInfo {
                info = knownInfo
            } else {
                info = try await JSONManager.shared.getInfos(forID: source.imageID)
            }
            let fileProperties = try await properties(of: source, fileSize: 1024 * (info.fileSize ?? 0))
            // getInfos replaces a missing date by the placeholder of unknown dates: dates before 8 January 1900 are no date
            var dateCreated = info.dateCreated ?? ""
            if DateUtilities.timeInterval(from: dateCreated) == nil { dateCreated = "" }
            let piwigo = PiwigoImageProperties(
                title: info.title?.utf8mb4Encoded ?? "", author: info.author?.utf8mb4Encoded ?? "",
                comment: (info.commentRaw ?? info.comment)?.utf8mb4Encoded ?? "", dateCreated: dateCreated,
                tags: (info.tags ?? []).compactMap { $0.name?.utf8mb4Encoded }, fileName: info.fileName ?? source.fileName,
                location: info.storedLocation)
            let comparison = MetadataSyncComparison(file: fileProperties, piwigo: piwigo,
                                                    existingTags: existingTags, canCreateTags: canCreateTags,
                                                    comparesLocation: ImagesSetInfoRequest.canSetLocation)
            let fileSize = info.fileSize.map { 1024 * $0 } ?? source.fileSize
            let updatedSource = SyncMetadataSource(source, fileSize: fileSize)
            return .success(SyncMetadataItem(source: updatedSource, info: info, comparison: comparison))
        } catch {
            return .failure(error)
        }
    }

    /// The properties of the first file in cache holding metadata, i.e. generally the previewed one.
    /// The original is downloaded when no file in cache has metadata: the server may strip those of small sizes.
    @concurrent
    static func properties(of source: SyncMetadataSource, fileSize: Int64) async throws -> ImageFileProperties {
        for url in source.cachedURLs where FileManager.default.fileExists(atPath: url.path) {
            if ImageMetadata.read(in: [url]).isEmpty == false {
                return ImageFilePropertiesReader.read(from: url) ?? ImageFileProperties()
            }
        }
        let originalURL = try await original(of: source, fileSize: fileSize, progress: nil)
        return ImageFilePropertiesReader.read(from: originalURL) ?? ImageFileProperties()
    }

    /// The original file, from the cache if it is there
    @concurrent
    static func original(of source: SyncMetadataSource, fileSize: Int64,
                         progress: (@Sendable (Float) -> Void)?) async throws -> URL {
        guard let serverID = source.serverID, let imageURL = source.originalURL
        else { throw PwgKitError.failedToPrepareDownload }
        let imageID = source.imageID
        return try await withCheckedThrowingContinuation { continuation in
            Task {
                await ImageDownloader.shared.getImage(withID: imageID, ofSize: .fullRes, type: .album, atURL: imageURL,
                                                      fromServer: serverID, fileSize: fileSize) { fraction in
                    progress?(fraction)
                } completion: { fileURL in
                    continuation.resume(returning: fileURL)
                } failure: { error in
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Writes the changes in a copy of the original and replaces the file of the image on the server.
    /// The properties held by Piwigo, already set, are sent again so that they win over the metadata of the new file.
    /// - Returns: the data of the image after the replacement
    @concurrent
    static func replaceFile(of source: SyncMetadataSource, with changes: ImageFilePropertyChanges, albumID: Int32,
                            progress: @escaping @Sendable (Float) -> Void) async throws -> ImageGetInfo {
        return try await replaceFile(of: source, albumID: albumID, progress: progress) { sourceURL, modifiedURL in
            try ImagePropertiesWriter.write(changes, from: sourceURL, to: modifiedURL)
        }
    }

    /// Writes a copy of the original with `write(source, destination)` and replaces the file of the image on the server.
    /// Used for syncing the properties and, before Piwigo 17, for adding or adjusting the location of a photo.
    /// Since Piwigo 17, the location known by the server wins over the one of the file, which may be older
    /// since the location is then changed without replacing the file.
    /// - Returns: the data of the image after the replacement
    @concurrent
    static func replaceFile(of source: SyncMetadataSource, albumID: Int32,
                            progress: @escaping @Sendable (Float) -> Void,
                            writing write: @escaping @Sendable (URL, URL) throws -> Void) async throws -> ImageGetInfo {
        // Properties set by the user, and an album containing the image (the Community plugin needs it)
        let info = try await JSONManager.shared.getInfos(forID: source.imageID)
        let albumIDs = (info.categories ?? []).compactMap(\.id)
        let replacementAlbumID = albumID > 0 && (albumIDs.isEmpty || albumIDs.contains(albumID))
            ? albumID : (albumIDs.first ?? albumID)
        guard replacementAlbumID > 0 else { throw PwgKitError.missingAlbumData }
        let fileName = info.fileName ?? source.fileName

        // Copy of the original with the new properties
        let workDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: workDirectory) }
        let cachedURL = try await original(of: source, fileSize: source.fileSize) { progress(0.4 * $0) }
        let sourceDirectory = workDirectory.appendingPathComponent("source")
        let modifiedDirectory = workDirectory.appendingPathComponent("modified")
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: modifiedDirectory, withIntermediateDirectories: true)
        let sourceURL = sourceDirectory.appendingPathComponent(fileName)
        let modifiedURL = modifiedDirectory.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: cachedURL, to: sourceURL)
        try write(sourceURL, modifiedURL)
        let modifiedMD5 = try Data(contentsOf: modifiedURL, options: .alwaysMapped).MD5checksum
        progress(0.45)

        // Replace the file on the server
        let replacement = ImageFileReplacement(
            imageID: source.imageID, albumID: replacementAlbumID, fileURL: modifiedURL, fileName: fileName,
            title: info.title ?? "", author: info.author ?? "", comment: info.commentRaw ?? info.comment ?? "",
            dateCreated: info.dateCreated ?? "", privacyLevel: info.privacyLevel?.stringValue ?? "0",
            tagIDs: (info.tags ?? []).compactMap { $0.id?.int64Value }.map(String.init).joined(separator: ","))
        var uploadError: PwgKitError?
        do throws(PwgKitError) {
            try await ImageFileReplacer.replace(with: replacement) { progress(0.45 + 0.5 * $0) }
        } catch {
            /// The server may have processed the file although its reply is unusable: the checksum tells.
            uploadError = error
        }

        // Image data after the replacement
        let fetchedInfo = try? await JSONManager.shared.getInfos(forID: source.imageID)
        if let uploadError, fetchedInfo?.md5checksum != modifiedMD5 { throw uploadError }
        guard let newInfo = fetchedInfo else { throw PwgKitError.fetchImageFailed }

        // The server read the location of the new file: set again the one it knew, or remove it if it knew none
        guard ImagesSetInfoRequest.canSetLocation,
              ImageLocation.areSame(info.storedLocation, newInfo.storedLocation) == false
        else { return newInfo }
        let params = info.storedLocation.map({
            ImagesSetInfoRequest.locationParams(latitude: $0.latitude, longitude: $0.longitude)
        }) ?? ImagesSetInfoRequest.removeLocationParams
        /// The file is replaced whatever happens: the cache must be updated with what the server holds
        try? await JSONManager.shared.setInfos(with: ImagesSetInfoRequest(imageIDs: [source.imageID], params: params))
        return (try? await JSONManager.shared.getInfos(forID: source.imageID)) ?? newInfo
    }
}

extension SyncMetadataSource {
    /// The same source with the size of the file known by the server
    init(_ source: SyncMetadataSource, fileSize: Int64) {
        imageID = source.imageID
        fileName = source.fileName
        serverID = source.serverID
        cachedURLs = source.cachedURLs
        originalURL = source.originalURL
        self.fileSize = fileSize
        canWriteFile = source.canWriteFile
    }
}
