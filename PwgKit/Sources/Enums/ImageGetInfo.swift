//
//  ImageGetInfo.swift
//  PwgKit
//
//  Created by Eddy Lelièvre-Berna on 17/05/2026.
//

import Foundation

public struct ImageGetInfo: Decodable, Sendable
{
    // C: Retrieved by pwg.categories.getImages
    // I: Retrieved by pwg.images.getInfo and pwg.images.getList
    public let id: Int64?                       //C// 1042
    public var title: String?                   //C// "Title", plain text version in selected language since Piwigo 16
    public var comment: String?                 //C// "…" i.e. text potentially containing HTML encoded characters, selected language since Piwigo 16
    public var commentRaw: String?              //I// "…" i.e. text potentially containing HTML encoded characters, all languages since Piwigo 16
    public var visits: Int32?                   //C// 0
    public var fileName: String?                //C// "Image.jpg"
    public var addedBy: StringOrInt?            //I// "1"
    public var datePosted: String?              //C// "yyyy-MM-dd HH:mm:ss"
    public var dateCreated: String?             //C// "yyyy-MM-dd HH:mm:ss"
    public var isFavorite: Bool?                //C// false (since Piwigo 13.0)
    public var pageUrl: String?                 //C// "https://…/picture.php?/459"
    public var downloadUrl: String?             //C// "https://…action.php?id=2&part=e&download" (since Piwigo 14.0)
 
    public let fullResWidth: Int?               //C+I// 4092
    public let fullResHeight: Int?              //C+I// 2048
    public let fullResPath: String?             //C+I// "https://…image.jpg"
     
    public var author: String?                  //I// "Eddy"
    public var privacyLevel: StringOrInt?       //I// "0", or 0 with pwg.images.getList
    public var tags: [TagGetInfo]?              //I// See TagGetInfo
    public var ratingScore: String?             //I// "1.0"
    public var userRate: Int?                   //I// 4, nil if not rated by the user because 0 is a valid rate (since Piwigo 17)
    public var rates: ImageRating?              //I// See ImageRating, not returned by pwg.images.getList
    public var fileSize: Int64?                 //I// 3025
    public var md5checksum: String?             //I// "2141e377254a429be151900e4bedb520"
    public var categories: [CategoryGetInfo]?   //I// Defined in Album
    public let derivatives: Derivatives?        //C+I// See below, nil if not requested with pwg.images.getList
    
    public var latitude: StringOrDouble?        //I// "0.000000"
    public var longitude: StringOrDouble?       //I// "0.000000"

    public enum CodingKeys: String, CodingKey, Sendable {
        case id = "id"
        case title = "name"
        case comment = "comment"
        case commentRaw = "comment_raw"
        case visits = "hit"
        case fileName = "file"
        case addedBy = "added_by"
        case datePosted = "date_available"
        case dateCreated = "date_creation"
        case isFavorite = "is_favorite"
        case pageUrl = "page_url"
        case downloadUrl = "download_url"

        case fullResWidth = "width"
        case fullResHeight = "height"
        case fullResPath = "element_url"
        
        case author = "author"
        case privacyLevel = "level"
        case tags = "tags"
        case ratingScore = "rating_score"
        case userRate = "user_rate"
        case rates = "rates"
        case fileSize = "filesize"
        case md5checksum = "md5sum"
        case categories = "categories"
        case derivatives = "derivatives"
        
        case latitude = "latitude"
        case longitude = "longitude"
    }
}

