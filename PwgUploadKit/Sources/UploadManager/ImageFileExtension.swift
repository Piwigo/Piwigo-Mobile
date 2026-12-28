//
//  ImageFileExtension.swift
//  PwgUploadKit
//
//  Created by Eddy Lelièvre-Berna on 28/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Corrects the extension of a file name which does not match the content of the image file.
///
/// Photos keeps the name of the original file when a photo is edited, but may store the edited version
/// in another format, e.g. IMG_0001.PNG containing a JPEG image. The Piwigo server refuses such a file.
enum ImageFileExtension {
    
    /// Formats which are identified without ambiguity from the content of the file.
    /// RAW files are for example based on the TIFF format, which is therefore not listed.
    private static let knownTypes: [UTType] = [.jpeg, .png, .heic, .heif, .gif, .webP]
    
    /// Returns the file name with the extension corrected if needed, in the same letter case.
    static func correctedName(_ fileName: String, forFileAt fileURL: URL) -> String {
        // Get the type corresponding to the extension
        let fileExt = URL(fileURLWithPath: fileName).pathExtension
        guard fileExt.isEmpty == false,
              let typeOfName = UTType(filenameExtension: fileExt), typeOfName.isDynamic == false
        else { return fileName }
        
        // Get the type of the content
        let options = [kCGImageSourceShouldCache : false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, options),
              let identifier = CGImageSourceGetType(source) as String?,
              let typeOfContent = knownTypes.first(where: { $0.identifier == identifier }),
              let newExt = typeOfContent.preferredFilenameExtension
        else { return fileName }
        
        // Do they match?
        /// - HEIC images are HEIF images
        /// - MPO files contain several JPEG images
        let heifTypes: Set<UTType> = [.heic, .heif]
        if typeOfName == typeOfContent
            || (heifTypes.contains(typeOfName) && heifTypes.contains(typeOfContent))
            || (fileExt.lowercased() == "mpo" && typeOfContent == .jpeg) {
            return fileName
        }
        
        // Replace the extension
        let isUppercase = fileExt == fileExt.uppercased()
        return String(fileName.dropLast(fileExt.count)) + (isUppercase ? newExt.uppercased() : newExt)
    }
}
