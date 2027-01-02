//
//  MoreTableViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 28/05/2020.
//  © 2020—2027 Pigolabs
//

import UIKit
import PwgUIKit

final class MoreTableViewCell: UITableViewCell {

    @IBOutlet weak var moreImage: UIImageView!
    
    func configure() {
        // Background color and aspect
        backgroundColor = PwgColor.cellBackground
        moreImage.tintColor = PwgColor.rightLabel
    }
}
