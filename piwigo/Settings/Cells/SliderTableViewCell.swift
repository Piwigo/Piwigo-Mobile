//
//  SliderTableViewCell.swift
//  piwigo
//
//  Created by Spencer Baker on 3/9/15.
//  Copyright (c) 2015 bakercrew. All rights reserved.
//
//  Converted to Swift 5 by Eddy Lelièvre-Berna on 12/04/2020.
//

import UIKit
import PwgKit
import PwgUIKit

typealias CellSliderBlock = (Float) -> Void

final class SliderTableViewCell: UITableViewCell {

    @IBOutlet weak var sliderName: UILabel!
    @IBOutlet weak var slider: UISlider!
    @IBOutlet weak var sliderValue: UILabel!
    @IBOutlet weak var topMargin: NSLayoutConstraint!
    @IBOutlet weak var bottomMargin: NSLayoutConstraint!

    private var valuePrefix: String?
    private var valueSuffix: String?
    private var incrementSliderBy:Float = 0.0
    private var oldNberOfDays:Float = 0.0
    private var valueStyle: ByteCountFormatStyle?

    var cellSliderBlock: CellSliderBlock?

    func getCurrentSliderValue() -> Float {
        return slider?.value ?? 0
    }

    func configure(with title:String, value:Float, increment:Float,
                   minValue:Float, maxValue:Float, prefix:String, suffix:String,
                   style: ByteCountFormatStyle? = nil) {

        // Background color and aspect
        backgroundColor = PwgColor.cellBackground
        topMargin.constant = TableViewUtilities.vertMargin
        bottomMargin.constant = TableViewUtilities.vertMargin

        // Slider title
        sliderName.textColor = PwgColor.leftLabel
        sliderName.text = title

        // Slider
        slider.value = value
        incrementSliderBy = increment
        slider.minimumValue = minValue
        slider.maximumValue = maxValue
        slider.tintColor = PwgColor.orange
        slider.thumbTintColor = PwgColor.thumb

        // Slider value
        sliderValue.textColor = PwgColor.rightLabel
        valuePrefix = prefix
        valueSuffix = suffix
        valueStyle = style
        updateDisplayedValue(value)
    }

    @IBAction func sliderChanged(_ sender: Any) {
        updateDisplayedValue(slider.value)
        (cellSliderBlock ?? {_ in return})(slider.value)
    }

    func updateDisplayedValue(_ value: Float) {
        if Int(incrementSliderBy) == ServerVars.shared.recentPeriodKey {
            // Special case of recent period, value = index of kRecentPeriods
            // 0, 1, 2, 3, … 19, 20, 25, 30, 40, 50, 60, 80, 99 days (same as Piwigo server)
            var indexOfPeriod:Int = Int(value.rounded(.toNearestOrAwayFromZero))
            indexOfPeriod = min(indexOfPeriod, ServerVars.shared.recentPeriodList.count - 1)
            indexOfPeriod = max(0, indexOfPeriod)
            slider.value = Float(indexOfPeriod)
            sliderValue.text = unsafe String(format: (valueSuffix ?? ""), String(ServerVars.shared.recentPeriodList[indexOfPeriod]))
        }
        else {
            let quotient = (value / incrementSliderBy).rounded(.towardZero) * incrementSliderBy
            let remainder = value.truncatingRemainder(dividingBy: incrementSliderBy)
            let normalisedReminder = (remainder / incrementSliderBy).rounded(.toNearestOrAwayFromZero)
            slider.value = quotient + normalisedReminder * incrementSliderBy
            if let style = self.valueStyle {
                sliderValue.text = Int64(slider.value).formatted(style)
            } else {
                sliderValue.text = "\(valuePrefix ?? "")\(NSNumber(value: slider.value))\(valueSuffix ?? "")"
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        sliderName.text = ""
        valuePrefix = ""
        valueSuffix = ""
        valueStyle = nil
    }
}
