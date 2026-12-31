//
//  String+AppTools.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 25/12/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit

extension String
{
    // MARK: - HTML Conversion
    public var attributedPlain: NSAttributedString {
        // Remove any white space or newline located at the beginning or end
        // and then spaces located at the beginning or end of each line
        /// CR+LF is replaced first because it would be counted as two line breaks.
        let trimmedText = self.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .joined(separator: "\n")
        
        // Check provided string
        guard trimmedText.isEmpty == false
        else { return NSAttributedString() }
        
        // Return attributed string
        return NSAttributedString(string: trimmedText)
    }
    
    /// HTML tags which may be found in descriptions
    /// Attributes must have the form name="value" so that texts such as "a <b and c> d" are not taken for HTML.
    private static let htmlTagRegex: NSRegularExpression? = {
        let tags = "a|abbr|address|article|b|big|blockquote|br|center|cite|code|dd|del|div|dl|dt|em|figcaption|figure|font|footer|h[1-6]|header|hr|i|img|ins|li|mark|ol|p|pre|q|s|section|small|span|strike|strong|sub|sup|table|tbody|td|tfoot|th|thead|tr|tt|u|ul"
        let attribute = "\\s+[a-z][\\w:-]*\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s\"'<>]+)"
        return try? NSRegularExpression(pattern: "</?(?:\(tags))(?:\(attribute))*\\s*/?>", options: .caseInsensitive)
    }()
    
    /// Is the string an HTML document or does it contain HTML tags?
    /// Piwigo includes descriptions in web pages, so they usually are HTML fragments.
    public var containsHTML: Bool {
        guard self.contains("<") else { return false }
        if isHTMLDocument { return true }
        let wholeRange = NSRange(self.startIndex..., in: self)
        return Self.htmlTagRegex?.firstMatch(in: self, range: wholeRange) != nil
    }
    
    /// Is the string a complete HTML document?
    public var isHTMLDocument: Bool {
        let lowerCaseText = self.lowercased()
        if lowerCaseText.hasPrefix("<!doctype html") ||
            lowerCaseText.hasPrefix("<html") ||
            (lowerCaseText.contains("<html") && lowerCaseText.contains("</html>")) {
            return true
        }
        return false
    }
    
    /// Text without HTML tags, for descriptions which cannot be converted
    var withoutHTMLTags: String {
        let wholeRange = NSRange(self.startIndex..., in: self)
        let text = Self.htmlTagRegex?.stringByReplacingMatches(in: self, range: wholeRange, withTemplate: " ") ?? self
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    /// Removes what the HTML importer would download: it loads images, style sheets, etc. synchronously
    /// and would block the main thread until the server responds. Embedded data are kept.
    var withoutRemoteResources: String {
        guard let chunkRegex = try? NSRegularExpression(pattern: "<style\\b[^>]*>[\\s\\S]*?</style>|<[a-z][^<>]*>",
                                                        options: .caseInsensitive)
        else { return self }
        let resourceTag = "^<(?:img|picture|source|iframe|frame|embed|object|video|audio|link|script|input)\\b"
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        var result = self
        for match in chunkRegex.matches(in: self, range: NSRange(self.startIndex..., in: self)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            var chunk = String(result[range])
            if chunk.range(of: resourceTag, options: options) != nil {
                let hasEmbeddedData = chunk.range(of: "\\ssrc\\s*=\\s*[\"']?data:", options: options) != nil
                if hasEmbeddedData == false {
                    chunk = ""
                }
                else {
                    // e.g. srcset="https://…"
                    chunk = chunk.replacingOccurrences(of: "\\ssrcset\\s*=\\s*(?:\"[^\"]*\"|'[^']*')", with: "", options: options)
                }
            }
            else {
                chunk = chunk
                    .replacingOccurrences(of: "@import[^;]*;", with: "", options: options)
                    .replacingOccurrences(of: "url\\(\\s*(?![\"'\\s]*data:)[^)]*\\)", with: "none", options: options)
                    .replacingOccurrences(of: "\\sbackground\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s>]+)", with: "", options: options)
            }
            result.replaceSubrange(range, with: chunk)
        }
        return result
    }
    
    /// The HTML importer relies on the main thread: called from another thread, it waits for it or crashes.
    /// It also runs the main run loop, so it must not be called while cells or views are being configured
    /// or laid out: use HTMLDescriptionConverter in that case.
    @MainActor
    public var attributedHTML: NSAttributedString {
        // Remove any white space or newline located at the beginning or end
        let trimmedText = self.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Check provided string
        guard trimmedText.isEmpty == false
        else { return NSAttributedString() }
        
        // Detect if its contains HTML text
        guard trimmedText.containsHTML
        else { return NSAttributedString() }
        
        // Convert string to data
        guard let data = trimmedText.withoutRemoteResources.data(using: .utf8)
        else { return NSAttributedString() }
        
        // Decode HTML if possible
        let options: [NSAttributedString.DocumentReadingOptionKey : Any] = [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue
        ]
        guard let attributed = try? NSMutableAttributedString(
            data: data, options: options, documentAttributes: nil)
        else { return NSAttributedString() }
        
        // Replace default HTML font if not specified
        if trimmedText.contains("font-family") == false {
            let systemFont = UIFont.preferredFont(forTextStyle: .body)
            let wholeRange = NSRange(location: 0, length: attributed.length)
            attributed.enumerateAttribute(.font, in: wholeRange) { font, range, _ in
                if let currentFont = font as? UIFont {
                    // Preserve bold and italic traits
                    var traits: UIFontDescriptor.SymbolicTraits = []
                    if currentFont.fontDescriptor.symbolicTraits.contains(.traitBold) {
                        traits.insert(.traitBold)
                    }
                    if currentFont.fontDescriptor.symbolicTraits.contains(.traitItalic) {
                        traits.insert(.traitItalic)
                    }
                    // Preserve font size
                    let newFontDescriptor = systemFont.fontDescriptor.withSymbolicTraits(traits) ?? systemFont.fontDescriptor
                    let replacementFont = UIFont(descriptor: newFontDescriptor, size: currentFont.pointSize)
                    // Apply font
                    attributed.addAttribute(.font, value: replacementFont, range: range)
                }
            }
        }

        // Removes superfluous line feed
        while !attributed.string.isEmpty
                && CharacterSet.newlines.contains(attributed.string.unicodeScalars.last!) {
            attributed.deleteCharacters(in: NSRange(location: attributed.length - 1, length: 1))
        }

        return attributed
    }
}
