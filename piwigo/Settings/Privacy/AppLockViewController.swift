//
//  AppLockViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 06/03/2022.
//  © 2022—2027 Pigolabs
//

import Foundation
import PwgKit
import UIKit
import PwgUIKit

enum AppLockAction {
    case enterPasscode
    case verifyPasscode
    case modifyPasscode
    case unlockApp
}

@MainActor
protocol AppLockDelegate: NSObjectProtocol {
    func loginOrReloginAndResumeUploads()
    #if EXTENSION
    func cancelShare()
    #endif
}

final class AppLockViewController: UIViewController {

    weak var delegate: (any AppLockDelegate)?

    @IBOutlet weak var blurEffectView: UIVisualEffectView!
    @IBOutlet weak var vibrancyEffectView: UIVisualEffectView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var titleLabelHorOffset: NSLayoutConstraint!
    @IBOutlet weak var titleLabelVertOffset: NSLayoutConstraint!
    @IBOutlet weak var digitStack: UIStackView!
    @IBOutlet weak var digit1: UIButton!
    @IBOutlet weak var digit2: UIButton!
    @IBOutlet weak var digit3: UIButton!
    @IBOutlet weak var digit4: UIButton!
    @IBOutlet weak var digit5: UIButton!
    @IBOutlet weak var digit6: UIButton!
    @IBOutlet weak var mainStack: UIStackView!
    @IBOutlet weak var mainStackHorOffset: NSLayoutConstraint!
    @IBOutlet weak var mainStackVertOffset: NSLayoutConstraint!
    @IBOutlet weak var stackRow1: UIStackView!
    @IBOutlet weak var stackRow2: UIStackView!
    @IBOutlet weak var stackRow3: UIStackView!
    @IBOutlet weak var stackRow4: UIStackView!
    @IBOutlet weak var button1: UIButton!
    @IBOutlet weak var button2: UIButton!
    @IBOutlet weak var button3: UIButton!
    @IBOutlet weak var button4: UIButton!
    @IBOutlet weak var button5: UIButton!
    @IBOutlet weak var button6: UIButton!
    @IBOutlet weak var button7: UIButton!
    @IBOutlet weak var button8: UIButton!
    @IBOutlet weak var button9: UIButton!
    @IBOutlet weak var button0: UIButton!
    @IBOutlet weak var button0width: NSLayoutConstraint!
    @IBOutlet weak var buttonBackSpace: UIButton!
    @IBOutlet weak var infoLabel: UILabel!
    @IBOutlet weak var infoLabelMaxWidth: NSLayoutConstraint!
    @IBOutlet weak var infoLabelVertOffset: NSLayoutConstraint!
    
    private var passcode = String()
    private var passcodeToVerify = String()
    private var wantedAction = AppLockAction.enterPasscode
    
    func config(password: String = "", forAction action:AppLockAction) {
        wantedAction = action
        switch action {
        case .enterPasscode, .modifyPasscode:
            passcode = ""
        case .verifyPasscode:
            passcodeToVerify = password
        case .unlockApp:
            // The passcode is read from the Keychain when it is verified
            break
        }
    }

    private var _diameter: CGFloat = 60.0
    var diameter: CGFloat {
        get {
            return _diameter
        }
        set(value){
            _diameter = value
            
            // Stack spaces
            let spacing = value / 5
            mainStack.spacing = spacing
            stackRow1.spacing = spacing
            stackRow2.spacing = spacing
            stackRow3.spacing = spacing
            stackRow4.spacing = spacing
            
            // Buttons
            let radius = value / 2
            button0.layer.cornerRadius = radius
            button1.layer.cornerRadius = radius
            button2.layer.cornerRadius = radius
            button3.layer.cornerRadius = radius
            button4.layer.cornerRadius = radius
            button5.layer.cornerRadius = radius
            button6.layer.cornerRadius = radius
            button7.layer.cornerRadius = radius
            button8.layer.cornerRadius = radius
            button9.layer.cornerRadius = radius
            buttonBackSpace.layer.cornerRadius = radius

            // Set buttons size and distribution
            button0width.constant = diameter
        }
    }
    
    // MARK: - View Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()

        // Title
        title = Localized.privacy

