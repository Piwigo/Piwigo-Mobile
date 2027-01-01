//
//  ImageDetailViewController.swift
//  piwigo
//
//  Created by Spencer Baker on 2/21/15.
//  Copyright (c) 2015 bakercrew. All rights reserved.
//
//  Converted to Swift 5.3 by Eddy Lelièvre-Berna on 04/09/2021.
//

import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit

final class ImageDetailViewController: UIViewController
{
    var indexPath = IndexPath(item: 0, section: 0)
    var imageData: Image!
    var imageURL: URL?
    
    @IBOutlet weak var scrollView: UIScrollView!
    @IBOutlet weak var imageView: UIImageView!
    @IBOutlet weak var imageViewWidthConstraint: NSLayoutConstraint!
    @IBOutlet weak var imageViewHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var descContainer: ImageDescriptionView!
    @IBOutlet weak var progressView: PieProgressView!
    
    // Variable used to remember the position of the image on the screen
    //    private var imagePosition = CGPoint(x: 0.5, y: 0.5)
    
    // Variable used to dismiss the view when the scale is reduced
    // from less than 1.1 x miminumZoomScale to less than 0.9 x miminumZoomScale
    private var startingZoomScale = CGFloat(1)
    private var didRotateImage = false
    
    // Variable introduced to cope with iOS not updating view bounds
    // upon device rotation of preloaded page views
    /// Size of the window presenting this view, not of the key window
    /// which may belong to another scene of the app (e.g. two windows side by side).
    private lazy var viewSize: CGSize = view.windowBounds.size
    
    // While the metadata panel shares the screen, the photo fills its area, centred,
    // and is cropped on one axis if needed, instead of being fitted in the area.
    private var fillsArea = false
    
    // Pages kept in memory are resized when they appear again, not the first time
    /// (the page view controller has not been laid out yet).
    private var hasAppeared = false
    
    // Cached variables
    private lazy var scale = CGFloat.zero
    private lazy var imageSize = CGSize.zero
    lazy var previewSize: pwgImageSize = {
        let defaultSize = pwgImageSize(rawValue: ImageVars.shared.defaultImagePreviewSize) ?? .fullRes
        return usableSize(upTo: defaultSize)
    }()
    
    // Derivatives which the server failed to deliver, e.g. truncated files written by a failing image library:
    /// they are not requested again during the session, the next smaller size being requested instead.
    private static var failedDerivatives = Set<String>()
    
    private func key(of size: pwgImageSize) -> String {
        return "\(imageData.server?.uuid ?? "")-\(imageData.pwgID)-\(size.rawValue)"
    }
    
    /// Largest size available up to the wanted one which did not fail, down to the size of the thumbnail
    private func usableSize(upTo size: pwgImageSize) -> pwgImageSize {
        let thumbSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
        var candidate = imageData.thumbnailSize(ofMaxSize: size)
        while Self.failedDerivatives.contains(key(of: candidate)), candidate > thumbSize,
              let lower = pwgImageSize(rawValue: candidate.rawValue - 1) {
            candidate = imageData.thumbnailSize(ofMaxSize: lower)
        }
        return candidate
    }
    
