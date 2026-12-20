//
//  PlayerViewControllerCoordinator.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 23/07/2023.
//  Copyright © 2023 Piwigo.org. All rights reserved.
//

import AVFoundation
import AVKit
import PwgKit
import PwgAPIKit

@MainActor
protocol PlayerViewControllerCoordinatorDelegate: AnyObject {
    func playerViewControllerCoordinator(_ coordinator: PlayerViewControllerCoordinator,
                                         restoreUIForPIPStop completion: @escaping (Bool) -> Void)
}

// See WWDC 2019 session 503: Delivering Intuitive Media Playback with AVKit
@MainActor
final class PlayerViewControllerCoordinator: NSObject {
    
    static let logger = PwgLogger(subsystem: "org.piwigo", category: String(describing: PlayerViewControllerCoordinator.self))
    
    // MARK: - Properties
    weak var delegate: (any PlayerViewControllerCoordinatorDelegate)?
    
    var video: Video
    private let timeScale = CMTimeScale(USEC_PER_SEC)
    private let videoHud = VideoHUD()
    private(set) var status: Status = [] {
        didSet {
            videoHud.status = status
            if oldValue.isBeingShown && !status.isBeingShown {
                playerViewControllerIfLoaded = nil
            }
            addVideoHUDToPlayerViewControllerIfNeeded()
        }
    }
//    private var imagePage: UIViewController?
//    private var imagePageContainer: UIView?
    
    // OptionSet describing the various states the app tracks in the VideoHUD.
    struct Status: OptionSet, CustomDebugStringConvertible {
        let rawValue: Int
        static let embeddedInline =         Status(rawValue: 1 << 0)    // i.e. in ImagePreviewController
        static let fullScreenActive =       Status(rawValue: 1 << 1)    // i.e. in full screen
        static let beingPresented =         Status(rawValue: 1 << 2)
        static let beingDismissed =         Status(rawValue: 1 << 3)
        static let pictureInPictureActive = Status(rawValue: 1 << 4)    // i.e. in PiP mode
        static let readyForDisplay =        Status(rawValue: 1 << 5)
        static let externalDisplayActive =  Status(rawValue: 1 << 6)    // i.e. in ExternalDisplayViewController
        
        static let descriptions: [(Status, String)] = [
            (.embeddedInline,           "Embedded Inline"),
            (.fullScreenActive,         "Full Screen Active"),
            (.beingPresented,           "Being Presented"),
            (.beingDismissed,           "Being Dismissed"),
            (.pictureInPictureActive,   "Picture In Picture Active"),
            (.readyForDisplay,          "Ready For Display"),
            (.externalDisplayActive,    "External Display active")
        ]
        
        var isBeingShown: Bool {
            return !intersection([.embeddedInline, .pictureInPictureActive,
                                  .externalDisplayActive, .fullScreenActive]).isEmpty
        }
        
        var debugDescription: String {
            var debugDescriptions = Status.descriptions.filter({ contains($0.0) }).map({ $0.1 })
            if isEmpty {
                debugDescriptions.append("Idle (Tap to full screen)")
            } else if !contains(.readyForDisplay) {
                debugDescriptions.append("NOT Ready For Display")
            }
            return debugDescriptions.joined(separator: "\n")
        }
    }
    
