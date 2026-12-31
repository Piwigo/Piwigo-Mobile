//
//  HTMLDescriptionConverter.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 31/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import CoreData
import Foundation
import UIKit

/// Objects having a description
public protocol DescribedObject: NSManagedObject {
    var commentStr: String { get }
    var commentHTML: NSAttributedString { get set }
}

extension Album: DescribedObject {}
extension Image: DescribedObject {}


/**
 Creates the HTML version of the descriptions and stores it in cache.

 The HTML importer of NSAttributedString must be called on the main thread and runs the main run loop.
 The conversions are therefore performed neither during the imports, which are performed in the background,
 nor when a view asks for a description, but one after the other in a separate main-actor task.
 */
@MainActor
public final class HTMLDescriptionConverter {
    
    public static let shared = HTMLDescriptionConverter()
    
    private struct Request {
        let objectID: NSManagedObjectID
        let context: NSManagedObjectContext
        var completions: [@MainActor () -> Void]
    }
    
    private var requests = [Request]()
    private var isConverting = false
    
    /// Descriptions without text (e.g. only an image), which are not converted again during the session
    private var failedDescriptions = Set<String>()
    
    /// Is the HTML version of the description missing?
    public func isConversionNeeded(for object: some DescribedObject) -> Bool {
        return object.commentHTML.length == 0
            && object.commentStr.containsHTML
            && failedDescriptions.contains(object.commentStr) == false
    }
    
    /// Requests the conversion of the description of an object of the main context.
    /// - Parameter completion: called once the conversion was attempted, not called if the object was deleted.
    public func convertDescription(of object: some DescribedObject,
                                   completion: (@MainActor () -> Void)? = nil) {
        guard let context = object.managedObjectContext else { return }
        let completions = completion.map { [$0] } ?? []
        if let index = requests.firstIndex(where: { $0.objectID == object.objectID }) {
            requests[index].completions += completions
            return
        }
        requests.append(Request(objectID: object.objectID, context: context, completions: completions))
        
        guard isConverting == false else { return }
        isConverting = true
        Task { await self.performConversions() }
    }
    
    private func performConversions() async {
        var contexts = Set<NSManagedObjectContext>()
        while requests.isEmpty == false {
            let request = requests.removeFirst()
            if let object = try? request.context.existingObject(with: request.objectID) as? any DescribedObject {
                convert(object)
                contexts.insert(request.context)
                request.completions.forEach { $0() }
            }
            // Let the interface breathe
            await Task.yield()
        }
        isConverting = false
        contexts.forEach { $0.saveIfNeeded() }
    }
    
    private func convert(_ object: any DescribedObject) {
        guard isConversionNeeded(for: object) else { return }
        let description = object.commentStr
        var html = description.attributedHTML
        if html.length == 0, description.isHTMLDocument == false {
            // Never present HTML tags
            let text = description.withoutHTMLTags
            if text.isEmpty == false {
                html = NSAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
            }
        }
        guard html.length != 0 else {
            failedDescriptions.insert(description)
            return
        }
        // The run loop did run during the conversion: was the object deleted or modified?
        guard object.managedObjectContext != nil, object.isDeleted == false,
              object.commentStr == description
        else { return }
        object.commentHTML = html
    }
}