    /// The server did not deliver the file of the preview: the next smaller size is requested
    /// A failure of the network is not held against the file: it may be fine the next time.
    @MainActor
    private func downloadDidFail(with error: PwgKitError) {
        switch error {
        case .unexpectedData, .invalidStatusCode:
            break
        default:
            return
        }
        Self.failedDerivatives.insert(key(of: previewSize))
        progressView.isHidden = true
        let size = usableSize(upTo: previewSize)
        guard size != previewSize else { return }
        previewSize = size
        loadAndDisplayHighResImage()
    }
    
    
    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Initialise scale, size, and display image of default preview size
        scale = max(view.traitCollection.displayScale, 1.0) * pwgImageSize.maxZoomScale
        imageSize = CGSizeMake(view.bounds.size.width * scale, view.bounds.size.height * scale)
        
        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        // Register font changes
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeContentSizeCategory),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Update description view colors if necessary
        descContainer.applyColorPalette(withImage: imageData)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // A page kept in memory has the size its container had when it last appeared
        /// and so have the views positioned relative to it, such as the description.
        if hasAppeared { fitViewToPageContainer() }
        
        // The metadata panel may have changed the area available to the photo
        /// Pages kept in memory while the panel was presented or closed still hold the previous
        /// size: the photo is placed again if the area changed.
        let imageVC = parent?.parent as? ImageViewController
        let newViewSize = imageVC?.photoAreaSize(forWindowSize: view.windowBounds.size) ?? view.windowBounds.size
        let newFillsArea = imageVC?.photoFillsArea ?? false
        if viewSize != newViewSize || fillsArea != newFillsArea {
            viewSize = newViewSize
            fillsArea = newFillsArea
            configScrollView()
        }
        
        // Load andd display image (resume download if needed)
        loadAndDisplayHighResImage()
        
        // Configure the description view before layouting subviews
        descContainer.config(withImage: imageData, inViewController: self, forVideo: false)
        
        // Hide/show the description view with the navigation bar
        updateDescriptionVisibility()
        
        // Keep the download progress below the rating
        progressView.transform = (parent?.parent as? ImageViewController)?.progressTransform ?? .identity
        
        // Set colors, fonts, etc.
        applyColorPalette()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        
        // Should this image be also displayed on the external screen?
        self.setExternalImageView()
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        
        // Animate change of view size and reposition image
        coordinator.animate(alongsideTransition: { [self] _ in
            // Should we update the description?
            if descContainer.descTextView.text.isEmpty == false {
                descContainer.config(withImage: imageData, inViewController: self, forVideo: false)
                descContainer.applyColorPalette(withImage: imageData)
            }
            
            // Preloaded page views not updated as expected!
            //            debugPrint("••> viewWillTransition: ")
            //            debugPrint("    Size: \(size.width) x \(size.height)")
            //            debugPrint("    Screen: \(view.bounds.width) x \(view.bounds.height)")
            
            // Update scale, insets and offsets
            self.viewSize = (parent?.parent as? ImageViewController)?.photoAreaSize(forWindowSize: size) ?? size
            self.fillsArea = (parent?.parent as? ImageViewController)?.photoFillsArea ?? false
            configScrollView()
            //            applyImagePositionInScrollView()
        })
    }
    
    /// Called when the area available to the photo changes, e.g. when the metadata panel moves
    func updateViewSize(_ size: CGSize, fillsArea: Bool) {
        guard viewSize != size || self.fillsArea != fillsArea else { return }
        viewSize = size
        self.fillsArea = fillsArea
        configScrollView()
    }
    
    override func didReceiveMemoryWarning() {
        // Replace high-res image by thumbnail image in cache until the next lower version is loaded
        let thumbSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
        self.setImageView(with: self.imageData.cachedThumbnail(ofSize: thumbSize) ?? pwgImageType.image.placeHolder)
        
        // Look for the first available image of lower resolution
        let smallerSize = pwgImageSize(rawValue: max(pwgImageSize.medium.rawValue, previewSize.rawValue - 1)) ?? .medium
        previewSize = usableSize(upTo: smallerSize)
        
        // Store for future use
        ImageVars.shared.defaultImagePreviewSize = previewSize.rawValue
        
        // Replace high-resolution image
        loadAndDisplayHighResImage()
    }
    
    deinit {
        // Unregister all observers
        /// The image data and the image of the view are released with the view controller.
        NotificationCenter.default.removeObserver(self)
        #if DEBUG
        debugPrint("••> ImageDetailViewController released memory")
        #endif
    }
    
    
    // MARK: - Image Management
    @MainActor
    private func loadAndDisplayHighResImage() {
        // Check if we already have the high-resolution image in cache
        if let wantedImage = imageData.cachedThumbnail(ofSize: previewSize) {
            // Show high-resolution image in cache
            let cachedImage = ImageUtilities.downsample(image: wantedImage, to: imageSize)
            setImageView(with: cachedImage)
        } else {
            // Display thumbnail image which should be in cache
            let thumbSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
            self.setImageView(with: self.imageData.cachedThumbnail(ofSize: thumbSize) ?? pwgImageType.image.placeHolder)
            
            // Download high-resolution image
            self.imageURL = self.imageData.url(for: previewSize)
            if let imageURL = self.imageURL {
                requestHighResImage(at: imageURL)
            }
        }
    }
    
    /// Downloads the file of the page again if it has disappeared from the cache,
    /// e.g. when an update of the image data deleted the cached files after the page showed the photo.
    @MainActor
    func downloadHighResImageIfMissing() {
        guard let fileURL = imageData.cacheURL(ofSize: previewSize),
              FileManager.default.fileExists(atPath: fileURL.path) == false,
              let imageURL = imageData.url(for: previewSize)
        else { return }
        self.imageURL = imageURL
        Task {
            guard await ImageDownloader.shared.isDownloading(atURL: imageURL) == false else { return }
            requestHighResImage(at: imageURL)
        }
    }
    
    /// A page asking again for its file replaces its own handlers instead of adding others
    private func requestHighResImage(at imageURL: URL) {
        let requester = ObjectIdentifier(self)
        Task {
            await ImageDownloader.shared.getImage(withID: imageData.pwgID, ofSize: previewSize, type: .image, atURL: imageURL,
                                                  fromServer: imageData.server?.uuid, fileSize: imageData.fileSize,
                                                  requestedBy: requester) { @Sendable [weak self = self] fractionCompleted in
                Task { @MainActor in
                    guard let self else { return }
                    self.updateProgressView(with: fractionCompleted)
                }
            }
            completion: { [weak self = self] cachedImageURL in
                Task { @MainActor in
                    guard let self else { return }
                    self.downsampleImage(atURL: cachedImageURL)
                    // The metadata of the file may now be known
                    (self.parent?.parent as? ImageViewController)?.metadataFilesDidChange(of: self.imageData)
                }
            }
            failure: { @Sendable [weak self = self] error in
                Task { @MainActor in
                    self?.downloadDidFail(with: error)
                }
            }
        }
    }
    
    private func updateProgressView(with fractionCompleted: Float) {
        //        debugPrint("••> Loading image \(imageData.pwgID): \(fractionCompleted)%")
        DispatchQueue.main.async { [self] in
            // Show download progress
            self.progressView.progress = fractionCompleted
        }
    }
    
    private func downsampleImage(atURL fileURL: URL) {
        let cachedImage = ImageUtilities.downsample(imageAt: fileURL, to: self.imageSize, for: .image)
        DispatchQueue.main.async { [self] in
            // Hide progress view
            self.progressView.isHidden = true
            // Replace thumbnail with high-resolution image
            self.setImageView(with: cachedImage)
        }
    }
    
    @MainActor
    private func setImageView(with image: UIImage) {
        // Any change?
        if imageView.image?.size == image.size {
            return
        }
        
        // Set image view
        imageView.image = image
        imageView.frame.size = image.size
        imageViewWidthConstraint.constant = image.size.width
        imageViewHeightConstraint.constant = image.size.height
        //        debugPrint("••> imageView: \(image.size.width) x \(image.size.height)")
        
        // Set scroll view content size
        scrollView.contentSize = image.size
        
        // Prevents scrolling image at minimum scale
        // Will be unlocked when starting zooming
        scrollView.isScrollEnabled = false
        
        // Set scroll view scale and range
        configScrollView()
        
        #if DEBUG
        let deviceType = UIDevice().modelName
        guard deviceType == "iPad Pro 11-inch (M5) (Wi-Fi + Cellular)",
              ["Clos de Vougeot", "Erice - 012"].contains(imageData.title.string)
        else { return }
        
        // Get current scale
        let scale = scrollView.zoomScale * 1.15
        
        // Zoom in for producing screenshot
        let point = CGRect(x: imageView.bounds.midX, y: imageView.bounds.midY, width: 0, height: 0)
        let scrollSize = scrollView.frame.size
        let size = CGSize(width: scrollSize.width / scale,
                          height: scrollSize.height / scale)
        let origin = CGPoint(x: point.minX - size.width / 2,
                             y: point.minY - size.height / 2)
        scrollView.zoom(to:CGRect(origin: origin, size: size), animated: true)
        #endif
    }
    
    @MainActor
    func rotateImageView(by angle: CGFloat, completion: @escaping () -> Void) {
        // Check if we already have the high-resolution image in cache
        var cachedImage: UIImage?
        if let wantedImage = imageData.cachedThumbnail(ofSize: previewSize) {
            // Downsample image in cache if needed
            cachedImage = ImageUtilities.downsample(image: wantedImage, to: imageSize)
        } else {
            // Display thumbnail image which should be in cache
            let thumbSize = pwgImageSize(rawValue: AlbumVars.shared.defaultThumbnailSize) ?? .thumb
            cachedImage = self.imageData.cachedThumbnail(ofSize: thumbSize) ?? pwgImageType.image.placeHolder
        }
        guard let cachedImage = cachedImage,
              let imageSize = imageView?.image?.size
        else {
            // Reset image view with rotated image
            self.didRotateImage = false
            // Hide HUD
            completion()
            return
        }
        
        // Rotate image keeping it displayed in fullscreen
        let widthScale = viewSize.width / imageSize.height
        let heightScale = viewSize.height / imageSize.width
        let newMinScale = min(widthScale, heightScale)
        UIView.animate(withDuration: 0.4) { [self] in
            self.imageView.transform = CGAffineTransform(rotationAngle: -angle).scaledBy(x: newMinScale, y: newMinScale)
        }
        completion: { [self] _ in
            // Reset image view with rotated image
            self.didRotateImage = true
            self.setImageView(with: cachedImage)
            
            // Hide HUD
            completion()
        }
    }
    
    /*
     This method calculates the zoom scale for the scroll view.
     A zoom scale of 1 indicates that the content displays at its normal size.
     A zoom scale of less than 1 shows a zoomed-out version of the content,
     and a zoom scale greater than 1 shows the content zoomed in.
     */
    func configScrollView() {
        // Initialisation
        guard let imageSize = imageView?.image?.size else { return }
        scrollView.isPagingEnabled = false    // Do not stop on multiples of the scroll view’s bounds
        scrollView.contentInsetAdjustmentBehavior = .never  // Do not add/remove safe area insets
        
        // Calc new zoom scale range
        scrollView.bounds = view.bounds
        let widthScale = viewSize.width / imageSize.width
        let heightScale = viewSize.height / imageSize.height
        let minScale = fillsArea ? max(widthScale, heightScale) : min(widthScale, heightScale)
        let maxScale = max(widthScale, heightScale)
        
        // Calc zoom scale change
        var zoomFactor = 1.0
        if scrollView.zoomScale > 1e-6, scrollView.minimumZoomScale > 1e-6 {
            zoomFactor = scrollView.zoomScale / scrollView.minimumZoomScale
        }
        
        // Set zoom scale range
        scrollView.minimumZoomScale = minScale
        scrollView.maximumZoomScale = fillsArea ? max(maxScale, 1, 2 * minScale) : max(maxScale, 1)
        //        debugPrint("••> Did reset scrollView scale: ")
        //        debugPrint("    Scale: \(scrollView.minimumZoomScale) to \(scrollView.maximumZoomScale); now: \(scrollView.zoomScale); soon x \(zoomFactor)")
        //        debugPrint("    Offset: \(scrollView.contentOffset)")
        //        debugPrint("    Inset : \(scrollView.contentInset)")
        
        // Next line calls scrollViewDidZoom() if zoomScale has changed
        let newZoomScale = minScale * zoomFactor
        if scrollView.zoomScale != newZoomScale {
            scrollView.zoomScale = newZoomScale
        } else {
            updateScrollViewInset()
        }
    }
    
    private func updateScrollViewInset() {
        guard let imageSize = imageView?.image?.size,
              imageSize.width != 0, imageSize.height != 0,
              scrollView.zoomScale != 0
        else {
            //            imagePosition = CGPoint.zero
            return
        }
        
        // Center image horizontally
        let imageWidth: CGFloat = imageSize.width * scrollView.zoomScale
        let leftWidth: CGFloat = (viewSize.width - imageWidth) / 2
        let horizontalSpace = max(0, leftWidth).rounded(.towardZero)
        scrollView.contentInset.left = horizontalSpace
        scrollView.contentInset.right = horizontalSpace
        if horizontalSpace > 0 {
            scrollView.contentOffset.x = -horizontalSpace
        } else if fillsArea, scrollView.zoomScale <= scrollView.minimumZoomScale * 1.001 {
            // Photo wider than its area: keep the middle
            scrollView.contentOffset.x = (imageWidth - viewSize.width) / 2
        } else if didRotateImage {
            scrollView.contentOffset.x = 0.0
        }
        
        // Center image vertically
        let imageHeight: CGFloat = imageSize.height * scrollView.zoomScale
        let leftHeight: CGFloat = (viewSize.height - imageHeight) / 2
        let verticalSpace = max(0, leftHeight).rounded(.towardZero)
        scrollView.contentInset.top = verticalSpace
        scrollView.contentInset.bottom = verticalSpace
        if verticalSpace > 0 {
            scrollView.contentOffset.y = -verticalSpace
        } else if fillsArea, scrollView.zoomScale <= scrollView.minimumZoomScale * 1.001 {
            // Photo taller than its area: keep the middle
            scrollView.contentOffset.y = (imageHeight - viewSize.height) / 2
        } else if didRotateImage {
            scrollView.contentOffset.y = 0.0
        }
        
        if fillsArea {
            scrollView.isScrollEnabled = scrollView.zoomScale > scrollView.minimumZoomScale * 1.001
        }
        if isScrollLocked {
            scrollView.isScrollEnabled = false
        }
        
        // Reset flag
        didRotateImage = false
        
        // For debugging
        //        debugPrint("••> Did updateScrollViewInset: ")
        //        debugPrint("    View: \(viewSize.width) x \(viewSize.height)")
        //        debugPrint("    Offset: \(scrollView.contentOffset)")
        //        debugPrint("    Inset : \(scrollView.contentInset)")
        
        // Remember position of image
        //        calcImagePositionInScrollView()
    }
    
    /// The photo does not scroll while the metadata are presented
    private var isScrollLocked: Bool {
        return (parent?.parent as? ImageViewController)?.isMetadataShown ?? false
    }
    
    /// Called when the metadata are presented or closed
    @MainActor
    func updateScrollLock() {
        scrollView.isScrollEnabled = isScrollLocked == false
            && scrollView.zoomScale > scrollView.minimumZoomScale * 1.001
    }
    
    func updateImageMetadata(with imageData: Image) {
        // Update image description
        descContainer.config(withImage: imageData, inViewController: self, forVideo: false)
    }
    
    
    // MARK: - Gestures Management
    func updateDescriptionVisibility() {
        // Hide/show the description view with the navigation bar
        if descContainer.descTextView.text.isEmpty == false {
            descContainer.isHidden = isPageHidingOverlays
        }
    }
    
    func didTapTwice(_ gestureRecognizer: UIGestureRecognizer) {
        // Get current scale
        let scale = min(scrollView.zoomScale * 1.5, scrollView.maximumZoomScale)
        
        // Should we zoom in?
        if scale != scrollView.zoomScale {
            // Let's zoom in…
            let point = gestureRecognizer.location(in: imageView)
            let scrollSize = scrollView.frame.size
            let size = CGSize(width: scrollSize.width / scale,
                              height: scrollSize.height / scale)
            let origin = CGPoint(x: point.x - size.width / 2,
                                 y: point.y - size.height / 2)
            scrollView.zoom(to:CGRect(origin: origin, size: size), animated: true)
        }
        else {
            // Let's zoom out…
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
        }
    }
    
    
    // MARK: - Content Sizes
    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        // Apply changes
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            // Configure the description view before layouting subviews
            self.descContainer.config(withImage: self.imageData, inViewController: self, forVideo: false)
        }
    }


    // MARK: - External Image Management
    @MainActor
    private func setExternalImageView() {
        // Get scene role of external display
        var wantedRole: UISceneSession.Role!
        if #available(iOS 16.0, *) {
            wantedRole = .windowExternalDisplayNonInteractive
        } else {
            // Fallback on earlier versions
            wantedRole = .windowExternalDisplay
        }
        
        // Get scene of external display
        let scenes = UIApplication.shared.connectedScenes.filter({$0.session.role == wantedRole})
        guard let sceneDelegate = scenes.first?.delegate as? ExternalDisplaySceneDelegate,
              let windowScene = scenes.first as? UIWindowScene
        else { return }
        
        // Add image view to external screen
        if let imageVC = windowScene.rootViewController() as? ExternalDisplayViewController {
            // Configure external display view controller
            imageVC.imageData = imageData
            imageVC.configImage()
        }
        else {
            // Create external display view controller
            let imageSB = UIStoryboard(name: "ExternalDisplayViewController", bundle: nil)
            guard let imageVC = imageSB.instantiateViewController(withIdentifier: "ExternalDisplayViewController") as? ExternalDisplayViewController
            else { preconditionFailure("Could not load ExternalDisplayViewController") }
            imageVC.imageData = imageData
            
            // Create window and make it visible
            let window = UIWindow(windowScene: windowScene)
            window.rootViewController = imageVC
            sceneDelegate.initExternalDisplay(with: window)
        }
    }
}


