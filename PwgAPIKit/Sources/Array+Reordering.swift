//
//  Array+Reordering.swift
//  PwgAPIKit
//
//  Created by Eddy Lelièvre-Berna on 27/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//

import Foundation

public extension Array where Element: Hashable {
    /// Returns the same elements sorted as in the given list:
    /// - the elements which are not in the list keep their position,
    /// - the elements of the list which are not in the array are ignored.
    func reordered(following order: [Element]) -> [Element] {
        // Elements which can be moved, without duplicates
        var remaining = Set(self)
        let movable = order.filter({ remaining.remove($0) != nil })
        let movableSet = Set(movable)
        
        // Fill the positions of the movable elements in the new order
        var iterator = movable.makeIterator()
        return self.map({ movableSet.contains($0) ? (iterator.next() ?? $0) : $0 })
    }
}
