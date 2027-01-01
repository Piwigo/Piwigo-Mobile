//
//  ImageRating.swift
//  PwgKit
//
//  Created by Eddy Lelièvre-Berna on 01/01/2027.
//  Copyright © 2027 Piwigo.org. All rights reserved.
//

import Foundation

// Rating of an image by all users, returned by pwg.images.getInfo and pwg.images.rate
/// The score and the average are nil when the image has not been rated.
public struct ImageRating: Decodable, Sendable
{
    public let score: Double?                   // 3.4, weighted by the server with the rates of all images
    public let count: Int?                      // 1, i.e. number of rates
    public let average: Double?                 // 4.0
    
    private enum CodingKeys: String, CodingKey {
        case score, count, average
    }
}

extension ImageRating {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        score = try container.decodeIfPresent(Double.self, forKey: .score)
        average = try container.decodeIfPresent(Double.self, forKey: .average)
        /// pwg.images.getInfo returns a number, e.g. 2, whereas pwg.images.rate returns a string, e.g. "2"
        let number = try container.decodeIfPresent(StringOrInt.self, forKey: .count)?.int64Value
        count = number.map({ Int($0) })
    }
}