// MARK: - UIScrollViewDelegate Methods
/// https://developer.apple.com/library/archive/documentation/WindowsViews/Conceptual/UIScrollView_pg/Introduction/Introduction.html#//apple_ref/doc/uid/TP40008179-CH1-SW1
extension ImageDetailViewController: UIScrollViewDelegate
{
    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        return imageView
    }
    
    // Zooming of the content in the scroll view is about to commence
    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        // Allows scrolling zoomed image, except while the metadata are presented
        scrollView.isScrollEnabled = isScrollLocked == false
        // Store zoom scale value before starting zooming
        startingZoomScale = scrollView.zoomScale
    }
    
    // The scroll view’s zoom factor changed
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        if scrollView.zoomScale < 0.9 * scrollView.minimumZoomScale,
           startingZoomScale < 1.1 * scrollView.minimumZoomScale {
            dismiss(animated: true)
            return
        }
        
        // Hide navigation bar, toolbar and description if needed
        if navigationController?.isNavigationBarHidden == false,
           scrollView.zoomScale > scrollView.minimumZoomScale {
            /// The metadata panel keeps the bars: a zoom set by the layout must not close it
            if let imageVC = parent?.parent as? ImageViewController,
                   imageVC.metadataPanel.isPresentedOrOpening == false {
                imageVC.didTapOnce()
            }
        }
        
        // Keep image centred
        updateScrollViewInset()
    }
    
    // Zooming of the content in the scroll view completed
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        // Limit the zoom scale
        if scrollView.zoomScale < 0.9 * scrollView.minimumZoomScale,
           startingZoomScale < 1.1 * scrollView.minimumZoomScale {
            dismiss(animated: true)
        } else if scale <= scrollView.minimumZoomScale {
            scrollView.zoomScale = scrollView.minimumZoomScale
            updateScrollViewInset()
        } else if scale > scrollView.maximumZoomScale {
            scrollView.zoomScale = scrollView.maximumZoomScale
            updateScrollViewInset()
        } else {
            updateScrollViewInset()
        }
    }
    
