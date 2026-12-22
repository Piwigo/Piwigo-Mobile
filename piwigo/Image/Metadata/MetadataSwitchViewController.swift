//
//  MetadataSwitchViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 08/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Content of the metadata panel (iPhone) or card (iPad) of ImageViewController:
//  a segmented control switches between the metadata of the file (ImageMetadataViewController)
//  and the properties held by Piwigo (EditImageParamsViewController without its thumbnails).
//  The button on the right of the segmented control syncs the metadata or saves the properties.
//  The card (iPad) presents this header above the content; the panel (iPhone) places it
//  over the photo, just above the panel.
//

import UIKit
import PwgKit
import PwgCacheKit
import PwgUIKit

final class MetadataSwitchViewController: UIViewController
{
    /// What the panel presents, remembered for the next time it opens
    enum Mode: Int {
        case file = 0, piwigo
    }
    /// Order of the modes in the segmented control, independent of the raw values which are stored
    private static let segmentOrder: [Mode] = [.piwigo, .file]

    // MARK: - Dimensions
    /// Space above and below the segmented control
    static let headerMargin: CGFloat = 8
    /// Height of the properties before the table is laid out
    private static let estimatedPropertiesHeight: CGFloat = 400

    /// Space between the header and the panel when the header is presented over the photo
    static let headerGap: CGFloat = 10

    // MARK: - Children
    let metadataViewController: ImageMetadataViewController
    private(set) var propertiesViewController: EditImageParamsViewController?

    /// Called when the height of the content changes, e.g. when switching to the other mode
    var onContentChange: (() -> Void)?
    /// Called when the user taps the Sync button
    var onSync: (() -> Void)?
    /// Called when the presented mode changes, e.g. to update the title of the card
    var onModeChange: (() -> Void)?

    // MARK: - State
    private(set) var mode: Mode = Mode(rawValue: ImageVars.shared.metadataPanelMode) ?? .file
    private var image: Image?
    private var userData: UserProperties?
    private weak var propertiesDelegate: (any EditImageParamsDelegate)?
    /// The user can edit the properties of the image: the segmented control is presented
    private var canEdit = false
    /// The metadata of the file can be synced with the properties (photos only)
    private var canSync = false
    private var measuredPropertiesHeight: CGFloat = 0
    private var contentSizeObservation: NSKeyValueObservation?

    // MARK: - Views
    /// Segmented control and Sync or Save button.
    /// Placed above the content when `hostsHeader` is true, by the presenting view otherwise.
    let headerView = UIView()
    /// Set before the view loads: false when the presenting view places the header itself
    var hostsHeader = true
    /// True when the header is over the photo beside the panel, instead of above the tables
    var isHeaderBesideContent = false {
        didSet { if isViewLoaded, isHeaderBesideContent != oldValue { updateHeaderMargins() } }
    }
    private let contentView = UIView()
    private let segmentedControl = UISegmentedControl()
    /// Background behind the segmented control, readable over the photo
    private let segmentBackground = UIView()
    /// Sync or Save: a momentary segmented control of one segment, drawn like the one switching the modes
    private let actionButton = UISegmentedControl()
    private let actionBackground = UIView()
    private var headerHeight: NSLayoutConstraint?
    private var segmentHeightConstraint: NSLayoutConstraint?
    private var headerLeading: NSLayoutConstraint?
    private var headerTrailing: NSLayoutConstraint?


    // MARK: - Initialisation
    init(metadataViewController: ImageMetadataViewController) {
        self.metadataViewController = metadataViewController
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }


    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "ImageMetadataSwitch"

