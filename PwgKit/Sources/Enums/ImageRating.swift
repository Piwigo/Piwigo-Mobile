//
//  ImageRating.swift
//  PwgKit
//
//  Created by Eddy Lelièvre-Berna on 01/01/2027.
//  Copyright © 2027 Piwigo.org. All rights reserved.
//

import Foundation

// Rating of an image by all users, returned by pwg.images.getInfo
/// The score and the average are nil when the image has not been rated.
public struct ImageRating: Decodable, Sendable
{
    public let score: Double?                   // 3.4, weighted by the server with the rates of all images
    public let count: Int?                      // 1, i.e. number of rates
    public let average: Double?                 // 4.0
}
