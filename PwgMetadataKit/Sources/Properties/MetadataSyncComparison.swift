//
//  MetadataSyncComparison.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 26/11/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Compares the properties of a photo held by Piwigo with the ones written in its file, proposes which value
//  to keep for each of them, and tells what must change on each side: the Sync Metadata command.
//

import Foundation

// MARK: - Piwigo Properties
/// The properties of an image held by the Piwigo database
public struct PiwigoImageProperties: Sendable, Equatable {
    public var title: String
    public var author: String
    /// The description, which may contain HTML
    public var comment: String
    /// "yyyy-MM-dd HH:mm:ss", empty if unknown
    public var dateCreated: String
    /// Names of the tags of the image
    public var tags: [String]
    /// Name of the file on the server: a title equal to it without its extension is the default title, not a title
    public var fileName: String
    /// nil if the image has no location
    public var location: ImageLocation?

    public init(title: String, author: String, comment: String, dateCreated: String, tags: [String], fileName: String,
                location: ImageLocation? = nil) {
        self.title = title
        self.author = author
        self.comment = comment
        self.dateCreated = dateCreated
        self.tags = tags
        self.fileName = fileName
        self.location = location
    }
}

/// The properties to change in the Piwigo database: nil leaves a property as it is
public struct PiwigoPropertyChanges: Sendable, Equatable {
    public var title: String?
    public var author: String?
    public var comment: String?
    /// "yyyy-MM-dd HH:mm:ss"
    public var dateCreated: String?
    /// Names of all the tags of the image after the change, the existing tags spelled as on the server
    public var tags: [String]?
    /// Names of the tags to create on the server before assigning them
    public var tagsToCreate: [String] = []
    /// Since Piwigo 17
    public var location: ImageLocationChange?

    public init() {}

    public var isEmpty: Bool {
        return title == nil && author == nil && comment == nil && dateCreated == nil && tags == nil
            && location == nil
    }
}


// MARK: - Comparison
public struct MetadataSyncComparison: Sendable
{
    public enum Property: CaseIterable, Sendable {
        case title, author, caption, dateTaken, tags, location
    }

    /// The value kept for a property
    public enum Choice: Sendable, Equatable {
        /// Both sides are left as they are
        case skip
        /// The value of the file, copied to Piwigo
        case file
        /// The value of Piwigo, written to the file
        case piwigo
        /// Tags only: the union of both lists, on both sides
        case both
    }

    /// The rule applied to a property of every photo of a selection
    public enum BatchRule: Sendable, Equatable {
        case file, piwigo, fillEmpty, both, skip
    }

    public struct Row: Sendable, Equatable {
        public let property: Property
        /// Values as presented, nil when empty
        public let fileValue: String?
        public let piwigoValue: String?
        /// Nothing to do: both sides hold the same value
        public let isIdentical: Bool
        public let defaultChoice: Choice
    }

    public let file: ImageFileProperties
    public let piwigo: PiwigoImageProperties
    public let canCreateTags: Bool
    public private(set) var rows = [Row]()

    // Tags
    /// The keywords of the file, spelled as the existing tag they match when there is one
    public private(set) var fileTags = [String]()
    /// Keywords of the file which match no tag of the server
    public private(set) var unknownKeywords = [String]()
    /// Unknown keywords which the user may not create: they stay in the file only
    public var lockedKeywords: [String] { canCreateTags ? [] : unknownKeywords }

    /// - Parameters:
    ///   - existingTags: names of all the tags of the server
    ///   - canCreateTags: false for the users who are not administrators
    ///   - comparesLocation: false if the server cannot change the location, which then has no row
    public init(file: ImageFileProperties, piwigo: PiwigoImageProperties, existingTags: [String], canCreateTags: Bool,
                comparesLocation: Bool = false) {
        self.file = file
        self.piwigo = piwigo
        self.canCreateTags = canCreateTags

        // Keywords matched with the tags of the server, whatever their case and accents
        let tagsByKey = Dictionary(existingTags.map { (Self.key($0), $0) }, uniquingKeysWith: { first, _ in first })
        for keyword in file.keywords {
            if let tag = tagsByKey[Self.key(keyword)] {
                fileTags.append(tag)
            } else {
                fileTags.append(keyword)
                unknownKeywords.append(keyword)
            }
        }

        rows = [
            Self.textRow(.title, file: file.title, piwigo: piwigoTitle),
            Self.textRow(.author, file: file.author, piwigo: Self.cleaned(piwigo.author)),
            Self.textRow(.caption, file: file.caption, piwigo: piwigoCaption),
            dateRow(),
            tagsRow()
        ]
        if comparesLocation { rows.append(locationRow()) }
    }

