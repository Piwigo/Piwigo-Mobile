//
//  SyncMetadataComparisonTableViewCell.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 13/12/2026.
//  Copyright © 2026 Piwigo.org. All rights reserved.
//
//  Sync Metadata of a selection: above the rule of a property, the photos with the value held by Piwigo
//  and the one written in the file, so that the user sees what the rule will do.
//

import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit

// MARK: - Table View Cell
/// A horizontal collection of the selected photos, each presenting the values of a property
final class SyncMetadataComparisonTableViewCell: UITableViewCell
{
    /// A photo and the texts of its values
    struct Entry {
        let image: Image
        let piwigoValue: String
        let fileValue: String
        /// What the sync does with the values, nil when the photo is not synced
        let direction: Direction?
    }

    enum Direction {
        /// Both sides hold the same value
        case identical
        /// The values differ but are kept
        case unchanged
        /// The value of the file goes to Piwigo
        case toPiwigo
        /// The value of Piwigo goes to the file
        case toFile
        /// Both sides change, e.g. when the tags are merged
        case both
    }

    private let collectionView: UICollectionView
    private var entries = [Entry]()
    private var canRemove = false
    private var onRemove: ((Int64) -> Void)?
    /// Keeps the position of the collection when the table reloads its section
    private var onScroll: ((CGFloat) -> Void)?
    private var startingScrollingOffset = CGPoint.zero

    static let itemHeight: CGFloat = 152
    private static let verticalInset: CGFloat = 12
    private var margin: CGFloat { AlbumVars.shared.kImageDetailsMarginsSpacing }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = AlbumVars.shared.kImageDetailsCellSpacing
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        selectionStyle = .none
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.isDirectionalLockEnabled = true
        collectionView.decelerationRate = .fast
        collectionView.register(UINib(nibName: "SyncMetadataComparisonTableViewCell", bundle: nil),
                                forCellWithReuseIdentifier: "SyncMetadataComparisonCollectionViewCell")
        collectionView.dataSource = self
        collectionView.delegate = self
        contentView.addSubview(collectionView)
        let height = collectionView.heightAnchor.constraint(equalToConstant: Self.itemHeight)
        height.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.verticalInset),
            contentView.bottomAnchor.constraint(equalTo: collectionView.bottomAnchor, constant: Self.verticalInset),
            height
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The width of the photos depends on the one of the cell, which is only known once the table has laid it out
    private var laidOutWidth = CGFloat.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width != laidOutWidth else { return }
        laidOutWidth = bounds.width
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// - Parameter canRemove: true presents the buttons removing a photo from the selection
    /// - Parameter offset: the position of the collection to restore
    func configure(with entries: [Entry], canRemove: Bool, offset: CGFloat,
                   onRemove: @escaping (Int64) -> Void, onScroll: @escaping (CGFloat) -> Void) {
        backgroundColor = PwgColor.cellBackground
        self.entries = entries
        self.canRemove = canRemove
        self.onRemove = onRemove
        self.onScroll = onScroll
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        let maxOffset = max(0, collectionView.contentSize.width - collectionView.bounds.width)
        collectionView.contentOffset = CGPoint(x: min(offset, maxOffset), y: 0)
    }
}


// MARK: - UICollectionViewDataSource Methods
extension SyncMetadataComparisonTableViewCell: UICollectionViewDataSource
{
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return entries.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "SyncMetadataComparisonCollectionViewCell",
                                                            for: indexPath) as? SyncMetadataComparisonCollectionViewCell
        else { preconditionFailure("Could not load SyncMetadataComparisonCollectionViewCell") }
        let entry = entries[indexPath.item]
        cell.configure(with: entry, canRemove: canRemove) { [weak self] imageID in
            self?.onRemove?(imageID)
        }
        return cell
    }
}


// MARK: - UICollectionViewDelegateFlowLayout Methods
extension SyncMetadataComparisonTableViewCell: UICollectionViewDelegateFlowLayout
{
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        insetForSectionAt section: Int) -> UIEdgeInsets {
        return UIEdgeInsets(top: 0, left: margin, bottom: 0, right: margin)
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        // Same width as in the collection of Modify Properties
        return CGSize(width: AlbumUtilities.imageDetailsSize(forView: self), height: Self.itemHeight)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        onScroll?(scrollView.contentOffset.x)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        startingScrollingOffset = scrollView.contentOffset
    }

    /// Stops on a photo, as the collection of Modify Properties
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard entries.isEmpty == false else { return }
        let itemWidth = collectionView(collectionView, layout: collectionView.collectionViewLayout,
                                       sizeForItemAt: IndexPath(item: 0, section: 0)).width
        let pageWidth = itemWidth + AlbumVars.shared.kImageDetailsCellSpacing
        let offset = scrollView.contentOffset.x + scrollView.contentInset.left
        let proposedPage = offset / max(1, pageWidth)
        let snapDelta: CGFloat = offset > startingScrollingOffset.x ? 0.9 : 0.1
        let page = floor(proposedPage + snapDelta) == floor(proposedPage) ? floor(proposedPage) : floor(proposedPage + 1)
        let maxOffset = max(0, scrollView.contentSize.width - scrollView.bounds.width)
        unsafe targetContentOffset.pointee = unsafe CGPoint(x: min(pageWidth * page, maxOffset), y: targetContentOffset.pointee.y)
    }
}


