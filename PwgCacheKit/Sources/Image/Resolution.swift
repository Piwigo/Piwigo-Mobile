//
//  Resolution.swift
//  PwgCacheKit
//
//  Created by Eddy Lelièvre-Berna on 10/09/2022.
//  Copyright © 2022 Piwigo.org. All rights reserved.
//

import Foundation

@objc(Resolution)
public class Resolution: NSObject, NSSecureCoding {
    
    public static let supportsSecureCoding = true

    public var width: Int = 1
    public var height: Int = 1
    public var url: NSURL?
    
    enum Key: String {
        case width = "width"
        case height = "height"
        case url = "url"
    }

    init(imageWidth: Int, imageHeight: Int, imageURL: NSURL?) {
        width = imageWidth
        height = imageHeight
        url = imageURL
    }

    init(imageWidth: Int, imageHeight: Int, imagePath: String?) {
        width = imageWidth
        height = imageHeight
        url = NSURL(string: imagePath ?? "")
    }
    
    public required convenience init?(coder decoder: NSCoder) {
        let imageWidth = decoder.decodeInteger(forKey: Key.width.rawValue)
        let imageHeight = decoder.decodeInteger(forKey: Key.height.rawValue)
        let imageUrl = decoder.decodeObject(forKey: Key.url.rawValue)
        self.init(imageWidth: imageWidth, imageHeight: imageHeight,
                  imageURL: imageUrl as? NSURL)
    }

    public func encode(with coder: NSCoder) {
        coder.encode(width, forKey: Key.width.rawValue)
        coder.encode(height, forKey: Key.height.rawValue)
        coder.encode(url, forKey: Key.url.rawValue)
    }
    
    public func dimensionsSwaped() {
        let imageWidth = self.width
        let imageHeight = self.height
        self.width = imageHeight
        self.height = imageWidth
    }
}

extension Resolution {
    func isEqual(_ other: Resolution) -> Bool {
        if self.width == other.width,
           self.height == other.height,
           self.url?.absoluteString ?? "" == other.url?.absoluteString ?? "" {
            return true
        }
        return false
    }
    
    public var pixels: String {
        return String(format: "%ld × %ld", self.width, self.height)
    }
    
    public var maxSize: Int {
        return max(self.width, self.height)
    }
    
    public var aspectRatio: Double? {
        if height != 0 {
            return Double(height) / Double(width)
        } else {
            return nil
        }
    }
}
