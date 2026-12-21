//
//  String+AppTools.swift
//  PwgKit
//
//  Created by Eddy Lelièvre-Berna on 25/12/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit

extension String
{
    // MARK: - UTF-8 encoding on 3 and 4 bytes
    public var utf8mb4Encoded: String {
        // Return empty string if nothing provided
        guard self.isEmpty == false
        else { return "" }
        
        // Convert string to UTF-8 encoding
        let serverEncoding = String.Encoding(rawValue: ServerVars.shared.stringEncoding )
        if let strData = self.data(using: serverEncoding, allowLossyConversion: true) {
            return String(data: strData, encoding: .utf8) ?? self
        }
        return ""
    }
    
    /// Returns the string as it should be sent to the Piwigo server:
    /// - Piwigo 17.0.0 and later store strings in utf8mb4, so the string is returned unchanged.
    /// - Older or unknown versions only support utf8mb3, so the code points encoded on 4 bytes are replaced.
    /// The test is performed on Unicode scalars and not on characters, because a character may combine
    /// several code points which are all supported by utf8mb3, e.g. in Hindi or Thai.
    public var encodedForServer: String {
        // Return empty string if nothing provided
        guard self.isEmpty == false
        else { return "" }
        
        // Piwigo 17+ supports the standard UTF-8 (4 bytes)
        if ServerVars.shared.pwgVersion.compare("17.0.0", options: .numeric) != .orderedAscending {
            return self
        }
        
        // Replace code points encoded on 4 bytes
        var utf8mb3Scalars = String.UnicodeScalarView()
        for scalar in self.unicodeScalars {
            // Use the Unicode replacement character if not handled by the Piwigo server
            utf8mb3Scalars.append(scalar.value > 0xFFFF ? "\u{FFFD}" : scalar)
        }
        return String(utf8mb3Scalars)
    }
}