        // Header: segmented control on the left, Sync or Save button on the right,
        /// aligned with the cells of the tables.
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.accessibilityIdentifier = "ImageMetadataSwitchHeader"
        if hostsHeader { view.addSubview(headerView) }
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        segmentedControl.accessibilityIdentifier = "org.piwigo.metadata.switch"
        for index in Self.segmentOrder.indices {
            segmentedControl.insertSegment(with: UIImage(), at: index, animated: false)
        }
        segmentedControl.selectedSegmentIndex = Self.segmentOrder.firstIndex(of: mode) ?? 0
        segmentedControl.addTarget(self, action: #selector(didSwitchMode), for: .valueChanged)
        segmentBackground.translatesAutoresizingMaskIntoConstraints = false
        segmentBackground.isUserInteractionEnabled = false
        segmentBackground.layer.cornerCurve = .continuous
        headerView.addSubview(segmentBackground)
        headerView.addSubview(segmentedControl)
        actionBackground.translatesAutoresizingMaskIntoConstraints = false
        actionBackground.isUserInteractionEnabled = false
        actionBackground.layer.cornerCurve = .continuous
        headerView.addSubview(actionBackground)
        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.isMomentary = true
        actionButton.insertSegment(withTitle: "", at: 0, animated: false)
        actionButton.addTarget(self, action: #selector(didTapAction), for: .valueChanged)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        headerView.addSubview(actionButton)

        // Content: the metadata of the file or the properties held by Piwigo
        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentView)

        let height = headerView.heightAnchor.constraint(equalToConstant: 0)
        headerHeight = height
        let segmentHeight = segmentedControl.heightAnchor.constraint(equalToConstant: segmentHeight)
        segmentHeightConstraint = segmentHeight
        let leading = segmentedControl.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 16)
        headerLeading = leading
        let trailing = headerView.trailingAnchor.constraint(equalTo: actionButton.trailingAnchor, constant: 16)
        headerTrailing = trailing
        NSLayoutConstraint.activate([
            height, segmentHeight, leading, trailing,
            segmentedControl.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            segmentBackground.topAnchor.constraint(equalTo: segmentedControl.topAnchor),
            segmentBackground.bottomAnchor.constraint(equalTo: segmentedControl.bottomAnchor),
            segmentBackground.leadingAnchor.constraint(equalTo: segmentedControl.leadingAnchor),
            segmentBackground.trailingAnchor.constraint(equalTo: segmentedControl.trailingAnchor),
            actionButton.leadingAnchor.constraint(greaterThanOrEqualTo: segmentedControl.trailingAnchor, constant: 8),
            actionButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            actionButton.heightAnchor.constraint(equalTo: segmentedControl.heightAnchor),
            actionBackground.topAnchor.constraint(equalTo: actionButton.topAnchor),
            actionBackground.bottomAnchor.constraint(equalTo: actionButton.bottomAnchor),
            actionBackground.leadingAnchor.constraint(equalTo: actionButton.leadingAnchor),
            actionBackground.trailingAnchor.constraint(equalTo: actionButton.trailingAnchor),
            contentView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        if hostsHeader {
            NSLayoutConstraint.activate([
                headerView.topAnchor.constraint(equalTo: view.topAnchor),
                headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                contentView.topAnchor.constraint(equalTo: headerView.bottomAnchor)
            ])
            headerView.clipsToBounds = true
        } else {
            contentView.topAnchor.constraint(equalTo: view.topAnchor).isActive = true
        }

        embed(metadataViewController)
        updateHeader()
        updateSegmentImages()
        showMode()

        // Register palette and font changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeContentSizeCategory),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyColorPalette()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeaderMargins()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        /// The tables receive their new margins after this view, which may not be laid out again
        DispatchQueue.main.async { [weak self] in
            self?.updateHeaderMargins()
        }
    }

    /// Background of the controls of the header, as behind the segmented control of the upload parameters
    static var headerBackgroundColor: UIColor {
        return PwgColor.background.withAlphaComponent(0.8)
    }

    /// Capsule since iOS 26, rounded rectangle before
    private var segmentCornerRadius: CGFloat {
        if #available(iOS 26.0, *) {
            return segmentHeight / 2
        }
        return 9
    }