extension ImageGetInfo {
    public init(id: Int64, title: String, fileName: String,
                datePosted: Date, dateCreated: Date,
                author: String, privacyLevel: String,
                squareImage: Derivative, thumbImage: Derivative) {
        // Date posted is now (called after uploading in the foreground
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd-HHmmssSSSS"
        let posted = dateFormatter.string(from: datePosted)
        let created = dateFormatter.string(from: dateCreated)
        let derivatives = Derivatives(squareImage: squareImage, thumbImage: thumbImage)
        
        self.init(id: id, title: title,
                  comment: "", commentRaw: "", visits: 0,
                  fileName: fileName, addedBy: .integer(0),
                  datePosted: posted, dateCreated: created,
                  isFavorite: false, pageUrl: "", downloadUrl: "",
                  fullResWidth: 0, fullResHeight: 0, fullResPath: "",
                  author: author, privacyLevel: .string(privacyLevel),
                  tags: nil, ratingScore: nil, userRate: nil, rates: nil,
                  fileSize: nil, md5checksum: nil,
                  categories: nil, derivatives: derivatives,
                  latitude: StringOrDouble(), longitude: StringOrDouble())
        self.fixingUnknowns()
    }
    
    public mutating func fixingUnknowns() {
        if self.title == nil { self.title = "" }
        if self.comment == nil { self.comment = "" }
        /// commentRaw remains nil when the server did not return it, i.e. before Piwigo 16:
        /// an empty string means that the image has no description.
        if self.visits == nil { self.visits = 0 }
        if self.fileName == nil { self.fileName = "" }
        if self.addedBy == nil { self.addedBy = .integer(0) }
        if self.datePosted == nil {
            // Adopts now
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyyMMdd-HHmmssSSSS"
            self.datePosted = dateFormatter.string(from: Date())
        }
        if self.dateCreated == nil {
            // Adopts the oldest date when the creation date is unknown.
            self.dateCreated = "1900-01-01 00:00:00"    // see DataModel
        }
        if self.pageUrl == nil { self.pageUrl = "" }
        if self.downloadUrl == nil { self.downloadUrl = "" }
        if self.privacyLevel == nil { self.privacyLevel = .string("0") }
        if self.tags == nil { self.tags = [TagGetInfo]() }
        if self.ratingScore == nil { self.ratingScore = "" }
        if self.fileSize == nil { self.fileSize = Int64.zero }
        if self.md5checksum == nil { self.md5checksum = "" }
        if self.latitude == nil { self.latitude = StringOrDouble()}
        if self.longitude == nil { self.longitude = StringOrDouble()}
    }
}


// MARK: - Image Derivatives
public struct Derivatives: Decodable, Sendable {
    public var squareImage: Derivative?
    public var thumbImage: Derivative?
    public var mediumImage: Derivative?

    public var smallImage: Derivative?
    public var xSmallImage: Derivative?
    public var xxSmallImage: Derivative?

    public var largeImage: Derivative?
    public var xLargeImage: Derivative?
    public var xxLargeImage: Derivative?
    public var xxxLargeImage: Derivative?
    public var xxxxLargeImage: Derivative?

    public enum CodingKeys: String, CodingKey, Sendable {
        case squareImage = "square"
        case thumbImage = "thumb"
        case mediumImage = "medium"
        
        case smallImage = "small"
        case xSmallImage = "xsmall"
        case xxSmallImage = "2small"

        case largeImage = "large"
        case xLargeImage = "xlarge"
        case xxLargeImage = "xxlarge"
        case xxxLargeImage = "3xlarge"
        case xxxxLargeImage = "4xlarge"
    }
}

extension Derivatives {
    public init(squareImage: Derivative, thumbImage: Derivative) {
        self.init(squareImage: squareImage, thumbImage: thumbImage, mediumImage: Derivative(),
                  smallImage: Derivative(), xSmallImage: Derivative(), xxSmallImage: Derivative(),
                  largeImage: Derivative(), xLargeImage: Derivative(), xxLargeImage: Derivative())
    }
}

public struct Derivative: Decodable, Sendable {
    public let url: String?
    public let width: StringOrInt?
    public let height: StringOrInt?
}

public extension Derivative {
    init() {
        self.init(url: nil, width: nil, height: nil)
    }
    
    init(url: String?) {
        self.init(url: url, width: nil, height: nil)
    }
}
