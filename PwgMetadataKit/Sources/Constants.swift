//
//  Constants.swift
//  PwgMetadataKit
//
//  Created by Eddy Lelièvre-Berna on 30/10/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation

// Swift Package Version
public enum PwgMetadataKit {
    public static let version = "1.0.0"
    public static let build = 1
}

// Bundle for PwgMetadataKit localized strings
public extension Bundle {
    static let pwgMetadataKit: Bundle = .module
}

// Shared localized strings
public enum Localized {
    public static let noMetadata = String(localized: "imageExifNone_message", bundle: .pwgMetadataKit,
                                          comment: "No metadata")
    public static let copyGPScoordinates = String(localized: "imageLocation_copy", bundle: .pwgMetadataKit,
                                                  comment: "Copy GPS Coordinates")
    public static let map = String(localized: "imageLocation_map", bundle: .pwgMetadataKit,
                                   comment: "Map")
    public static let openInMaps = String(localized: "imageLocation_openMaps", bundle: .pwgMetadataKit,
                                          comment: "Open in Maps")
    public static let copyMetadata = String(localized: "imageMetadata_copy", bundle: .pwgMetadataKit,
                                            comment: "Copy")
}