    public func row(_ property: Property) -> Row {
        return rows.first(where: { $0.property == property })!
    }

    /// True when at least one property differs
    public var hasDifferences: Bool {
        return rows.contains(where: { $0.isIdentical == false })
    }


    // MARK: - Piwigo Values
    /// The title, empty when it is the default one, i.e. the name of the file without its extension
    var piwigoTitle: String? {
        guard let title = Self.cleaned(piwigo.title) else { return nil }
        let baseName = (piwigo.fileName as NSString).deletingPathExtension
        return title == baseName || title == piwigo.fileName ? nil : title
    }

    /// The description as plain text
    var piwigoCaption: String? {
        return Self.cleaned(Self.plainText(fromHTML: piwigo.comment))
    }

    var piwigoDate: ImageFileDateTime? {
        return ImageFileDateTime(piwigo: piwigo.dateCreated)
    }

    /// Tags of the image which are not keywords of the file
    private var piwigoTagsMissingInFile: [String] {
        let fileKeys = Set(fileTags.map(Self.key))
        return piwigo.tags.filter { fileKeys.contains(Self.key($0)) == false }
    }


    // MARK: - Rows
    private static func textRow(_ property: Property, file: String?, piwigo: String?) -> Row {
        let isIdentical = file == piwigo
        return Row(property: property, fileValue: file, piwigoValue: piwigo, isIdentical: isIdentical,
                   defaultChoice: defaultChoice(isIdentical: isIdentical, fileIsEmpty: file == nil, piwigoIsEmpty: piwigo == nil))
    }

    /// Piwigo read the date from the file at upload: its value wins when both are set
    private func dateRow() -> Row {
        let fileDate = file.dateTaken, piwigoDate = piwigoDate
        let isIdentical: Bool
        if let fileDate, let piwigoDate { isIdentical = fileDate.isSameLocalTime(as: piwigoDate) }
        else { isIdentical = fileDate == nil && piwigoDate == nil }
        return Row(property: .dateTaken, fileValue: fileDate?.piwigoText, piwigoValue: piwigoDate?.piwigoText,
                   isIdentical: isIdentical,
                   defaultChoice: Self.defaultChoice(isIdentical: isIdentical, fileIsEmpty: fileDate == nil,
                                                     piwigoIsEmpty: piwigoDate == nil))
    }

    /// The keywords which the user may not create as tags are not differences: nothing can be done about them
    private func tagsRow() -> Row {
        let comparableFileKeys = Set(fileTags.filter { lockedKeywords.contains($0) == false }.map(Self.key))
        let piwigoKeys = Set(piwigo.tags.map(Self.key))
        let isIdentical = comparableFileKeys == piwigoKeys
        let fileIsEmpty = fileTags.isEmpty, piwigoIsEmpty = piwigo.tags.isEmpty
        let choice: Choice = isIdentical ? .skip : (fileIsEmpty ? .piwigo : (piwigoIsEmpty ? .file : .both))
        return Row(property: .tags,
                   fileValue: fileIsEmpty ? nil : fileTags.joined(separator: ", "),
                   piwigoValue: piwigoIsEmpty ? nil : piwigo.tags.joined(separator: ", "),
                   isIdentical: isIdentical, defaultChoice: choice)
    }

    /// A location missing in Piwigo may have been removed on purpose, e.g. for privacy: the one of the file
    /// is copied only if the user chooses so
    private func locationRow() -> Row {
        let isIdentical: Bool
        if let fileLocation = file.location, let piwigoLocation = piwigo.location {
            isIdentical = fileLocation.isSameWithinGpsAccuracy(as: piwigoLocation)
        } else {
            isIdentical = file.location == nil && piwigo.location == nil
        }
        return Row(property: .location, fileValue: file.location?.text, piwigoValue: piwigo.location?.text,
                   isIdentical: isIdentical, defaultChoice: isIdentical || piwigo.location == nil ? .skip : .piwigo)
    }

    private static func defaultChoice(isIdentical: Bool, fileIsEmpty: Bool, piwigoIsEmpty: Bool) -> Choice {
        if isIdentical { return .skip }
        if piwigoIsEmpty { return .file }
        return .piwigo
    }


    // MARK: - Choices
    /// The choice for a photo of a selection to which a rule is applied
    public func choice(for property: Property, applying rule: BatchRule) -> Choice {
        let row = row(property)
        guard row.isIdentical == false else { return .skip }
        switch rule {
        case .skip:
            return .skip
        case .file:
            return .file
        case .piwigo:
            return .piwigo
        case .both:
            return property == .tags ? .both : .skip
        case .fillEmpty:
            if row.piwigoValue == nil, row.fileValue != nil { return .file }
            if row.fileValue == nil, row.piwigoValue != nil { return .piwigo }
            return .skip
        }
    }