        #if EXTENSION
        // Add a Cancel button so that the user can leave the extension
        view.addSubview(cancelButton)
        NSLayoutConstraint.activate([
            cancelButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cancelButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16)
        ])
        #endif
    }

    #if EXTENSION
    // MARK: - Cancel Button (share extension only)
    /// Allows the user to close the share sheet when the passcode is unknown
    private lazy var cancelButton: UIButton = {
        let button = UIButton(type: .system)
        button.setTitle(Localized.cancel, for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .body)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(didTapCancel), for: .touchUpInside)
        return button
    }()

    @objc private func didTapCancel() {
        // Cancel the share and close the share sheet
        delegate?.cancelShare()
    }
    #endif

    @MainActor
    @objc func applyColorPalette() {
        // Navigation bar (if any)
        navigationController?.navigationBar.configAppearance(withLargeTitles: false)

        // Initialise colours
        var labelsColor = PwgColor.text
        var digitBorderColor = UIColor.clear.cgColor
        var buttonTitleColor = PwgColor.rightLabel
        var buttonBckgColor = PwgColor.cellBackground
        var buttonBorderColor = UIColor.clear.cgColor
        if wantedAction == .unlockApp {
            if unsafe UIAccessibility.isReduceTransparencyEnabled {
                // Settings ▸ Accessibility ▸ Display & Text Size ▸ Reduce Transparency is enabled
                /// —> No blur effect, fixed colour background
                view.backgroundColor = PwgColor.brown
                blurEffectView.effect = .none
                vibrancyEffectView.effect = .none
                labelsColor = .white
                buttonBckgColor = .clear
                buttonTitleColor = .init(white: 0.8, alpha: 1.0)
                buttonBorderColor = buttonTitleColor.cgColor
            }
            else {
                // Settings ▸ Accessibility ▸ Display & Text Size ▸ Reduce Transparency is disabled
                /// —> Blur and vibrancy effects
                view.backgroundColor = .clear
                var blurEffect = UIBlurEffect(style: .dark)
                if UIVars.shared.isDarkPaletteActive {
                    blurEffect = UIBlurEffect(style: .light)
                }
                blurEffectView.effect = blurEffect
                vibrancyEffectView.effect = UIVibrancyEffect(blurEffect: blurEffect)
                labelsColor = .white
                buttonBckgColor = .clear
                buttonTitleColor = PwgColor.numkey
                buttonBorderColor = buttonTitleColor.cgColor
                digitBorderColor = buttonTitleColor.cgColor
            }
        } else {    // Enter or Verify passcode
            view.backgroundColor = PwgColor.background
            blurEffectView.effect = .none
            vibrancyEffectView.effect = .none
        }

        // Background, title and info
        titleLabel.textColor = labelsColor
        titleLabel.tintColor = labelsColor
        infoLabel.textColor = labelsColor
        infoLabel.tintColor = labelsColor

        #if EXTENSION
        // Cancel button for leaving the extension
        cancelButton.setTitleColor(buttonTitleColor, for: .normal)
        #endif

        // App Lock digits
        digit1.layer.borderColor = digitBorderColor
        digit2.layer.borderColor = digitBorderColor
        digit3.layer.borderColor = digitBorderColor
        digit4.layer.borderColor = digitBorderColor
        digit5.layer.borderColor = digitBorderColor
        digit6.layer.borderColor = digitBorderColor
        updateDigits()

        button0.layer.borderColor = buttonBorderColor
        button0.backgroundColor = buttonBckgColor
        button0.setTitleColor(buttonTitleColor, for: .normal)

        button1.layer.borderColor = buttonBorderColor
        button1.setTitleColor(buttonTitleColor, for: .normal)
        button1.backgroundColor = buttonBckgColor

        button2.layer.borderColor = buttonBorderColor
        button2.backgroundColor = buttonBckgColor
        button2.setTitleColor(buttonTitleColor, for: .normal)

        button3.layer.borderColor = buttonBorderColor
        button3.backgroundColor = buttonBckgColor
        button3.setTitleColor(buttonTitleColor, for: .normal)

        button4.layer.borderColor = buttonBorderColor
        button4.backgroundColor = buttonBckgColor
        button4.setTitleColor(buttonTitleColor, for: .normal)

        button5.layer.borderColor = buttonBorderColor
        button5.backgroundColor = buttonBckgColor
        button5.setTitleColor(buttonTitleColor, for: .normal)

        button6.layer.borderColor = buttonBorderColor
        button6.backgroundColor = buttonBckgColor
        button6.setTitleColor(buttonTitleColor, for: .normal)

        button7.layer.borderColor = buttonBorderColor
        button7.backgroundColor = buttonBckgColor
        button7.setTitleColor(buttonTitleColor, for: .normal)

        button8.layer.borderColor = buttonBorderColor
        button8.backgroundColor = buttonBckgColor
        button8.setTitleColor(buttonTitleColor, for: .normal)

        button9.layer.borderColor = buttonBorderColor
        button9.backgroundColor = buttonBckgColor
        button9.setTitleColor(buttonTitleColor, for: .normal)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // Title and Info labels
        switch wantedAction {
        case .enterPasscode, .unlockApp:
            titleLabel.text = Localized.enterPasscode
        case .verifyPasscode:
            titleLabel.text = Localized.verifyPasscode
        case .modifyPasscode:
            titleLabel.text = Localized.modifyPasscode
        }
        infoLabel.text = Localized.appLockInfo

        // Set constraints, colors, fonts, etc.
        configConstraints()
        applyColorPalette()

        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)

        // Update the constraints on orientation change
        coordinator.animate(alongsideTransition: { [self] _ in
            self.configConstraints()
        })
    }

    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    
    private func configConstraints() {
        // Get the safe area width and height
        var safeAreaWidth = view.bounds.size.width
        var safeAreaHeight = view.bounds.size.height
        safeAreaWidth -= view.safeAreaInsets.left + view.safeAreaInsets.right
        safeAreaHeight -= view.safeAreaInsets.top + view.safeAreaInsets.bottom
        if let nav = navigationController {
            // Remove the height of the navigation bar
            safeAreaHeight -= nav.navigationBar.bounds.height
        }

        // Initialise constants
        let margin: CGFloat =  16
        let context = NSStringDrawingContext()
        context.minimumScaleFactor = 1.0
        let attributes = [NSAttributedString.Key.font: infoLabel.font!]

        // Constraints depend on the available height
        if view.layoutTraitCollection.hasCompactHeight == false {
            // Regular height ▸ All centered horizontally
            titleLabelHorOffset.constant = CGFloat.zero
            mainStackHorOffset.constant = CGFloat.zero
            
            // Calculate the required height of the App Lock info
            /// The minimum width of a screen is of 320 points.
            /// See https://developer.apple.com/design/human-interface-guidelines/ios/visual-design/adaptivity-and-layout/
            let maxWidth: CGFloat = min(safeAreaWidth, 320) - 2*margin
            let widthConstraint: CGSize = CGSize(width: maxWidth, height: CGFloat.greatestFiniteMagnitude)
            let height = infoLabel.text?.boundingRect(with: widthConstraint, options: .usesLineFragmentOrigin,
                                                      attributes: attributes, context: context).height ?? CGFloat(60)

            // Calculate diameter of buttons and update UI elements
            /// See AppLockViewController.nb file
            let dWidth: CGFloat = floor(5 * (safeAreaWidth - 2*margin)/17)
            let dHeight: CGFloat = floor(5 * (safeAreaHeight - 23.5 - 16 - 10 - height - 4*margin)/23)
            diameter = min(min(dWidth, dHeight), 80)

            // Set vertical constraints
            let mainStackHeight: CGFloat = 23*diameter/5
            safeAreaHeight -= mainStackHeight
            let topElementsHeight: CGFloat = 23.5 + 16 + 10
            titleLabelVertOffset.constant = (safeAreaHeight/2 - topElementsHeight)/2
            mainStackVertOffset.constant = CGFloat.zero
            infoLabelMaxWidth.constant = maxWidth
            infoLabelVertOffset.constant = (safeAreaHeight/2 - height) / 2
        }
        else {
            // Compact height ▸ Labels and numpad side by side
            /// The orientation only mirrors the layout, it does not determine it.
            mainStackVertOffset.constant = CGFloat.zero
            let horOffset = min(safeAreaWidth/4.0, 300.0)
            if view.window?.windowScene?.interfaceOrientation == .landscapeLeft {
                titleLabelHorOffset.constant = horOffset
                mainStackHorOffset.constant = horOffset
            } else {
                titleLabelHorOffset.constant = -horOffset
                mainStackHorOffset.constant = -horOffset
            }

            // Calculate diameter of buttons and update UI elements
            /// See AppLockViewController.nb file
            let dWidth: CGFloat = 5 * (safeAreaWidth - 4*margin)/34
            let dHeight: CGFloat = 5 * (safeAreaHeight - 2*margin)/23
            diameter = min(min(dWidth, dHeight), 80)

            // Fix size and vertical positions of labels
            titleLabelVertOffset.constant = safeAreaHeight/2 - CGFloat(100)
            let maxWidth: CGFloat = min(safeAreaWidth/2, 320) - 2*margin
            infoLabelMaxWidth.constant = maxWidth
            infoLabelVertOffset.constant = safeAreaHeight/2 - CGFloat(100)
        }
    }
    
    
    // MARK: - Numpad management
    @IBAction func touchDown(_ sender: UIButton) {
        // Apply darker backgroud colour while pressing key (reveals the glowing number).
        if wantedAction != .unlockApp {
            sender.backgroundColor = PwgColor.rightLabel
        }
    }

    @IBAction func touchUpInside(_ sender: UIButton) {
        // Re-apply normal background colour when the key is released
        if wantedAction != .unlockApp {
            sender.backgroundColor = PwgColor.cellBackground
        }

        // No more than 6 digits
        if passcode.count == 6 { return }
        
        // Retrieve pressed key
        guard let buttonTitle = sender.currentTitle else { return }
        if "0123456789".contains(buttonTitle) == false { return }

        // Add typed digit to passcode
        passcode.append(buttonTitle)
        // Update digits
        updateDigits()
        
        // Passcode complete?
        if passcode.count < 6 { return }
        
        // Manage provided passcode
        switch wantedAction {
        case .enterPasscode, .modifyPasscode:    // Just finshed entering passcode —> verify passcode
            let appLockSB = UIStoryboard(name: "AppLockViewController", bundle: nil)
            guard let appLockVC = appLockSB.instantiateViewController(withIdentifier: "AppLockViewController") as? AppLockViewController else { return }
            appLockVC.config(password: passcode, forAction: .verifyPasscode)
            navigationController?.pushViewController(appLockVC, animated: true)
            
        case .verifyPasscode:   // Passcode re-entered
            // Do passcodes match?
            if passcode != passcodeToVerify {
                // Passcode not verified!
                shakeDigitRow()
                return
            }
            
            // Store passcode in the Keychain
            let isFirstPasscode = AppLockPasscode.isSet == false
            guard AppLockPasscode.store(passcode) else {
                // Passcode not stored!
                shakeDigitRow()
                return
            }
            
            // Activate App-Lock if this is the first time we create a passcode
            if isFirstPasscode {
                UIVars.shared.isAppLockActive = true
            }
            
            // Return to the appropriate view
            #if EXTENSION
            // Return to the extension
            self.dismiss(animated: true)
            #else
            if let vc = navigationController?.children.filter({ $0 is LockOptionsViewController}).first {
                navigationController?.popToViewController(vc, animated: true)
            } else {
                // Return to the root album
                self.dismiss(animated: true)
            }
            #endif
            
        case .unlockApp:
            // Do passcodes match?
            if AppLockPasscode.matches(passcode) == false {
                // Incorrect passcode!
                shakeDigitRow()
                return
            }
            
            #if !EXTENSION
            // User of main app allowed to access app
            AppVars.shared.isAppUnlocked = true
            #endif
            
            // Unlock the app
            dismiss(animated: true) {
                #if !EXTENSION
                // Re-enable biometry for the next time
                let appDelegate = unsafe UIApplication.shared.delegate as? AppDelegate
                appDelegate?.didCancelBiometricsAuthentication = false
                #endif
                
                // Login/relogin and resume uploads
                self.delegate?.loginOrReloginAndResumeUploads()
            }
        }
    }
    
    @IBAction func touchedBackSpace(_ sender: Any) {
        // NOP if no digit
        if passcode.isEmpty { return }
        
        // Remove last digit
        passcode.removeLast()
        // Update digits
        updateDigits()
    }
    
    private func updateDigits() {
        let nberOfDigits = passcode.count
        
        // Digit background colour
        var digitKnownColor = PwgColor.orange
        var digitUnknowColor = PwgColor.cellBackground
        if wantedAction == .unlockApp {
            if unsafe UIAccessibility.isReduceTransparencyEnabled {
                // Settings ▸ Accessibility ▸ Display & Text Size ▸ Reduce Transparency is enabled
                digitUnknowColor = .init(white: 0.8, alpha: 1.0)
            } else {
                // Settings ▸ Accessibility ▸ Display & Text Size ▸ Reduce Transparency is disabled
                digitKnownColor = PwgColor.numkey
                digitUnknowColor = .clear
            }
        }
        digit1.backgroundColor = nberOfDigits > 0 ? digitKnownColor : digitUnknowColor
        digit2.backgroundColor = nberOfDigits > 1 ? digitKnownColor : digitUnknowColor
        digit3.backgroundColor = nberOfDigits > 2 ? digitKnownColor : digitUnknowColor
        digit4.backgroundColor = nberOfDigits > 3 ? digitKnownColor : digitUnknowColor
        digit5.backgroundColor = nberOfDigits > 4 ? digitKnownColor : digitUnknowColor
        digit6.backgroundColor = nberOfDigits > 5 ? digitKnownColor : digitUnknowColor
        
        // Back space title colour
        if nberOfDigits == 0 {
            buttonBackSpace.setTitleColor(.clear, for: .normal)
        } else {
            var digitTitleColor = PwgColor.rightLabel
            if wantedAction == .unlockApp, !(unsafe UIAccessibility.isReduceTransparencyEnabled) {
                // Settings ▸ Accessibility ▸ Display & Text Size ▸ Reduce Transparency is disabled
                digitTitleColor = PwgColor.numkey
            }
            buttonBackSpace.setTitleColor(digitTitleColor, for: .normal)
        }
    }
    
    private func shakeDigitRow() {
        // Move digits to the left and right several times
        self.digitStack.shakeHorizontally {
            // Re-verify passcode
            self.passcode = ""
            UIView.animate(withDuration: 1) {
                self.updateDigits()
            }
        }
        
        // If the device supports Core Haptics, exploit it.
        HapticUtilities.playHapticsFile(named: "VerificationFailed")
    }
}
