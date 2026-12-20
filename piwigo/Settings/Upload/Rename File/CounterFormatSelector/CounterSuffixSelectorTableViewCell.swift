//
//  CounterSuffixSelectorTableViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 30/05/2025.
//  Copyright © 2025 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

typealias cellSuffixSelectorBlock = (pwgCounterFormat.Suffix) -> Void

final class CounterSuffixSelectorTableViewCell: UITableViewCell {
    
    var cellSuffixSelectorBlock: cellSuffixSelectorBlock?

    @IBOutlet var segmentedControl: UISegmentedControl!
    @IBOutlet weak var segmentedControlHeight: NSLayoutConstraint!
    @IBOutlet weak var topMargin: NSLayoutConstraint!
    @IBOutlet weak var bottomMargin: NSLayoutConstraint!

    func configure(with choice: String) {
        
        // Background color and aspect
        backgroundColor = PwgColor.cellBackground
        topMargin.constant = TableViewUtilities.vertMargin
        bottomMargin.constant = TableViewUtilities.vertMargin
        segmentedControl.selectedSegmentTintColor = PwgColor.orange
        segmentedControl.setTitleTextAttributes(
            [.font : UIFont.preferredFont(forTextStyle: .body),
             .foregroundColor: PwgColor.gray
        ], for: .normal)
        segmentedControl.setTitleTextAttributes(
            [.font : UIFont.preferredFont(forTextStyle: .body),
             .foregroundColor: UIColor.white
        ], for: .selected)
        segmentedControlHeight.constant = UIFont.preferredFont(forTextStyle: .body).lineHeight +  TableViewUtilities.vertMargin

        // Configure segments
        let suffixes = pwgCounterFormat.Suffix.allCases.filter({$0 != .none})
        segmentedControl.removeAllSegments()
        for (index, suffix) in suffixes.enumerated() {
            self.segmentedControl.insertSegment(withTitle: suffix.rawValue, at: index, animated: false)
            self.segmentedControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 17)], for: .normal)
            self.segmentedControl.setEnabled(true, forSegmentAt: index)
            if choice == suffix.rawValue {
                self.segmentedControl.selectedSegmentIndex = index
            }
        }
    }
    
    @IBAction func didValueChanged(_ sender: Any) {
        let index = self.segmentedControl.selectedSegmentIndex
        let title = self.segmentedControl.titleForSegment(at: index) ?? ""
        let choice = pwgCounterFormat.Suffix.init(rawValue: title) ?? .none
        (cellSuffixSelectorBlock ?? {_ in return})(choice)
    }
    
    override func prepareForReuse() {
        super.prepareForReuse()
    }
}