    private weak var fullScreenViewController: UIViewController?
    private var playerStatusObservation: NSKeyValueObservation?
    private var playerRetryStatusObservation: NSKeyValueObservation?
    private var playerDurationObservation: NSKeyValueObservation?
    private var playerSizeObservation: NSKeyValueObservation?
    private var playerTimeControlObservation: NSKeyValueObservation?
    private var playerMuteObservation: NSKeyValueObservation?
    private var playbackReadyObservation: NSKeyValueObservation?
    private var timeObserverToken: Any?
    private(set) var playerViewControllerIfLoaded: AVPlayerViewController? {
        didSet {
            guard playerViewControllerIfLoaded != oldValue else { return }
            
            // Invalidate the key value observers, delegate, player,
            // and status for the original player view controller.
            playerStatusObservation?.invalidate()
            playerStatusObservation = nil
            playerRetryStatusObservation?.invalidate()
            playerRetryStatusObservation = nil
            playerDurationObservation?.invalidate()
            playerDurationObservation = nil
            playerSizeObservation?.invalidate()
            playerSizeObservation = nil
            playerTimeControlObservation?.invalidate()
            playerTimeControlObservation = nil
            playerMuteObservation?.invalidate()
            playerMuteObservation = nil
            playbackReadyObservation?.invalidate()
            playbackReadyObservation = nil
            if oldValue?.delegate === self {
                oldValue?.delegate = nil
            }
            if oldValue?.hasContent(fromVideo: video) == true {
                oldValue?.player = nil
            }
            status = []
            
            autoreleasepool {
                // Set up the new playerViewController if needed
                guard let playerViewController = playerViewControllerIfLoaded
                else { return }
                
                // Initialisation
                playerViewController.delegate = self
                playerViewController.updatesNowPlayingInfoCenter = true
                
                // Create a player for the video
                if playerViewController.hasContent(fromVideo: video) == false {
                    // Prefer asset in cache if available
                    let asset: AVURLAsset
                    if FileManager.default.fileExists(atPath: video.cacheURL.path) {
                        asset = AVURLAsset(url: video.cacheURL, options: nil)
                    } else {
                        let options = [
                            AVURLAssetAllowsCellularAccessKey            : true,
                            AVURLAssetAllowsConstrainedNetworkAccessKey  : true,
                            AVURLAssetAllowsExpensiveNetworkAccessKey    : true,
                            AVURLAssetPreferPreciseDurationAndTimingKey  : true,
                            AVURLAssetReferenceRestrictionsKey           : NSNumber(value: AVAssetReferenceRestrictions.forbidCrossSiteReference.rawValue)
                        ] as [String: Any]
                        asset = AVURLAsset(url: video.pwgURL, options: options)
                        let loader = asset.resourceLoader
                        loader.setDelegate(self, queue: DispatchQueue(label: "org.piwigo.resourceLoader"))
                    }
                    
                    // Initialise player item
                    let playerItem = AVPlayerItem(asset: asset)
                    playerItem.preferredForwardBufferDuration = TimeInterval(5)
                    // Seek to the resume time *before* assigning the player to the view controller.
                    // This is more efficient, and provides a better user experience because the media only loads at the actual start time.
                    playerItem.seek(to: CMTime(seconds: video.resumeTime, preferredTimescale: timeScale),
                                    completionHandler: nil)
                    
                    // Add title and artwork if any
                    let titleItems = AVMetadataItem.metadataItems(from: playerItem.externalMetadata,
                                                                  filteredByIdentifier: .commonIdentifierTitle)
                    if titleItems.isEmpty {
                        playerItem.externalMetadata.append(metadataItemForMediaTitle())
                    }
                    let artworkItems = AVMetadataItem.metadataItems(from: playerItem.externalMetadata,
                                                                    filteredByIdentifier: .commonIdentifierArtwork)
                    if artworkItems.isEmpty {
                        let item = metadataItemForMediaArtwork()
                        playerItem.externalMetadata.append(item)
                    }
                    
                    // Create player minimizing stalling
                    let player = AVPlayer(playerItem: playerItem)
                    player.automaticallyWaitsToMinimizeStalling = true
                    
                    // Complete player controller settings
                    let start = CMTime(seconds: video.resumeTime, preferredTimescale: timeScale)
                    player.seek(to: start) { _ in
                        Self.onMain {
                            playerViewController.player = player
                            playerViewController.videoGravity = .resizeAspect
                            playerViewController.view.backgroundColor = .clear
                            playerViewController.view.tintColor = .white
                        }
                    }
                    
                    // In case the cached video file is not playable, delete it and replace item
                    playerStatusObservation = playerItem.observe(\.status,
                                                                  changeHandler: { [weak self] item, _ in
                        guard item.status == .failed else { return }
                        Self.onMain { [weak self] in
                        guard let self else { return }
                        
                        // Report the failure: the AVError which the system logs while
                        // looking for its localised description carries no detail.
                        PlayerViewControllerCoordinator.logger.error(self.playbackFailure(of: item, ofAsset: asset))
                        
                        // Only a cached file can be replaced by a stream from the server
                        guard asset.url == self.video.cacheURL else { return }
                        
                        // Delete cached file
                        try? FileManager.default.removeItem(at: asset.url)
                        // Create new resource loader
                        let pwgAsset = AVURLAsset(url: self.video.pwgURL, options: nil)
                        let loader = pwgAsset.resourceLoader
                        loader.setDelegate(self, queue: DispatchQueue(label: "org.piwigo.resourceLoader"))
                        let playerItem = AVPlayerItem(asset: pwgAsset)
                        playerViewController.player?.replaceCurrentItem(with: playerItem)
                        
                        // Keep observing: until now, a failure of the streamed item which
                        // replaces the cached file was reported nowhere. A separate observation
                        // is used so that this one is not reassigned while it is being called,
                        // and the stream is not replaced in turn: there is nothing left to try.
                        self.playerRetryStatusObservation = playerItem.observe(\.status,
                                                                              changeHandler: { [weak self] item, _ in
                            guard item.status == .failed else { return }
                            Self.onMain { [weak self] in
                                guard let self else { return }
                                PlayerViewControllerCoordinator.logger.error(self.playbackFailure(of: item, ofAsset: pwgAsset))
                            }
                        })
                        }
                    })
                    
                    // Observe video duration (the player may be ready before knowing the duration)
                    playerDurationObservation = playerItem.observe(\.duration, changeHandler: { [weak self] item, _ in
//                        debugPrint("••> Player item duration: \(item.duration.seconds)")
                        let duration = item.duration.seconds
                        guard duration.isFinite else { return }
                        Self.onMain { [weak self] in
                        guard let self, duration != self.video.duration
                        else { return }
                        // Store video duration, configure slider and play video if possible
//                        debugPrint("updatePlayerViewController.duration: \(duration), was \(self.video.duration)")
                        self.video.duration = duration
                        self.postVideoDuration()
                        self.updatePlayerViewController(duration: duration)
                        }
                    })
                    
                    // Observe video size (the player may be ready before knowing the duration
                    playerSizeObservation = playerViewController.observe(\.videoBounds, changeHandler: { [weak self] controller, _ in
                        Self.onMain { [weak self] in
//                        debugPrint("••> Player item size: \(controller.videoBounds.size)")
                        guard controller.videoBounds.size != .zero, let self,
                              controller.videoBounds.size != self.video.frameSize
                        else { return }
                        // Store video frame size, configure video container and play video if possible
//                        debugPrint("updatePlayerViewController.size: \(controller.videoBounds.size), was \(String(describing: self.video.frameSize))")
                        self.video.frameSize = controller.videoBounds.size
                        self.updatePlayerViewController(frameSize: controller.videoBounds.size)
                        }
                    })
                    
                    // Observe playback status
                    /// Not the rate: because automaticallyWaitsToMinimizeStalling is enabled,
                    /// the rate is set as soon as playback is requested, i.e. seconds before
                    /// the first frame is presented. timeControlStatus tells them apart.
                    playerTimeControlObservation = player.observe(\.timeControlStatus,
                                                                  changeHandler: { [weak self] player, _ in
                        Self.onMain { [weak self] in
                        guard let self else { return }
                        
                        // Explain a wait which the user sees but nothing else reports
                        if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                            PlayerViewControllerCoordinator.logger.notice("Video \(self.video.pwgID) is waiting to play: \(self.reasonForWaiting(of: player))")
                        }
                        
                        // Update play/pause button and loading indicator
                        let userInfo = ["pwgID"     : self.video.pwgID as Any,
                                        "playing"   : player.timeControlStatus == .playing,
                                        "buffering" : player.timeControlStatus == .waitingToPlayAtSpecifiedRate] as [String : Any]
                        NotificationCenter.default.post(name: .pwgVideoPlaybackStatus,
                                                        object: nil, userInfo: userInfo)
                        }
                    })
                    
                    // Observe playback mute option
                    playerMuteObservation = player.observe(\.isMuted, changeHandler: { [weak self] player, _ in
                        Self.onMain { [weak self] in
                        guard let self else { return }
                        // Store user preference for next use
                        if playerViewController.parent is VideoDetailViewController {
                            VideoVars.shared.isMuted = playerViewController.player?.isMuted ?? false
                        }
                        // Update mute button
                        let userInfo = ["pwgID" : self.video.pwgID as Any,
                                        "muted" : player.isMuted]  as [String : Any]
                        NotificationCenter.default.post(name: .pwgVideoMutedOrNot,
                                                        object: nil, userInfo: userInfo)
                        }
                    })
                    
                    // Add time observer. Invoke closure on the main queue every 0.1 s.
                    let interval = CMTime(seconds: 0.1, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
                    timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
                        // Update player transport UI
                        MainActor.assumeIsolated {
                            if let parent = playerViewController.parent as? VideoDetailViewController {
                                parent.videoControls.setCurrentTime(time.seconds)
                            } else if let parent = playerViewController.parent as? ExternalDisplayViewController {
                                parent.setCurrentTime(time.seconds)
                            }
                        }
                    }
                }
                
                // Update the player view contoller's ready-for-display status and start observing the property.
                if playerViewController.isReadyForDisplay {
                    // Remember status and hides HUD if needed
                    status.insert(.readyForDisplay)
                    // Play video if possible
                    updatePlayerViewController(frameSize: playerViewController.videoBounds.size)
                }
                
                playbackReadyObservation = playerViewController.observe(\.isReadyForDisplay, changeHandler: { [weak self] observed, _ in
                    Self.onMain { [weak self] in
                    guard let self else { return }
                    if observed.isReadyForDisplay {
                        // Remember status and hides HUD if needed
                        self.status.insert(.readyForDisplay)
                        // Play video if possible
                        self.video.duration = playerViewController.player?.currentItem?.duration.seconds ?? .nan
                        self.postVideoDuration()
                        self.video.frameSize = playerViewController.videoBounds.size == .zero ? nil : playerViewController.videoBounds.size
//                        debugPrint("updatePlayerViewController.duration: \(playerViewController.player?.currentItem?.duration.seconds ?? .nan), was \(self.video.duration) AND .size: \(String(describing: playerViewController.videoBounds.size == .zero ? nil : playerViewController.videoBounds.size)), was \(String(describing: self.video.frameSize))")
                        updatePlayerViewController()
                    } else {
                        // Remember status and shows HUD if needed
                        self.status.remove(.readyForDisplay)
                    }
                    }
                })
                
                // Update the VideoHUD with the current status.
                videoHud.status = status
            }
        }
    }

    
    // MARK: - Initialisation
    init(video: Video) {
        self.video = video
        super.init()

        // Observe system notifications for storing videos in cache
        NotificationCenter.default.addObserver(self, selector: #selector(didFinishPlaying(_:)),
                                               name: AVPlayerItem.didPlayToEndTimeNotification, object: nil)
    }
    
    // AVFoundation and KVO call back on the thread of their choosing, usually the main one.
    // Runs the body at once on the main thread, or dispatches it there otherwise.
    nonisolated private static func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            DispatchQueue.main.async(execute: body)
        }
    }
    
    // Create AVPlayerController only if necessary
    private func loadPlayerViewControllerIfNeeded() {
        if playerViewControllerIfLoaded == nil {
            playerViewControllerIfLoaded = AVPlayerViewController()
        }
    }
    
    // Initialise appropriate player view controller
    private func updatePlayerViewController(duration: TimeInterval? = nil,
                                            frameSize: CGSize? = nil) {
        // Initialisation
        guard let playerViewController = playerViewControllerIfLoaded else { return }
        let readyForDisplay = status.contains(.readyForDisplay)
        
        // Get current time position
        let currentTime = playerViewController.player?.currentTime().seconds ?? 0
        
        // Which video player controller?
        if let parent = playerViewController.parent as? VideoDetailViewController {
            DispatchQueue.main.async { [weak parent] in
                guard let parent else { return }
                
                // Video duration
                if let duration, duration.isFinite {
                    parent.video?.duration = duration
                    parent.videoControls.config(currentTime: currentTime, duration: duration)
                }
                
                // Video size
                if let frameSize, frameSize != CGSize.zero {
                    parent.video?.frameSize = frameSize
                    parent.configVideoViews()
                }
                
                // Play video?
                let hasDuration = (parent.video?.duration ?? .nan).isFinite
                let hasPresentationSize = (parent.video?.frameSize ?? .zero) != .zero
                if readyForDisplay, hasDuration, hasPresentationSize {
                    parent.presentVideoContainer()
                }
            }
        } else if let parent = playerViewController.parent as? ExternalDisplayViewController {
            DispatchQueue.main.async { [weak parent] in
                guard let parent else { return }
                
                // Video duration
                if let duration, duration.isFinite {
                    parent.config(currentTime: currentTime, duration: duration)
                }
                
                // Play video?
                let hasDuration = (parent.video?.duration ?? .nan).isFinite
                if readyForDisplay, hasDuration {
                    playerViewController.player?.rate = 1
                }
            }
        }
        
        // Hide image and show play button when ready
        let status = playerViewController.player?.timeControlStatus
        let userInfo = ["pwgID"     : self.video.pwgID as Any,
                        "playing"   : status == .playing,
                        "buffering" : status == .waitingToPlayAtSpecifiedRate,
                        "muted"     : playerViewController.player?.isMuted as Any] as [String : Any]
        NotificationCenter.default.post(name: .pwgVideoPlaybackStatus,
                                        object: nil, userInfo: userInfo)
    }
    
    // The duration of a video is not stored in cache: it is only known once the player
    // item provides it, which may happen after the video is presented. Notifies observers
    // so that the title view can present it as soon as it becomes available.
    private func postVideoDuration() {
        guard video.duration.isFinite else { return }
        let userInfo = ["pwgID"    : video.pwgID as Any,
                        "duration" : video.duration] as [String : Any]
        NotificationCenter.default.post(name: .pwgVideoDuration,
                                        object: nil, userInfo: userInfo)
        
        // The frame rate is read from the video track, then notified in turn
        if video.frameRate == nil {
            loadFrameRate()
        }
    }
    
    private var isLoadingFrameRate = false
    private func loadFrameRate() {
        guard isLoadingFrameRate == false,
              let asset = playerViewControllerIfLoaded?.player?.currentItem?.asset
        else { return }
        isLoadingFrameRate = true
        Task { @MainActor [weak self] in
            let track = try? await asset.loadTracks(withMediaType: .video).first
            let frameRate = try? await track?.load(.nominalFrameRate)
            guard let self else { return }
            self.isLoadingFrameRate = false
            guard let frameRate, frameRate > 0 else { return }
            self.video.frameRate = frameRate
            self.postVideoDuration()
        }
    }
    
    /// Names why the player waits instead of playing, which explains the delay between
    /// the moment playback is requested and the moment the first frame is presented.
    private func reasonForWaiting(of player: AVPlayer) -> String {
        switch player.reasonForWaitingToPlay {
        case .some(.toMinimizeStalls):          return "to minimise stalls"
        case .some(.evaluatingBufferingRate):   return "evaluating the buffering rate"
        case .some(.noItemToPlay):              return "no item to play"
        case .some(let other):                  return other.rawValue
        case .none:                             return "reason unknown"
        }
    }
    
    /// Describes why a player item failed, including the underlying error which usually
    /// carries the real cause (a truncated file, an HTTP status, a network error…).
    private func playbackFailure(of item: AVPlayerItem, ofAsset asset: AVURLAsset) -> String {
        var message = "Video \(video.pwgID) failed to play from \(asset.url.lastPathComponent)"
        if let error = item.error as NSError? {
            message += ": \(error.domain) \(error.code) \(error.localizedDescription)"
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
                message += " | underlying: \(underlying.domain) \(underlying.code) \(underlying.localizedDescription)"
            }
        } else {
            message += ": no error reported by the player item"
        }
        if let log = item.errorLog()?.extendedLogData(),
           let text = String(data: log, encoding: .isoLatin1), text.isEmpty == false {
            message += " | error log: \(text.replacingOccurrences(of: "\n", with: " "))"
        }
        return message
    }
    
    private func addVideoHUDToPlayerViewControllerIfNeeded() {
        if status.contains(.embeddedInline) || status.contains(.fullScreenActive) || status.contains(.externalDisplayActive),
           let playerViewController = playerViewControllerIfLoaded,
           let contentOverlayView = playerViewController.contentOverlayView,
           !videoHud.isDescendant(of: contentOverlayView) {
            playerViewController.contentOverlayView?.addSubview(videoHud)
            videoHud.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                videoHud.centerXAnchor.constraint(equalTo: contentOverlayView.centerXAnchor),
                videoHud.centerYAnchor.constraint(equalTo: contentOverlayView.centerYAnchor),
                videoHud.widthAnchor.constraint(equalTo: contentOverlayView.widthAnchor),
                videoHud.heightAnchor.constraint(equalTo: contentOverlayView.heightAnchor)
            ])
        }
    }
    
    func metadataItemForMediaTitle() -> AVMetadataItem {
        let metadataItem = AVMutableMetadataItem()
        metadataItem.value = video.title as NSString
        metadataItem.identifier = .commonIdentifierTitle
        return metadataItem
    }
    
    func metadataItemForMediaArtwork() -> AVMetadataItem {
        autoreleasepool {
            let metadataItem = AVMutableMetadataItem()
            if let data = video.artwork.pngData() {
                metadataItem.value = NSData(data: data)
            } else {
                metadataItem.value = NSData(data: UIImage(named: "piwigoLogo")!.pngData()!)
            }
            metadataItem.identifier = .commonIdentifierArtwork
            return metadataItem
        }
    }
    
    @objc nonisolated func didFinishPlaying(_ notification: Notification?) {
        guard notification?.name == AVPlayerItem.didPlayToEndTimeNotification,
              let playerItem = notification?.object as? AVPlayerItem
        else  { return }

        // The notification may be posted on any thread
        Self.onMain { [weak self] in
            self?.didFinishPlaying(asset: playerItem.asset)
        }
    }
    
    private func didFinishPlaying(asset: AVAsset) {
        // User did watch video until the end -> replay it?
        if VideoVars.shared.loopVideosOnDevice {
            playOrReplay()
        }
        
        // Store the video in cache if possible
        let cacheURL = video.cacheURL
        if let urlAsset = asset as? AVURLAsset, urlAsset.url == video.pwgURL,
           let assetCopy = asset.copy() as? AVAsset, assetCopy.isExportable {
            /// AVAsset isn't Sendable, but this copy is only used by the export task.
            nonisolated(unsafe) let videoAsset = assetCopy
            Task.detached(priority: .background) { [weak self] in
                // Get export session
//               let presets = AVAssetExportSession.exportPresets(compatibleWith: videoAsset)
                guard let exportSession = unsafe AVAssetExportSession(asset: videoAsset,
                                             presetName: AVAssetExportPresetHighestQuality) else { return }
                // Set parameters
                exportSession.outputFileType = .mov
                exportSession.shouldOptimizeForNetworkUse = true
                exportSession.timeRange = CMTimeRangeMake(start: .zero, duration: .positiveInfinity)
                exportSession.metadata = unsafe videoAsset.metadata
                exportSession.outputURL = cacheURL
 
                // Create intermediate directories if needed
                let fm = FileManager.default
                let dirURL = cacheURL.deletingLastPathComponent()
                if fm.fileExists(atPath: dirURL.path) == false {
                    #if DEBUG
                    debugPrint("••> Create directory \(dirURL.path)")
                    #endif
                    try? fm.createDirectory(at: dirURL, withIntermediateDirectories: true,
                                                attributes: nil)
                }
                
                // Delete existing file if it exists (incomplete previous attempt?)
                try? fm.removeItem(at: cacheURL)
 
                // Store video file in cache for reuse
                await exportSession.export()
                switch exportSession.status {
                case .waiting:
                    #if DEBUG
                    debugPrint("••> Video waiting to export more data… ;-)")
                    #endif
                    break
                case .exporting:
                    #if DEBUG
                    debugPrint("••> Video export is in progress… ;-)")
                    #endif
                    break
                case .completed:
                    #if DEBUG
                    debugPrint("••> Video stored in cache ;-)")
                    #endif
                    // Replace player item
                    Self.onMain { [weak self] in
                        if let playerViewController = self?.playerViewControllerIfLoaded {
                            let asset = AVURLAsset(url: cacheURL, options: nil)
                            let playerItem = AVPlayerItem(asset: asset)
                            if let resumeTime = playerViewController.player?.currentTime() {
                                playerItem.seek(to: resumeTime) {_ in
                                    Self.onMain {
                                        playerViewController.player?.replaceCurrentItem(with: playerItem)
                                    }
                                }
                            } else {
                                playerViewController.player?.replaceCurrentItem(with: playerItem)
                            }
                        }
                    }
                case .unknown, .failed, .cancelled:
                    #if DEBUG
                    debugPrint("••> Video not stored in cache: \(String(describing: exportSession.error)) — \(exportSession.outputURL?.absoluteString ?? "—?—")")
                    #endif
                @unknown default:
                    #if DEBUG
                    debugPrint("••> Video not stored in cache: Unknown error")
                    #endif
                }
            }
        }
    }
    
    func delete() {
        playerViewControllerIfLoaded?.player?.replaceCurrentItem(with: nil)
        playerViewControllerIfLoaded?.player = nil
        playerViewControllerIfLoaded = nil
    }
    
    deinit {
        let videoHud = videoHud
        Self.onMain {
            videoHud.removeFromSuperview()
        }
    }
    

    // MARK: - Utility Functions for some UIKit tasks that the coordinator manages
    // Present full screen, and then start playback. There's no need to change the modal presentation style
    // or set the transitioning delegate. AVPlayerViewController handles that automatically.
    func presentFullScreen(from presentingViewController: UIViewController) {
        guard !status.contains(.fullScreenActive) else { return }
        removeFromParentIfNeeded()
        loadPlayerViewControllerIfNeeded()
        guard let playerViewController = playerViewControllerIfLoaded else { return }
        presentingViewController.present(playerViewController, animated: true) {
            playerViewController.player?.play()
        }
    }
    
    // Use the standard UIKit view controller containment API to embed the player view controller inline.
    // Track the player view controller status for the embedded inline playback.
    func embedInline(in parent: UIViewController, container: UIView) {
        // Initialisation
        loadPlayerViewControllerIfNeeded()
        guard let playerViewController = playerViewControllerIfLoaded,
              playerViewController.parent != parent else { return }
        removeFromParentIfNeeded()
        
        // Settings depend on parent view controller
        playerViewController.showsPlaybackControls = false
        if parent is VideoDetailViewController {
            status.insert(.embeddedInline)
            playerViewController.allowsPictureInPicturePlayback = true
            playerViewController.player?.isMuted = VideoVars.shared.isMuted
        } else if parent is ExternalDisplayViewController {
            status.insert(.externalDisplayActive)
            playerViewController.allowsPictureInPicturePlayback = false
        }
        
        // Finalise the job
        parent.addChild(playerViewController)
        container.addSubview(playerViewController.view)
        playerViewController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            playerViewController.view.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            playerViewController.view.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            playerViewController.view.widthAnchor.constraint(equalTo: container.widthAnchor),
            playerViewController.view.heightAnchor.constraint(equalTo: container.heightAnchor)
        ])
        playerViewController.didMove(toParent: parent)
        
        // Required since iOS 16
        playerViewController.beginAppearanceTransition(true, animated: true)
        
        // Store parent and container for restoring image page when exiting fullscreen mode
