//
//  TroubleshootingViewController.swift
//  piwigo
//
//  Created by Eddy Lelièvre-Berna on 30/06/2024.
//  © 2024—2027 Pigolabs
//

import Foundation
import OSLog
import UIKit
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUploadKit
import PwgUIKit

final class TroubleshootingViewController: UIViewController {
    
    @IBOutlet private weak var piwigoLogo: UIImageView!
    @IBOutlet private weak var versionLabel: UILabel!
    @IBOutlet private weak var tableView: UITableView!
    
    private var clearBarButton: UIBarButtonItem?
    
    
    // MARK: - TableView Data
    private var queue: OperationQueue = OperationQueue()
    private lazy var fm: FileManager = FileManager.default
    private lazy var JSONprefixCount: Int = JSONprefix.count
    private lazy var JSONextensionCount: Int = JSONextension.count
    private var JSONfiles = [URL]()
    private var pwgLogs = [[PwgLogEntry]]()
    
    
    // MARK: - View Lifecycle
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Title
        title = String(localized: "settings_logs", comment: "Logs")

        // Button for returning to albums/images
        clearBarButton = UIBarButtonItem(barButtonSystemItem: .trash, target: self, action: #selector(deleteJSONfiles))
        clearBarButton?.accessibilityIdentifier = "trash"
        
        // Fetch data
        getLogsAndJSONData()
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the view
        view.backgroundColor = PwgColor.background
        
        // Navigation bar
        navigationController?.navigationBar.configAppearance(withLargeTitles: false)

        // Text color depdending on background color
        versionLabel?.textColor = PwgColor.text
        
        // Table view
        tableView?.separatorColor = PwgColor.separator
        tableView?.indicatorStyle = UIVars.shared.isDarkPaletteActive ? .white : .black
        tableView?.reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Piwigo authors and app version
        versionLabel?.text = SettingsUtilities.getAppVersion()
        
        // Set colors, fonts, etc.
        applyColorPalette()
        
        // Set navigation buttons
        updateClearBarButton(animated: true)
        
        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        // Display HUD while retrieving logs and invalid JSON data
        if queue.operations.count != 0 {
            navigationController?.showHUD(withTitle: Localized.loading,
                detail: String(localized: "settings_logs", comment: "Logs"), minWidth: 200)
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // Cancel operations (with HUD shown, should never be needed)
        queue.cancelAllOperations()

        // Back to large titles
        navigationController?.navigationBar.prefersLargeTitles = true
    }
    
    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    
    
    // MARK: - Fetch & Delete Data
    private func getLogsAndJSONData() {
        // Operation for retrieving logs
        let getLogs = BlockOperation {
            #if DEBUG
            let timeCounter = CFAbsoluteTimeGetCurrent()
            #endif
            // Collect the entries stored in log files by the app and the extensions
            // during the last 24 hours (shares may have been performed hours ago)
            let logsByCategory = PwgLogger.logEntries(since: Date().addingTimeInterval(-86_400))
            #if DEBUG
            let duration = (CFAbsoluteTimeGetCurrent() - timeCounter) * CFAbsoluteTime(1000)
            debugPrint("••> Logs retrieved in \(duration.rounded()) ms")
            #endif

            // Present known categories in the alphabetical order,
            // with entries in chronological order in each category
            let orderedCategories: [String] = {
                var categories: [String] = [
                    String(describing: AppDelegate.self),
                    String(describing: AppLockPasscode.self),
                    String(describing: AppUpdateChecker.self)
                ]
                if #available(iOS 16.4, *) {
                    categories.append(String(describing: AutoUpload.self))
                }
                categories.append(String(describing: AutoUploadIntentHandler.self))
                categories.append(contentsOf: [
                    String(describing: DataController.self),
                    String(describing: DataMigrator.self),
                    String(describing: Image.self),
                    "ImageIdentityMigration",
                    String(describing: ImageDownloader.self),
                    String(describing: JSONManager.self),
                    "LivePhotos",
                    String(describing: PlayerViewControllerCoordinator.self),
                    String(describing: PwgSessionDelegate.self),
                    String(describing: SceneDelegate.self),
                    String(describing: UploadManager.self),
                    String(describing: UploadManagerActor.self),
                ])
                if #available(iOS 16.0, *) {
                    categories.append(String(describing: UploadPhotos.self))
                }
                categories.append(contentsOf: [
                    String(describing: UploadSessionManager.self),
                    String(describing: UploadSessionsDelegate.self),
                ])
                #if DEBUG
                // piwigo — App Metrics
                categories.insert(String(describing: AppMetrics.self), at: 0)
                #endif
                return categories
            }()
            var pwgLogs = orderedCategories.compactMap { logsByCategory[$0] }

            // Followed by the other categories, e.g. those of the extensions
            let otherCategories = logsByCategory.keys
                .filter({ orderedCategories.contains($0) == false }).sorted()
            pwgLogs.append(contentsOf: otherCategories.compactMap { logsByCategory[$0] })
            
            // The table reads the logs on the main thread, before the completion block reloads it
            DispatchQueue.main.async { [pwgLogs] in
                self.pwgLogs = pwgLogs
            }
        }
        getLogs.completionBlock = {
            DispatchQueue.main.async {
                self.navigationController?.hideHUD {
                    self.tableView?.reloadSections(IndexSet(integer: 0), with: .automatic)
                }
            }
        }
        