    /// The inset grouped tables inset their cells by their layout margins: the header follows them.
    /// Beside the panel, only the leading margin is used, on both sides: the trailing one includes
    /// the safe area on the other side of the panel, e.g. the vertical bar of the iPhone Duo.
    @MainActor
    private func updateHeaderMargins() {
        let tableView = metadataViewController.tableView ?? propertiesViewController?.editImageParamsTableView
        guard let margins = tableView?.directionalLayoutMargins else { return }
        if let headerLeading, headerLeading.constant != margins.leading {
            headerLeading.constant = margins.leading
        }
        let trailing = isHeaderBesideContent ? margins.leading : margins.trailing
        if let headerTrailing, headerTrailing.constant != trailing {
            headerTrailing.constant = trailing
        }
    }

    /// Keeps the height of the properties for the panel or the card, e.g. when a picker appears
    /// It is stored here, not read by the layout of the parent which sizes the panel from it.
    @MainActor
    private func updateMeasuredPropertiesHeight() {
        guard let tableView = propertiesViewController?.editImageParamsTableView,
              tableView.bounds.width > 0 else { return }
        let height = tableView.contentSize.height
        guard height > 0, abs(height - measuredPropertiesHeight) > 1 else { return }
        measuredPropertiesHeight = height
        guard effectiveMode == .piwigo else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onContentChange?()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @MainActor
    @objc func applyColorPalette() {
        overrideUserInterfaceStyle = UIVars.shared.isDarkPaletteActive ? .dark : .light
        /// The header does not inherit the style when it is presented over the photo
        headerView.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        /// Colours of the segmented control of the upload parameters and settings, presented in a navigation bar:
        /// since iOS 26, the bar ignores the tint and shows the selected segment in the system colours,
        /// with icons in the colour of the labels; before, the selected segment is orange.
        segmentedControl.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        if #available(iOS 26.0, *) {
            segmentedControl.selectedSegmentTintColor = nil
        } else {
            segmentedControl.selectedSegmentTintColor = PwgColor.tintColor
        }
        /// Background of the segmented control of the upload parameters and settings
        segmentBackground.backgroundColor = Self.headerBackgroundColor
        segmentBackground.layer.cornerRadius = segmentCornerRadius
        actionBackground.backgroundColor = Self.headerBackgroundColor
        actionBackground.layer.cornerRadius = segmentCornerRadius
        actionButton.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        if #available(iOS 26.0, *) {
            actionButton.selectedSegmentTintColor = nil
        } else {
            actionButton.selectedSegmentTintColor = PwgColor.tintColor
        }
        updateSegmentImages()
        updateActionButton()
    }

    @MainActor
    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        updateHeader()
        updateSegmentImages()
    }

    private func embed(_ child: UIViewController) {
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(child.view)
        NSLayoutConstraint.activate([
            child.view.topAnchor.constraint(equalTo: contentView.topAnchor),
            child.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            child.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])
        child.didMove(toParent: self)
    }


    // MARK: - Configuration
    /// Presents the properties of an image, keeping the changes not saved while it remains the same image
    @MainActor
    func configure(image: Image, userData: UserProperties, canEdit: Bool, canSync: Bool,
                   delegate: (any EditImageParamsDelegate)?) {
        let isNewImage = self.image?.pwgID != image.pwgID
        self.image = image
        self.userData = userData
        self.canEdit = canEdit
        self.canSync = canSync
        self.propertiesDelegate = delegate
        if let propertiesVC = propertiesViewController {
            propertiesVC.userData = userData
            propertiesVC.delegate = delegate
            if isNewImage || propertiesVC.hasChanges == false {
                propertiesVC.configure(with: [image])
            }
        }
        guard isViewLoaded else { return }
        updateHeader()
        showMode()
    }

    /// The properties of the image changed elsewhere, e.g. after syncing them with the metadata of the file
    @MainActor
    func reloadProperties() {
        guard let image, let propertiesVC = propertiesViewController else { return }
        propertiesVC.configure(with: [image])
        updateActionButton()
    }

    /// The segmented control is presented to the users who can edit the image
    private var effectiveMode: Mode {
        return canEdit ? mode : .file
    }

    /// Height of the header and the content, for the panel or the card presenting them
    @MainActor
    var contentHeight: CGFloat {
        let header = canEdit && hostsHeader ? segmentHeight + 2 * Self.headerMargin : 0
        switch effectiveMode {
        case .file:
            return header + metadataViewController.contentHeight
        case .piwigo:
            let properties = measuredPropertiesHeight > 0 ? measuredPropertiesHeight : Self.estimatedPropertiesHeight
            return header + properties
        }
    }

    /// Height of the header and the summary of the file, below which the card cannot be resized.
    /// It is the same for the properties so that the card does not change of height when switching.
    @MainActor
    var minimumContentHeight: CGFloat {
        let header = canEdit && hostsHeader ? segmentHeight + 2 * Self.headerMargin : 0
        return header + metadataViewController.minimumContentHeight
    }

    /// The table scrolling in the panel, which the pan gesture closing the panel must let scroll
    @MainActor
    var activeTableView: UITableView? {
        switch effectiveMode {
        case .file:     return metadataViewController.tableView
        case .piwigo:   return propertiesViewController?.editImageParamsTableView
        }
    }


    // MARK: - Header
    /// Height of the segmented control of Settings › Rename File, which follows the size of the text
    private var segmentHeight: CGFloat {
        let font = UIFont.preferredFont(forTextStyle: .body)
        return max(32, font.lineHeight + TableViewUtilities.vertMargin)
    }

    @MainActor
    private func updateHeader() {
        guard isViewLoaded else { return }
        segmentHeightConstraint?.constant = segmentHeight
        segmentBackground.layer.cornerRadius = segmentCornerRadius
        actionBackground.layer.cornerRadius = segmentCornerRadius
        headerHeight?.constant = canEdit ? segmentHeight + (hostsHeader ? 2 * Self.headerMargin : 0) : 0
        headerView.isHidden = canEdit == false
        segmentedControl.selectedSegmentIndex = Self.segmentOrder.firstIndex(of: effectiveMode) ?? 0
        updateActionButton()
    }

    /// Sync for the metadata of a photo, Save for the properties
    @MainActor
    private func updateActionButton() {
        guard isViewLoaded else { return }
        let title: String
        switch effectiveMode {
        case .file:
            title = String(localized: "syncMetadata_sync", comment: "Sync")
            actionButton.isHidden = canSync == false
            actionButton.isEnabled = true
            actionButton.accessibilityIdentifier = "Sync Metadata"
        case .piwigo:
            title = Self.saveTitle
            actionButton.isHidden = false
            actionButton.isEnabled = propertiesViewController?.hasChanges ?? false
            actionButton.accessibilityIdentifier = "Save Properties"
        }
        actionBackground.isHidden = actionButton.isHidden
        /// Title in the colours and the font of a segment, the width following the title
        let font = UIFont.preferredFont(forTextStyle: .body)
        actionButton.setTitleTextAttributes([.font: font], for: .normal)
        actionButton.setTitle(title, forSegmentAt: 0)
        actionButton.accessibilityLabel = title
        let width = (title as NSString).size(withAttributes: [.font: font]).width
        actionButton.setWidth(ceil(width) + 32, forSegmentAt: 0)
    }

    /// Title of the Save button of the system, localised by UIKit
    private static let saveTitle: String = {
        let uiKit = Bundle(for: UIButton.self)
        return uiKit.localizedString(forKey: "Save", value: "Save", table: nil)
    }()

    /// The icons of the file and of Piwigo used by the Sync Metadata view, in monochrome
    /// and tinted by the segmented control like those of the upload parameters and settings
    @MainActor
    private func updateSegmentImages() {
        guard isViewLoaded else { return }
        let size = UIFontMetrics(forTextStyle: .body).scaledValue(for: 20)
        let items: [(SyncMetadataIcons.Item, String)] = Self.segmentOrder.map { mode in
            switch mode {
            case .file:
                return (.file, String(localized: "syncMetadata_file", comment: "File"))
            case .piwigo:
                return (.piwigo, String(localized: "syncMetadata_piwigo", comment: "Piwigo"))
            }
        }
        for (index, item) in items.enumerated() {
            guard let image = SyncMetadataIcons.monochromeImage(of: item.0, size: size) else { continue }
            image.accessibilityLabel = item.1
            segmentedControl.setImage(image, forSegmentAt: index)
            segmentedControl.setWidth(size + 28, forSegmentAt: index)
        }
    }

    /// Title of the card presenting the content
    @MainActor
    var contentTitle: String {
        switch effectiveMode {
        case .file:
            return String(localized: "metadataExtension_title", comment: "Metadata")
        case .piwigo:
            return String(localized: "imageDetailsView_title", comment: "Properties")
        }
    }


    // MARK: - Modes
    @MainActor
    @objc private func didSwitchMode() {
        guard Self.segmentOrder.indices.contains(segmentedControl.selectedSegmentIndex) else { return }
        let newMode = Self.segmentOrder[segmentedControl.selectedSegmentIndex]
        mode = newMode
        ImageVars.shared.metadataPanelMode = newMode.rawValue
        view.endEditing(true)
        updateSegmentImages()
        showMode()
        onContentChange?()
    }

    /// Shows the child of the mode, creating the editor of the properties the first time it is needed
    @MainActor
    private func showMode() {
        let mode = effectiveMode
        if mode == .piwigo { installPropertiesIfNeeded() }
        metadataViewController.view.isHidden = mode != .file
        propertiesViewController?.view.isHidden = mode != .piwigo
        updateActionButton()
        onModeChange?()
    }

    @MainActor
    private func installPropertiesIfNeeded() {
        guard propertiesViewController == nil, let image, let userData else { return }
        let editImageSB = UIStoryboard(name: "EditImageParamsViewController", bundle: nil)
        guard let propertiesVC = editImageSB.instantiateViewController(withIdentifier: "EditImageParamsViewController") as? EditImageParamsViewController
        else { preconditionFailure("Could not instantiate EditImageParamsViewController") }
        propertiesVC.isEmbedded = true
        propertiesVC.userData = userData
        propertiesVC.images = [image]
        propertiesVC.delegate = propertiesDelegate
        propertiesVC.onParametersChange = { [weak self] in self?.updateActionButton() }
        propertiesVC.onParametersSaved = { [weak self] in self?.updateActionButton() }
        propertiesViewController = propertiesVC
        measuredPropertiesHeight = 0
        embed(propertiesVC)

        // Lays out the table now so that the panel or the card is sized from its height,
        // not from the estimate, when the editor is first presented (no jump)
        if view.window != nil, let tableView = propertiesVC.editImageParamsTableView {
            view.layoutIfNeeded()
            tableView.layoutIfNeeded()
            if tableView.bounds.width > 0, tableView.contentSize.height > 0 {
                measuredPropertiesHeight = tableView.contentSize.height
            }
        }
        contentSizeObservation = propertiesVC.editImageParamsTableView?.observe(\.contentSize) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.updateMeasuredPropertiesHeight()
            }
        }
    }


    // MARK: - Actions
    @MainActor
    @objc private func didTapAction() {
        switch effectiveMode {
        case .file:     didTapSync()
        case .piwigo:   didTapSave()
        }
    }

    @MainActor
    private func didTapSync() {
        view.endEditing(true)
        onSync?()
    }

    @MainActor
    private func didTapSave() {
        guard let propertiesVC = propertiesViewController, propertiesVC.hasChanges else { return }
        view.endEditing(true)
        propertiesVC.doneEdit()
    }
}