//        imagePage = parent
//        imagePageContainer = container
    }
    
    // Play or replay the video if the end is reached
    func playOrReplay() {
        guard let player = playerViewControllerIfLoaded?.player,
              let duration = player.currentItem?.duration.seconds,
              let currentTime = player.currentItem?.currentTime().seconds else {
            return
        }
        
        // Did we reach the end of the video?
        if duration - currentTime < 0.1 {
            // Reached the end of the video
            let start = CMTime(seconds: 0, preferredTimescale: timeScale)
            player.seek(to: start) { success in
                if success {
                    player.play()
                }
            }
        } else {
            player.play()
        }
    }
    
    func isPlayingVideo() -> Bool {
        guard let player = playerViewControllerIfLoaded?.player else { return false }
        // A video which is still buffering is not paused: tapping the button has to stop it
        return player.timeControlStatus != .paused
    }
    
    func seekToTime(_ time: Double) {
        // Complete player controller settings
        guard let player = playerViewControllerIfLoaded?.player else {
            return
        }
        
        // Refuse a time which is not a number: CMTime(seconds:preferredTimescale:) turns
        // NaN into a perfectly valid zero, i.e. seeks back to the start of the video.
        guard time.isFinite, time >= 0 else {
            PlayerViewControllerCoordinator.logger.notice("Ignoring a seek to \(time) seconds of video \(self.video.pwgID)")
            return
        }
        
        let value = CMTime(seconds: time, preferredTimescale: timeScale)
        let before = CMTime(seconds: max(0, time - 0.1), preferredTimescale: timeScale)
        let after = CMTime(seconds: min(video.duration, time + 0.1), preferredTimescale: timeScale)
        player.seek(to: value, toleranceBefore: before, toleranceAfter: after) { [weak self] successs in
            if successs == false {
                return
            }
            Self.onMain { [weak self] in
                self?.playerViewControllerIfLoaded?.player = player
            }
        }
    }
    
    // Pause playback and remember current time
    func pauseAndStoreTime() {
        guard let player = playerViewControllerIfLoaded?.player,
              let duration = player.currentItem?.duration.seconds,
              let currentTime = player.currentItem?.currentTime().seconds else {
            return
        }

        player.pause()
        video.duration = duration
        video.resumeTime = currentTime
    }
    
    func muteUnmute() {
        guard let player = playerViewControllerIfLoaded?.player else { return }
        let isMuted = player.isMuted
        player.isMuted = !isMuted
    }

    // Demonstrates how to restore the video playback interface when Picture in Picture stops.
    func restoreFullScreen(from presentingViewController: UIViewController, completion: @escaping () -> Void) {
        guard let playerViewController = playerViewControllerIfLoaded,
            status.contains(.pictureInPictureActive),
            !status.contains(.fullScreenActive)
            else {
                completion()
                return
        }
        playerViewController.view.translatesAutoresizingMaskIntoConstraints = true
        playerViewController.view.autoresizingMask = [.flexibleWidth, .flexibleWidth]
        presentingViewController.present(playerViewController, animated: true, completion: completion)
    }
    
    // Dismiss any active player view controllers before restoring the interface from Picture in Picture mode.
    // The AVPlayerViewController delegate methods show how to obtain the fullScreenViewController.
    func dismiss(completion: @escaping () -> Void) {
        fullScreenViewController?.dismiss(animated: true) {
            completion()
            self.status.remove(.fullScreenActive)
        }
    }
    
    // Removes the playerViewController from its container, and updates the status accordingly.
    func removeFromParentIfNeeded() {
        pauseAndStoreTime()
        removeFromParent()
        if status.contains(.embeddedInline) {
            status.remove(.embeddedInline)
        } else if status.contains(.externalDisplayActive) {
            status.remove(.externalDisplayActive)
        }
    }
    
    private func removeFromParent() {
        playerViewControllerIfLoaded?.willMove(toParent: nil)
        playerViewControllerIfLoaded?.view.removeFromSuperview()
        playerViewControllerIfLoaded?.removeFromParent()
    }
}