        // Operation for retrieving invalid JSON data
        let getJSONfiles = BlockOperation {
            let fm = FileManager.default
            let tmpURL = fm.temporaryDirectory
            var JSONfiles = [URL]()
            do {
                let allFiles = try fm.contentsOfDirectory(at: tmpURL, includingPropertiesForKeys: [.fileSizeKey],
                                                          options: .skipsHiddenFiles)
                JSONfiles = allFiles.filter({$0.lastPathComponent.hasPrefix(JSONprefix)})
                    .sorted(by: {$0.lastPathComponent < $1.lastPathComponent})
            }
            catch {
                #if DEBUG
                debugPrint("!!! Could not retrieve content of temporary directory. !!!")
                #endif
            }
            
            // The table reads the files on the main thread, before the completion block reloads it
            DispatchQueue.main.async { [JSONfiles] in
                self.JSONfiles = JSONfiles
            }
        }
        getJSONfiles.completionBlock = {
            DispatchQueue.main.async {
                self.tableView?.reloadData()
                self.updateClearBarButton(animated: true)
            }
        }
        
        // Perform both operations in background and in parallel
        queue.maxConcurrentOperationCount = .max   // Make it a serial queue for debugging with 1
        queue.qualityOfService = .userInteractive
        queue.addOperations([getLogs, getJSONfiles], waitUntilFinished: false)
    }
    
    @MainActor
    private func updateClearBarButton(animated: Bool) {
        // Only present the trash button when there are JSON files to delete
        let items = JSONfiles.isEmpty ? [] : [clearBarButton].compactMap { $0 }
        navigationItem.setRightBarButtonItems(items, animated: animated)
    }
    
    @MainActor
    @objc func deleteJSONfiles() {
        // Delete JSON data files
        if JSONfiles.count > 200 {
            // Show progress view
            showHUD(withTitle: "")
            // Remove files
            JSONfiles.forEach { fileURL in
                try? fm.removeItem(at: fileURL)
            }
            // Hide progress view and reload section
            hideHUD {
                self.JSONfiles = []
                self.tableView.reloadSections(IndexSet(integer: 1), with: .automatic)
                self.updateClearBarButton(animated: true)
            }
        } else {
            // Remove files
            JSONfiles.forEach { fileURL in
                try? fm.removeItem(at: fileURL)
            }
            // Reload section
            self.JSONfiles = []
            self.tableView.reloadSections(IndexSet(integer: 1), with: .automatic)
            self.updateClearBarButton(animated: true)
        }
    }
}


// MARK: - UITableViewDataSource Methods
extension TroubleshootingViewController: UITableViewDataSource
{
    // MARK: - Sections
    func numberOfSections(in tableView: UITableView) -> Int {
        return 2
    }
    
