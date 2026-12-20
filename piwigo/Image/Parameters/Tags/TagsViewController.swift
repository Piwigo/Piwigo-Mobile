//
//  TagsViewController.swift
//  piwigo
//
//  Created by Spencer Baker on 2/18/15.
//  Copyright (c) 2015 bakercrew. All rights reserved.
//
//  Converted to Swift 5.1 by Eddy Lelièvre-Berna on 17/07/2020.
//

import UIKit
import CoreData
import PwgKit
import PwgAPIKit
import PwgCacheKit
import PwgUIKit

@MainActor
protocol TagsViewControllerDelegate: NSObjectProtocol {
    func didSelectTags(_ selectedTags: Set<Tag>)
}

final class TagsViewController: UITableViewController {
    
    weak var delegate: (any TagsViewControllerDelegate)?
    private var updateOperations = [@MainActor () -> Void]()
    
    // Called before uploading images (Tag class)
    private var selectedTagIds = Set<Int32>()
    func setPreselectedTagIds(_ preselectedTagIds: Set<Int32>?) {
        selectedTagIds = preselectedTagIds ?? Set<Int32>()
    }
    
    
    // MARK: - Core Data Objects
    @MainActor
    lazy var mainContext: NSManagedObjectContext = DataController.shared.mainContext
    var userData: UserProperties!
    
    
    // MARK: - Core Data Source
    lazy var tagPredicates: [NSPredicate] = {
        let andPredicates = [NSPredicate(format: "server.path == %@", ServerVars.shared.serverPath)]
        return andPredicates
    }()
    
    lazy var selectedTagsPredicate: NSPredicate = {
        var andPredicates = tagPredicates
        andPredicates.append(NSPredicate(format: "pwgID IN $tagIds"))
        return NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
    }()
    
    func getSelectedVars() -> [String : Any] {
        return ["tagIds" : selectedTagIds]
    }
    