// MARK: - AVPlayerViewController Extension
private extension AVPlayerViewController {
    
    func hasContent(fromVideo video: Video) -> Bool {
        let url = (player?.currentItem?.asset as? AVURLAsset)?.url
        return (url == video.pwgURL) || (url == video.cacheURL)
    }
}


// MARK: - AVPlayerViewController Delegate
extension PlayerViewControllerCoordinator: @preconcurrency AVPlayerViewControllerDelegate {
    
    // Update the status when Picture in Picture playback is about to start.
    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        status.insert(.pictureInPictureActive)
    }
    
    // Update the status when Picture in Picture playback fails to start.
    func playerViewController(_ playerViewController: AVPlayerViewController,
                              failedToStartPictureInPictureWithError error: any Error) {
        status.remove(.pictureInPictureActive)
    }
    
    // Update the status when Picture in Picture playback stops.
    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        status.remove(.pictureInPictureActive)
    }
    
    // Track the presentation of the player view controller's content.
    // Note that this may happen while the player view controller is embedded inline.
    func playerViewController(_ playerViewController: AVPlayerViewController, willBeginFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator)
    {
        status.insert([.fullScreenActive, .beingPresented])
        
        coordinator.animate(alongsideTransition: nil) { [self] context in
            self.status.remove(.beingPresented)
            // You need to check context.isCancelled to determine whether the transition succeeds.
            if context.isCancelled {
                self.status.remove(.fullScreenActive)
            } else {
                // Keep track of the view controller playing full screen.
                self.fullScreenViewController = context.viewController(forKey: .to)
            }
        }
    }
    
    // Track the player view controller's dismissal from full-screen playback. This is the mirror
    // image of the playerViewController(_:willBeginFullScreenPresentationWithAnimationCoordinator:) function.
    func playerViewController(_ playerViewController: AVPlayerViewController,
                              willEndFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator)
    {
        // Store current time for embeded player
        if let player = playerViewController.player,
           let duration = player.currentItem?.duration.seconds,
           let currentTime = player.currentItem?.currentTime().seconds {
            video.duration = duration
            video.resumeTime = currentTime
        }

        status.insert([.beingDismissed])
        
        coordinator.animate(alongsideTransition: nil) { [self] context in
            self.status.remove(.beingDismissed)
            if !context.isCancelled {
                self.status.remove(.fullScreenActive)
                // Restore video embeddded in image page
//                guard let imagePage = self.imagePage,
//                      let imagePageContainer = self.imagePageContainer else { return }
//                self.embedInline(in: imagePage, container: imagePageContainer)
            }
        }
    }
    
    // The most important delegate method for Picture in Picture--restoring the user interface.
    // This implementation sends the callback to its own delegate view controller because the coordinator
    // doesn't have enough global context to perform the restore operation.
    func playerViewController(_ playerViewController: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void)
    {
        if let delegate = delegate {
            delegate.playerViewControllerCoordinator(self, restoreUIForPIPStop: completionHandler)
        } else {
            completionHandler(false)
        }
    }
}