    /// Changing the tags of the file with this choice removes keywords which cannot become tags
    public func removesLockedKeywords(with choice: Choice) -> Bool {
        return choice == .piwigo && lockedKeywords.isEmpty == false
    }

    /// The tags of Piwigo which this choice removes from the image
    public func tagsRemovedFromPiwigo(with choice: Choice) -> [String] {
        guard row(.tags).isIdentical == false, choice == .file else { return [] }
        let kept = Set(fileTags.filter { lockedKeywords.contains($0) == false }.map(Self.key))
        return piwigo.tags.filter { kept.contains(Self.key($0)) == false }
    }

    /// The keywords of the file which this choice removes from the file
    public func keywordsRemovedFromFile(with choice: Choice) -> [String] {
        guard row(.tags).isIdentical == false, choice == .piwigo else { return [] }
        let kept = Set(piwigo.tags.map(Self.key))
        return fileTags.filter { kept.contains(Self.key($0)) == false }
    }


    // MARK: - Changes
    /// What to write in the file for the choices made
    public func fileChanges(for choices: [Property: Choice]) -> ImageFilePropertyChanges {
        var changes = ImageFilePropertyChanges()
        for row in rows where row.isIdentical == false {
            let choice = choices[row.property] ?? .skip
            switch row.property {
            case .title:
                if choice == .piwigo { changes.title = piwigoTitle ?? "" }
            case .author:
                if choice == .piwigo { changes.author = Self.cleaned(piwigo.author) ?? "" }
            case .caption:
                if choice == .piwigo { changes.caption = piwigoCaption ?? "" }
            case .dateTaken:
                if choice == .piwigo, let piwigoDate { changes.dateTaken = piwigoDate }
            case .tags:
                switch choice {
                case .piwigo:
                    changes.keywords = piwigo.tags
                case .both:
                    let union = piwigo.tags + fileTags.filter { tag in
                        piwigo.tags.contains(where: { Self.key($0) == Self.key(tag) }) == false
                    }
                    if Set(union.map(Self.key)) != Set(fileTags.map(Self.key)) { changes.keywords = union }
                default:
                    break
                }
            case .location:
                if choice == .piwigo { changes.location = piwigo.location.map { .set($0) } ?? .remove }
            }
        }
        return changes
    }

    /// What to change in the Piwigo database for the choices made
    public func piwigoChanges(for choices: [Property: Choice]) -> PiwigoPropertyChanges {
        var changes = PiwigoPropertyChanges()
        for row in rows where row.isIdentical == false {
            let choice = choices[row.property] ?? .skip
            switch row.property {
            case .title:
                if choice == .file { changes.title = file.title ?? "" }
            case .author:
                if choice == .file { changes.author = file.author ?? "" }
            case .caption:
                if choice == .file { changes.comment = file.caption ?? "" }
            case .dateTaken:
                // A file without date removes the date of Piwigo (an empty date_creation sets it to NULL)
                if choice == .file { changes.dateCreated = file.dateTaken?.piwigoText ?? "" }
            case .tags:
                let allowed = fileTags.filter { lockedKeywords.contains($0) == false }
                let tags: [String]
                switch choice {
                case .file: tags = allowed
                case .both: tags = piwigo.tags + allowed.filter { tag in
                    piwigo.tags.contains(where: { Self.key($0) == Self.key(tag) }) == false }
                default: continue
                }
                guard Set(tags.map(Self.key)) != Set(piwigo.tags.map(Self.key)) else { continue }
                changes.tags = tags
                changes.tagsToCreate = canCreateTags ? unknownKeywords.filter { tags.contains($0) } : []
            case .location:
                if choice == .file { changes.location = file.location.map { .set($0) } ?? .remove }
            }
        }
        return changes
    }


    // MARK: - Utilities
    /// Key comparing names whatever their case and accents
    public static func key(_ text: String) -> String {
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    static func cleaned(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), text.isEmpty == false else { return nil }
        return text
    }

    /// Plain text of a description which may contain HTML: line breaks kept, tags removed, entities decoded
    static func plainText(fromHTML html: String) -> String {
        guard html.contains("<") || html.contains("&") else { return html }
        var text = html.replacingOccurrences(of: #"(?i)<br\s*/?>|</p>\s*<p[^>]*>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        /// "&amp;" last, so that "&amp;lt;" gives "&lt;"
        let entities = [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")]
        for (entity, character) in entities { text = text.replacingOccurrences(of: entity, with: character) }
        return text
    }
}
