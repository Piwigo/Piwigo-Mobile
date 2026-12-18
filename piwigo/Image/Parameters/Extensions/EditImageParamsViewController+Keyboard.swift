//
//  EditImageParamsViewController+Keyboard.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 07/01/2024.
//  Copyright © 2024 Piwigo.org. All rights reserved.
//

import Foundation
import UIKit

extension EditImageParamsViewController
{
    @objc func onKeyboardWillShow(_ notification: NSNotification) {
        if isEmbedded {
            embeddedKeyboardWillShow(notification)
            return
        }
        guard view.layoutTraitCollection.hasRegularWidthAndHeight == false,
              let info = notification.userInfo,
              let kbInfo = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = editImageParamsTableView.window,
              let parentVC = navigationController?.presentingViewController
        else { return }
        
        // Calc intersection between the keyboard's frame and the view's bounds
        let toCoordinateSpace: any UICoordinateSpace = parentVC.view
        let convertedViewFrame = view.convert(view.bounds, to: toCoordinateSpace)
        let fromCoordinateSpace = window.screen.coordinateSpace
        let convertedKeyboardFrameEnd = fromCoordinateSpace.convert(kbInfo, to: toCoordinateSpace)
        let viewIntersection = convertedViewFrame.intersection(convertedKeyboardFrameEnd)
        if viewIntersection.height > 0 {
            // Extend the content view to allow full scrolling
            editImageParamsTableView.contentInset = UIEdgeInsets(top: CGFloat.zero, left: CGFloat.zero,
                                                                 bottom: viewIntersection.height, right: CGFloat.zero)
        }
    }
    
    @objc func onKeyboardDidShow(_ notification: NSNotification) {
        if isEmbedded {
            // The edited cell remains visible above the keyboard
            guard let editedRow = editedRow, isEditingInView,
                  editedRow.row < editImageParamsTableView.numberOfRows(inSection: 0)
            else { return }
            editImageParamsTableView.scrollToRow(at: editedRow, at: .none, animated: true)
            return
        }
        guard let editedRow = editedRow,
              let info = notification.userInfo,
              let kbInfo = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        else { return }
        
        // If necessary, scroll the table so that the cell remains visible
        if view.layoutTraitCollection.hasRegularWidthAndHeight == false {
            if let cell = editImageParamsTableView.cellForRow(at: editedRow) {
                let toCoordinateSpace: any UICoordinateSpace = view
                let convertedCellFrame = cell.convert(cell.bounds, to: toCoordinateSpace)
                let barHeight = convertedCellFrame.origin.y - cell.frame.origin.y   // status & navigation bars
                let availableHeight = editImageParamsTableView.bounds.height - barHeight - kbInfo.height
                let frameOfInterest = CGRect(origin: convertedCellFrame.origin,
                                             size: CGSize(width: convertedCellFrame.width, height: availableHeight))
                editImageParamsTableView.scrollRectToVisible(frameOfInterest, animated: true)
            }
        } else {
            editImageParamsTableView.scrollToRow(at: editedRow, at: .top, animated: true)
        }
    }
    
    @objc func onKeyboardWillHide(_ notification: NSNotification) {
        // Reset content inset
        if isEmbedded {
            editImageParamsTableView.contentInset = .zero
            editImageParamsTableView.verticalScrollIndicatorInsets = .zero
        } else if view.layoutTraitCollection.hasRegularWidthAndHeight {
            let navBarHeight = navigationController?.navigationBar.bounds.size.height ?? 0.0
            editImageParamsTableView.contentInset = UIEdgeInsets(top: 0.0, left: 0.0,
                                                                 bottom: navBarHeight, right: 0.0)
        } else {
            editImageParamsTableView.contentInset = .zero
        }
    }
}


// MARK: - Keyboard in the Metadata Panel
extension EditImageParamsViewController
{
    /// A text of this editor is being edited, not one of another view
    var isEditingInView: Bool {
        func containsFirstResponder(_ view: UIView) -> Bool {
            if view.isFirstResponder { return true }
            return view.subviews.contains { containsFirstResponder($0) }
        }
        return view.window != nil && containsFirstResponder(editImageParamsTableView)
    }

    /// The keyboard covers the bottom of the panel or of the card: the table can scroll its rows above it
    func embeddedKeyboardWillShow(_ notification: NSNotification) {
        guard isEditingInView,
              let kbInfo = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = editImageParamsTableView.window
        else { return }
        let keyboardFrame = window.screen.coordinateSpace.convert(kbInfo, to: window)
        let tableFrame = editImageParamsTableView.convert(editImageParamsTableView.bounds, to: window)
        let overlap = max(0, tableFrame.maxY - keyboardFrame.minY)
        editImageParamsTableView.contentInset.bottom = overlap
        editImageParamsTableView.verticalScrollIndicatorInsets.bottom = overlap
    }
}