    lazy var fetchSelectedTagsRequest: NSFetchRequest = {
        // Sort tags by name i.e. the order in which they are presented in the web UI
        let fetchRequest = Tag.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Tag.name), ascending: true,
                                                         selector: #selector(NSString.localizedCaseInsensitiveCompare(_:)))]
        fetchRequest.predicate = selectedTagsPredicate.withSubstitutionVariables(getSelectedVars())
        fetchRequest.fetchBatchSize = 20
        return fetchRequest
    }()
    
    lazy var selectedTags: NSFetchedResultsController<Tag> = {
        let tags = NSFetchedResultsController(fetchRequest: fetchSelectedTagsRequest,
                                              managedObjectContext: mainContext,
                                              sectionNameKeyPath: nil, cacheName: nil)
        unsafe tags.delegate = self
        return tags
    }()
    
    var searchQuery = ""
    lazy var nonSelectedTagsPredicate: NSPredicate = {
        var andPredicates = tagPredicates
        andPredicates.append(NSPredicate(format: "NOT (pwgID IN $tagIds)"))
        andPredicates.append(NSPredicate(format: "name LIKE[c] $query"))
        return NSCompoundPredicate(andPredicateWithSubpredicates: andPredicates)
    }()
    
    func getNonSelectedVars() -> [String : Any] {
        return ["tagIds" : selectedTagIds,
                "query"  : "*" + (searchQuery.isEmpty ? "" : searchQuery + "*")]
    }
    
    lazy var fetchNonSelectedTagsRequest: NSFetchRequest = {
        // Sort tags by name i.e. the order in which they are presented in the web UI
        let fetchRequest = Tag.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(Tag.name), ascending: true,
                                                         selector: #selector(NSString.localizedCaseInsensitiveCompare(_:)))]
        fetchRequest.predicate = nonSelectedTagsPredicate.withSubstitutionVariables(getNonSelectedVars())
        fetchRequest.fetchBatchSize = 20
        return fetchRequest
    }()
    
    lazy var nonSelectedTags: NSFetchedResultsController<Tag> = {
        let tags = NSFetchedResultsController(fetchRequest: fetchNonSelectedTagsRequest,
                                              managedObjectContext: mainContext,
                                              sectionNameKeyPath: nil, cacheName: nil)
        unsafe tags.delegate = self
        return tags
    }()
    
    
    // MARK: - View Lifecycle
    @IBOutlet var tagsTableView: UITableView!
    var allTagNames = Set<String>()
    let searchController = UISearchController(searchResultsController: nil)
    
    var addAction: UIAlertAction?
    private var addBarButton: UIBarButtonItem?
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Table view
        tableView?.accessibilityIdentifier = "Tag Selector"
        tableView?.rowHeight = UITableView.automaticDimension
        tableView?.estimatedRowHeight = TableViewUtilities.rowHeight
        
        // Add search bar
        initSearchBar()
        
        // Initialise data source
        do {
            try selectedTags.performFetch()
            try nonSelectedTags.performFetch()
        } catch {
            #if DEBUG
            debugPrint("Error: \(error)")
            #endif
        }
                
        // Title
        title = String(localized: "tags", comment: "Tags")
        
        // Add button for Admins
        if userData.hasAdminRights {
            addBarButton = UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(requestNewTagName))
            navigationItem.setRightBarButton(addBarButton, animated: false)
        }
        
        // Register palette changes
        NotificationCenter.default.addObserver(self, selector: #selector(applyColorPalette),
                                               name: Notification.Name.pwgPaletteChanged, object: nil)
        // Register font changes
        NotificationCenter.default.addObserver(self, selector: #selector(didChangeContentSizeCategory),
                                               name: UIContentSizeCategory.didChangeNotification, object: nil)
    }
    
    @MainActor
    @objc func applyColorPalette() {
        // Background color of the view
        view.backgroundColor = PwgColor.background
        
        // Navigation bar
        navigationController?.navigationBar.configAppearance(withLargeTitles: false)
        
        // Search bar
        searchController.searchBar.configAppearance()
        
        // Table view
        tagsTableView?.separatorColor = PwgColor.separator
        tagsTableView?.indicatorStyle = UIVars.shared.isDarkPaletteActive ? .white : .black
        tagsTableView?.reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        
        // Set colors, fonts, etc.
        applyColorPalette()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        // Show HUD during the fetch
        self.navigationController?.showHUD(withTitle: Localized.loading,
            detail: String(localized: "tags", comment: "Tags"), minWidth: 200)
        
        // Use the TagsProvider to fetch tag data. On completion,
        // handle general UI updates and error alerts on the main queue.
        Task.detached {
            do throws(PwgKitError) {
                // Check session
                try await LoginUtilities().checkSessionOfCurrentUser()
                
                // Fetch tag data
                let tagData = try await JSONManager.shared.fetchTags(asAdmin: self.userData.hasAdminRights)
                
                // Update tag data in cache
                try TagProvider().importTags(from: tagData)
                
                // Close HUD
                await MainActor.run { [self] in
                    self.navigationController?.hideHUD { }
                }
            }
            catch {
                await MainActor.run { [self] in
                    // Session logout required?
                    if error.requiresLogout {
                        ClearCache.closeSessionWithPwgError(from: self, error: error)
                        return
                    }
                    
                    // Report error
                    self.navigationController?.hideHUD {
                        let title = PwgKitError.tagCreationError.localizedDescription
                        self.dismissPiwigoError(withTitle: title, message: error.localizedDescription) { }
                    }
                }
            }
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // Dismiss search bar
        searchController.dismiss(animated: false)
        
        // Return list of selected tags
        delegate?.didSelectTags(Set(selectedTags.fetchedObjects ?? []))
    }
    
    deinit {
        // Unregister all observers
        NotificationCenter.default.removeObserver(self)
    }
    
    
    // MARK: - UITableViewDataSource Methods
    // MARK: -- Sections
    override func numberOfSections(in tableView: UITableView) -> Int {
        return 2
    }
    
    // MARK: -- Rows
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0:
            let objects = selectedTags.fetchedObjects
            return objects?.count ?? 0
        case 1:
            let objects = nonSelectedTags.fetchedObjects
            return objects?.count ?? 0
        default:
            fatalError("Unknown tableView section!")
        }
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: "TagTableViewCell", for: indexPath) as? TagTableViewCell
        else { preconditionFailure("Could not load a TagTableViewCell!") }
        switch indexPath.section {
        case 0 /* Selected tags */:
            cell.configure(with: selectedTags.object(at: indexPath), andEditOption: .remove)
        case 1 /* Non-selected tags */:
            let indexPath1 = IndexPath(row: indexPath.row, section: 0)
            cell.configure(with: nonSelectedTags.object(at: indexPath1), andEditOption: .add)
        default:
            fatalError("Unknown tableView section!")
        }
        return cell
    }
    
    
    // MARK: - UITableViewDelegate Methods
    // MARK: -- Headers
    private func getContentOfHeader(inSection section: Int) -> String {
        if section == 0 {
            return String(localized: "tagsHeader_selected", comment: "Selected")
        } else {
            return String(localized: "tagsHeader_notSelected", comment: "Not Selected")
        }
    }
    
    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        let title = getContentOfHeader(inSection: section)
        return TableViewUtilities.heightOfHeader(withTitle: title,
                                                 width: tableView.frame.size.width)
    }
    
    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let title = getContentOfHeader(inSection: section)
        return TableViewUtilities.viewOfHeader(withTitle: title)
    }
    
    
    // MARK: -- Rows
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        
        switch indexPath.section {
        case 0 /* Selected tags */:
            // Tapped selected tag
            let currentTag = selectedTags.object(at: indexPath)
            
            // Remove tag from list of selected tags
            selectedTagIds.remove(currentTag.pwgID)
            
            // Update fetch requests and perform fetches
            do {
                fetchSelectedTagsRequest.predicate = selectedTagsPredicate.withSubstitutionVariables(getSelectedVars())
                try selectedTags.performFetch()
                fetchNonSelectedTagsRequest.predicate = nonSelectedTagsPredicate.withSubstitutionVariables(getNonSelectedVars())
                try nonSelectedTags.performFetch()
                
                // Determine new indexPath of deselected tag
                if let indexOfTag = nonSelectedTags.fetchedObjects?.firstIndex(where: {$0.pwgID == currentTag.pwgID}) {
                    let insertPath = IndexPath(row: indexOfTag, section: 1)
                    // Move cell from top to bottom section
                    tableView.moveRow(at: indexPath, to: insertPath)
                    // Update icon of cell
                    if let indexPaths = tableView.indexPathsForVisibleRows,
                       indexPaths.contains(insertPath) {
                        tableView.reloadRows(at: [insertPath], with: .automatic)
                    }
                }
            }
            catch {
                #if DEBUG
                debugPrint("••> Could not perform fetch!!!")
                #endif
            }
        case 1 /* Non-selected tags */:
            // Tapped non selected tag
            let indexPath1 = IndexPath(row: indexPath.row, section: 0)
            let currentTag = nonSelectedTags.object(at: indexPath1)
            
            // Add tag to list of selected tags
            selectedTagIds.insert(currentTag.pwgID)
            
            // Update fetch requests and perform fetches
            do {
                fetchSelectedTagsRequest.predicate = selectedTagsPredicate.withSubstitutionVariables(getSelectedVars())
                try selectedTags.performFetch()
                fetchNonSelectedTagsRequest.predicate = nonSelectedTagsPredicate.withSubstitutionVariables(getNonSelectedVars())
                try nonSelectedTags.performFetch()
                
                // Determine new indexPath of selected tag
                if let indexOfTag = selectedTags.fetchedObjects?.firstIndex(where: {$0.pwgID == currentTag.pwgID}) {
                    let insertPath = IndexPath(row: indexOfTag, section: 0)
                    // Move cell from bottom to top section
                    tableView.moveRow(at: indexPath, to: insertPath)
                    // Update icon of cell
                    if let indexPaths = tableView.indexPathsForVisibleRows,
                       indexPaths.contains(insertPath) {
                        tableView.reloadRows(at: [insertPath], with: .automatic)
                    }
                }
            }
            catch {
                #if DEBUG
                debugPrint("••> Could not perform fetch!!!")
                #endif
            }
        default:
            fatalError("Unknown tableView section!")
        }
    }
    
    
    // MARK: - Content Sizes
    @objc func didChangeContentSizeCategory(_ notification: NSNotification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Search bar
            self.searchController.searchBar.searchTextField.font = UIFont.preferredFont(forTextStyle: .body)
            self.searchController.searchBar.invalidateIntrinsicContentSize()
            self.searchController.searchBar.layer.setNeedsLayout()
            self.searchController.searchBar.layoutIfNeeded()
            
            // Animated update for smoother experience
            self.tagsTableView?.beginUpdates()
            self.tagsTableView?.endUpdates()
        }
    }
}