    // MARK: - Rows
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0 /* Logs */:
            return max(1, pwgLogs.count)
        case 1 /* Invalid JSON data */:
            return max(1, JSONfiles.count)
        default:
            return 0
        }
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: "subtitle")
        cell.textLabel?.textColor = PwgColor.leftLabel
        cell.textLabel?.font = .preferredFont(forTextStyle: .body)
        cell.textLabel?.adjustsFontSizeToFitWidth = true
        
        switch indexPath.section {
        case 0 /* Logs */:
            if pwgLogs.isEmpty {
                cell.textLabel?.text = String(localized: "None", comment: "None")
                cell.accessoryType = UITableViewCell.AccessoryType.none
            }
            else if let entry = pwgLogs[indexPath.row].first {
                cell.textLabel?.text = entry.category
                cell.detailTextLabel?.text = DateUtilities.logsDateFormatter.string(from: entry.date)
                cell.detailTextLabel?.font = .preferredFont(forTextStyle: .footnote)
                cell.detailTextLabel?.adjustsFontSizeToFitWidth = true
                cell.detailTextLabel?.textColor = PwgColor.rightLabel
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
            }
            else {
                cell.textLabel?.text = String(localized: "None", comment: "None")
                cell.accessoryType = UITableViewCell.AccessoryType.none
            }
        case 1 /* Invalid JSON data */:
            if JSONfiles.isEmpty {
                cell.textLabel?.text = String(localized: "None", comment: "None")
                cell.accessoryType = UITableViewCell.AccessoryType.none
            }
            else {
                let fileURL = JSONfiles[indexPath.row]
                let fileName = String(fileURL.lastPathComponent.dropFirst(JSONprefixCount).dropLast(JSONextensionCount))
                if let pos = fileName.lastIndex(of: " ") {
                    cell.textLabel?.text = String(fileName[pos...].dropFirst())
                    cell.detailTextLabel?.text = String(fileName[...pos]) + " | " + fileURL.fileSizeString
                    cell.detailTextLabel?.font = .preferredFont(forTextStyle: .footnote)
                    cell.detailTextLabel?.adjustsFontSizeToFitWidth = true
                    cell.detailTextLabel?.textColor = PwgColor.rightLabel
                }
                else {
                    cell.textLabel?.text = fileName
                    cell.detailTextLabel?.text = fileURL.fileSizeString
                    cell.detailTextLabel?.font = .preferredFont(forTextStyle: .footnote)
                    cell.detailTextLabel?.adjustsFontSizeToFitWidth = true
                    cell.detailTextLabel?.textColor = PwgColor.rightLabel
                }
                cell.accessoryType = UITableViewCell.AccessoryType.disclosureIndicator
            }
        default:
            break
        }
        return cell
    }
}


// MARK: - UITableViewDelegate Methods
extension TroubleshootingViewController: UITableViewDelegate
{
    // MARK: - Headers
    private func getContentOfHeader(inSection section: Int) -> (String, String) {
        // Header strings
        var title = "", text = ""
        switch section {
        case 0 /* Logs */:
            title = "\(String(localized: "settings_logs", comment: "Logs"))\n"
            text = String(localized: "settings_logsPeriod", comment: "Entries recorded during the last 24 hours")
        case 1 /* Invalid JSON data */:
            title = String(localized: "settings_JSONinvalid", comment: "Invalid JSON data")
        default:
            title = ""
        }
        return (title, text)
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        let (title, text) = getContentOfHeader(inSection: section)
        if title.isEmpty, text.isEmpty {
            return CGFloat(1)
        } else {
            return TableViewUtilities.heightOfHeader(withTitle: title, text: text,
                                                     width: tableView.frame.size.width)
        }
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let (title, text) = getContentOfHeader(inSection: section)
        return TableViewUtilities.viewOfHeader(withTitle: title, text: text)
    }
    
    
    // MARK: - Rows
    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        switch indexPath.section {
        case 0 /* Logs */:
            return !pwgLogs.isEmpty
        case 1 /* Invalid JSON data */:
            return !JSONfiles.isEmpty
        default:
            return true
        }
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch indexPath.section {
        case 0 /* Logs */:
            guard let LogsVC = storyboard?.instantiateViewController(withIdentifier: "LogsViewController") as? LogsViewController
            else { preconditionFailure("Could not load LogsViewController") }
            LogsVC.logEntries = pwgLogs[indexPath.row]
            navigationController?.pushViewController(LogsVC, animated: true)
        
        case 1 /* Invalid JSON data */:
            guard let JsonVC = storyboard?.instantiateViewController(withIdentifier: "JsonViewController") as? JsonViewController
            else { preconditionFailure("Could not load JsonViewController") }
            if indexPath.row >= JSONfiles.count { break }
            JsonVC.fileURL = JSONfiles[indexPath.row]
            navigationController?.pushViewController(JsonVC, animated: true)
        
        default:
            break
        }
    }
}