// MARK: - AVAssetResourceLoader Methods
extension PlayerViewControllerCoordinator: AVAssetResourceLoaderDelegate
{
    nonisolated func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForResponseTo authenticationChallenge: URLAuthenticationChallenge
    ) -> Bool {
        let protectionSpace = authenticationChallenge.protectionSpace
        if protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        {
            // Self-signed certificate…
            if let certificate = protectionSpace.serverTrust {
                let credential = URLCredential(trust: certificate)
                authenticationChallenge.sender?.use(credential, for: authenticationChallenge)
            }
            authenticationChallenge.sender?.continueWithoutCredential(for: authenticationChallenge)
        }
        else if protectionSpace.authenticationMethod == NSURLAuthenticationMethodHTTPBasic {
            // HTTP basic authentification credentials
            let user = ServerVars.shared.httpUsername
            let password = KeychainUtilities.password(forService: ServerVars.shared.service, account: user)
            authenticationChallenge.sender?.use(
                URLCredential(user: user, password: password, persistence: .synchronizable),
                              for: authenticationChallenge)
            authenticationChallenge.sender?.continueWithoutCredential(for: authenticationChallenge)
        }
        else {
            // Other type: username password, client trust...
            #if DEBUG
            debugPrint("Other type: username password, client trust...")
            #endif
        }
        return true
    }
}