// MARK: - NSFetchedResultsControllerDelegate
extension TagsViewController: @MainActor NSFetchedResultsControllerDelegate
{    
    func controllerWillChangeContent(_ controller: NSFetchedResultsController<any NSFetchRequestResult>) {
        // Initialise update operations
        updateOperations = []
    }
    
    func controller(_ controller: NSFetchedResultsController<any NSFetchRequestResult>, didChange anObject: Any, at indexPath: IndexPath?, for type: NSFetchedResultsChangeType, newIndexPath: IndexPath?) {

        // Initialisation
        var hasTagsInSection1 = false
        if controller == nonSelectedTags  {
            hasTagsInSection1 = true
        }

        // Collect operation changes
        switch type {
        case .insert:
            // Insert tag into the right list of tags
            guard var newIndexPath = newIndexPath else { return }
            if hasTagsInSection1 { newIndexPath.section = 1 }
            let insertIndexPath = newIndexPath
            updateOperations.append({ [weak self] in
                #if DEBUG
                debugPrint("••> Insert tag item at \(insertIndexPath)")
                #endif
                self?.tagsTableView?.insertRows(at: [insertIndexPath], with: .automatic)
            })
        case .update:
            guard var indexPath = indexPath else { return }
            if hasTagsInSection1 { indexPath.section = 1 }
            let updateIndexPath = indexPath
            updateOperations.append({ [weak self] in
                #if DEBUG
                debugPrint("••> Update tag item at \(updateIndexPath)")
                #endif
                self?.tagsTableView?.reloadRows(at: [updateIndexPath], with: .automatic)
            })
        case .move:
            guard var indexPath = indexPath,  var newIndexPath = newIndexPath else { return }
            if hasTagsInSection1 {
                indexPath.section = 1
                newIndexPath.section = 1
            }
            let fromIndexPath = indexPath, toIndexPath = newIndexPath
            updateOperations.append({ [weak self] in
                #if DEBUG
                debugPrint("••> Move tag item from \(fromIndexPath) to \(toIndexPath)")
                #endif
                self?.tagsTableView?.moveRow(at: fromIndexPath, to: toIndexPath)
            })
        case .delete:
            guard var indexPath = indexPath else { return }
            if hasTagsInSection1 { indexPath.section = 1 }
            let deleteIndexPath = indexPath
            updateOperations.append({ [weak self] in
                #if DEBUG
                debugPrint("••> Delete tag item at \(deleteIndexPath)")
                #endif
                self?.tagsTableView?.deleteRows(at: [deleteIndexPath], with: .automatic)
            })
        @unknown default:
            fatalError("TagsViewController: unknown NSFetchedResultsChangeType")
        }
    }
    
    func controllerDidChangeContent(_ controller: NSFetchedResultsController<any NSFetchRequestResult>) {
        // Perform all updates
        tagsTableView?.performBatchUpdates { [weak self] in
            self?.updateOperations.forEach { $0() }
        }
    }
}