//    private func calcImagePositionInScrollView() {
//        guard let imageSize = imageView?.image?.size,
//              imageSize.width != 0, imageSize.height != 0,
//              scrollView.zoomScale != 0
//        else {
//            imagePosition = CGPoint(x: 0.5, y: 0.5)
//            return
//        }
//
//        let displayedImageWidth = imageSize.width * scrollView.zoomScale
//        let displayedImageHeight = imageSize.height * scrollView.zoomScale
//        imagePosition = CGPoint(x: (scrollView.contentOffset.x + view.bounds.width / 2) / displayedImageWidth,
//                                y: (scrollView.contentOffset.y + view.bounds.height / 2) / displayedImageHeight)
//        debugPrint("    Position: \(imagePosition)")
//    }
    
//    private func applyImagePositionInScrollView() {
//        guard let imageSize = imageView?.image?.size,
//              imageSize.width != 0, imageSize.height != 0,
//              scrollView.zoomScale != 0
//        else {
//            imagePosition = CGPoint.zero
//            return
//        }
//
//        // Offset image position if needed
//        let displayedImageWidth = imageSize.width * scrollView.zoomScale
//        var horizontalOffset = imagePosition.x * displayedImageWidth - view.bounds.width / 2
//        let minX = (view.bounds.width + scrollView.contentInset.left / 2) / displayedImageWidth
//        if minX > 0, minX < 1 {
//            if imagePosition.x < minX {
//                horizontalOffset = minX * displayedImageWidth  - view.bounds.width / 2
//            } else if imagePosition.x > 1 - minX {
//                horizontalOffset = (1 - minX) * displayedImageWidth  - view.bounds.width / 2
//            }
//        }
//        horizontalOffset += scrollView.contentInset.left
//        debugPrint("••> horizontal: ", displayedImageWidth, imagePosition.x, minX, horizontalOffset)
//
//        let displayedImageHeight = imageSize.height * scrollView.zoomScale
//        var verticalOffset = imagePosition.y * displayedImageHeight - view.bounds.height / 2
//        let minY = (view.bounds.height + scrollView.contentInset.top / 2) / displayedImageHeight
//        if minY > 0, minY < 1 {
//            if imagePosition.y < minY {
//                verticalOffset = minY * displayedImageHeight  - view.bounds.height / 2
//            } else if imagePosition.y > 1 - minY {
//                verticalOffset = (1 - minY) * displayedImageHeight  - view.bounds.height / 2
//            }
//        }
//        verticalOffset += scrollView.contentInset.top
//        debugPrint("••> vertical: ", displayedImageHeight, imagePosition.y, minY, verticalOffset)
//
//        scrollView.contentOffset = CGPoint(x: horizontalOffset, y: verticalOffset)
//    }
}