// MARK: - Collection View Cell
/// A photo: its thumbnail, then the value held by Piwigo and the one written in its file, each next to its icon.
/// The layout is the one of the collection of Modify Properties, see SyncMetadataComparisonTableViewCell.xib.
final class SyncMetadataComparisonCollectionViewCell: UICollectionViewCell
{
    @IBOutlet private weak var imageThumbnailView: UIView!
    @IBOutlet private weak var imageThumbnail: UIImageView!
    @IBOutlet private weak var imageDetails: UIView!
    @IBOutlet private weak var piwigoLabel: UILabel!
    @IBOutlet private weak var fileLabel: UILabel!
    @IBOutlet private weak var piwigoIconView: UIView!
    @IBOutlet private weak var fileIconView: UIView!
    @IBOutlet private weak var fileIcon: UIImageView!
    /// Lines on each side of the symbol presenting what the sync does, between the Piwigo and File values
    @IBOutlet private weak var separatorLeft: UIView!
    @IBOutlet private weak var separatorRight: UIView!
    @IBOutlet private weak var directionIcon: UIImageView!
    @IBOutlet private weak var removeButtonView: UIView!
    @IBOutlet private weak var removeImageButton: UIButton!

    private var imageID = Int64.zero
    private var onRemove: ((Int64) -> Void)?
    private var direction: SyncMetadataComparisonTableViewCell.Direction?

    override func awakeFromNib() {
        super.awakeFromNib()
        // Nibs are loaded on the main thread, but awakeFromNib() is not isolated
        MainActor.assumeIsolated {
            contentView.layer.cornerRadius = 10
            separatorLeft.isAccessibilityElement = false
            separatorRight.isAccessibilityElement = false
            directionIcon.isAccessibilityElement = false
            fileIcon.image = Self.symbol("richtext.page")
            
            // VoiceOver reads each value with the name of its side
            piwigoLabel.isAccessibilityElement = true
            fileLabel.isAccessibilityElement = true
        }

        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
    }

    @MainActor
    @objc func applyColorPalette() {
        // Colours of the collection of Modify Properties on a cell background
        imageThumbnailView.backgroundColor = PwgColor.background
        imageDetails.backgroundColor = PwgColor.background
        piwigoIconView.backgroundColor = PwgColor.background
        fileIconView.backgroundColor = PwgColor.background
        fileIcon.tintColor = PwgColor.leftLabel
        separatorLeft.backgroundColor = PwgColor.cellBackground
        separatorRight.backgroundColor = PwgColor.cellBackground
        setDirectionIcon()
        removeButtonView.backgroundColor = PwgColor.cellBackground
        piwigoLabel.textColor = PwgColor.leftLabel
        fileLabel.textColor = PwgColor.leftLabel
    }

    func configure(with entry: SyncMetadataComparisonTableViewCell.Entry, canRemove: Bool,
                   onRemove: @escaping (Int64) -> Void) {
        imageID = entry.image.pwgID
        self.onRemove = onRemove
        removeButtonView.isHidden = canRemove == false
        applyColorPalette()

        // Values, the icons being presented next to the labels
        piwigoLabel.text = entry.piwigoValue
        fileLabel.text = entry.fileValue
        piwigoLabel.accessibilityLabel = String(localized: "syncMetadata_piwigo", comment: "Piwigo") + ", " + entry.piwigoValue
        fileLabel.accessibilityLabel = String(localized: "syncMetadata_file", comment: "File") + ", " + entry.fileValue

        // What the sync does
        direction = entry.direction
        setDirectionIcon()

        // Thumbnail from the cache or downloaded
        imageThumbnail.image = nil
        loadThumbnail(of: entry.image)
    }

    /// Arrows in orange when values move, = or ≠ in grey when nothing changes
    private func setDirectionIcon() {
        let name: String?
        switch direction {
        case .identical:    name = "equal"
        case .unchanged:    name = "notequal"
        case .toPiwigo:     name = "arrowshape.up.fill"
        case .toFile:       name = "arrowshape.down.fill"
        case .both:         name = "arrow.up.arrow.down"
        case nil:           name = nil
        }
        directionIcon.image = name.flatMap { Self.symbol($0) }
        switch direction {
        case .toPiwigo, .toFile, .both:
            directionIcon.tintColor = PwgColor.leftLabel
        default:
            directionIcon.tintColor = PwgColor.rightLabel
        }
    }

    /// A system symbol, or its copy in the assets before iOS 17
    private static func symbol(_ name: String) -> UIImage? {
        return UIImage(systemName: name) ?? UIImage(named: name)
    }

    private func loadThumbnail(of imageData: Image) {
        imageThumbnail.layoutIfNeeded()   // Ensure imageView in its final size
        let scale = max(imageThumbnail.traitCollection.displayScale, 1.0)
        let cellSize = CGSize(width: imageThumbnail.bounds.width * scale, height: imageThumbnail.bounds.height * scale)
        let thumbnailSize = pwgImageSize(rawValue: AlbumVars.shared.defaultAlbumThumbnailSize) ?? .medium
        let imageID = imageData.pwgID
        /// The cell identifies itself so that a new request replaces the handlers of its previous one
        let requester = ObjectIdentifier(self)
        Task { [weak self] in
            await ImageDownloader.shared.getImage(withID: imageID, ofSize: thumbnailSize, type: .image,
                                                  atURL: imageData.url(forMaxSize: thumbnailSize),
                                                  fromServer: imageData.server?.uuid,
                                                  requestedBy: requester) { [weak self] cachedImageURL in
                Task { @MainActor in
                    guard let self, self.imageID == imageID else { return }
                    self.imageThumbnail.image = ImageUtilities.downsample(imageAt: cachedImageURL, to: cellSize, for: .image)
                }
            }
            failure: { @Sendable [weak self] _ in
                Task { @MainActor in
                    guard let self, self.imageID == imageID else { return }
                    self.imageThumbnail.image = pwgImageType.image.placeHolder
                }
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageThumbnail.image = nil
        piwigoLabel.text = ""
        fileLabel.text = ""
    }

    @IBAction func removeImage() {
        onRemove?(imageID)
    }
}
