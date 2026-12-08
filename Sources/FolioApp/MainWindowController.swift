import Cocoa
import SwiftUI
import FolioCore

private extension NSToolbarItem.Identifier {
    static let toggleSidebar = NSToolbarItem.Identifier("folio.toggleSidebar")
    static let importItem = NSToolbarItem.Identifier("folio.import")
    static let addEmpty = NSToolbarItem.Identifier("folio.addEmpty")
    static let copyCitation = NSToolbarItem.Identifier("folio.copyCitation")
    static let search = NSToolbarItem.Identifier("folio.search")
    static let toggleInspector = NSToolbarItem.Identifier("folio.toggleInspector")
}

/// Pure AppKit three-pane document window (`NSSplitViewController` + unified `NSToolbar` + `NSSearchToolbarItem`).
@MainActor
public final class MainWindowController: NSWindowController, NSToolbarDelegate, NSSearchFieldDelegate {
    private weak var folioDocument: FolioDocument?
    private let splitController = NSSplitViewController()
    private let inspectorNavigation = InspectorNavigation()
    private var sidebarVC: SidebarViewController!
    private var publicationsVC: PublicationsViewController!
    private var searchToolbarItem: NSSearchToolbarItem?

    public init(document: FolioDocument) {
        self.folioDocument = document
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .visible
        window.toolbarStyle = .unified
        window.setFrameAutosaveName("FolioMainWindow")
        window.minSize = NSSize(width: 840, height: 520)
        window.center()
        super.init(window: window)

        setupSplitView(for: document)
        setupToolbar(for: window)
        window.contentViewController = splitController
        document.libraryStore.onRowsDidChange = { [weak self] in self?.refreshResults() }
        publicationsVC.onClearSearch = { [weak self] in self?.clearSearch() }
        publicationsVC.onPreviewPDF = { [weak self] in
            self?.inspectorNavigation.tab = .pdf
            self?.splitController.splitViewItems.last?.isCollapsed = false
        }
    }

    public required init?(coder: NSCoder) { fatalError() }

    private func setupSplitView(for doc: FolioDocument) {
        sidebarVC = SidebarViewController(
            groupStore: doc.groupTreeStore,
            onSelect: { [weak doc] sel in
                doc?.libraryStore.setSidebarSelection(sel)
            },
            onCreateCollection: { [weak doc] name in
                doc?.createStaticGroup(named: name)
            },
            onRenameCollection: { [weak doc] id, newName in
                doc?.renameStaticGroup(id: id, to: newName)
            },
            onDeleteStaticGroup: { [weak doc] id in
                doc?.deleteStaticGroup(id: id)
            },
            onDeleteSmartGroup: { [weak doc] id in
                doc?.deleteSmartGroup(id: id)
            },
            onRequestSmartGroupSheet: { [weak self] in
                self?.showSmartGroupSheet()
            },
            onChangeCategoryField: { [weak doc] field in
                doc?.setCategoryField(field)
            },
            onDropCiteKeys: { [weak doc] keys, groupID in
                doc?.assignCiteKeys(keys, toStaticGroup: groupID)
            }
        )
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 180
        sidebarItem.maximumThickness = 320
        sidebarItem.preferredThicknessFraction = 0.18

        publicationsVC = PublicationsViewController(
            store: doc.libraryStore,
            document: doc,
            onSelectionChanged: { [weak self] in
                self?.folioDocument?.syncInspectorSelection()
                self?.window?.toolbar?.validateVisibleItems()
            }
        )
        let contentItem = NSSplitViewItem(contentListWithViewController: publicationsVC)
        contentItem.minimumThickness = 370

        let inspectorHosting = NSHostingController(rootView: InspectorView(store: doc.inspectorStore, document: doc, navigation: inspectorNavigation))
        inspectorHosting.sizingOptions = []
        let inspectorItem = NSSplitViewItem(inspectorWithViewController: inspectorHosting)
        inspectorItem.minimumThickness = 290
        inspectorItem.maximumThickness = 560
        inspectorItem.preferredThicknessFraction = 0.28

        splitController.addSplitViewItem(sidebarItem)
        splitController.addSplitViewItem(contentItem)
        splitController.addSplitViewItem(inspectorItem)
    }

    private func setupToolbar(for window: NSWindow) {
        let toolbar = NSToolbar(identifier: "FolioDocumentToolbar")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
    }

    private func refreshResults() {
        guard let doc = folioDocument else { return }
        let store = doc.libraryStore
        publicationsVC.reloadPreservingSelection()
        doc.syncInspectorSelection()
        let group = doc.groupTreeStore.sections.lazy.flatMap { $0.items }.first { $0.selection == store.sidebarSelection }
        let count = store.rows.count
        var parts: [String] = []
        if store.sidebarSelection != .allPublications, let group { parts.append(group.title) }
        if store.searchScope != .allFields { parts.append(store.searchScope.rawValue) }
        if store.isSearching {
            parts.append("Searching…")
        } else if store.hasQuery {
            parts.append(count == 1 ? "1 result" : "\(count) results")
        } else {
            parts.append(count == 1 ? "1 publication" : "\(count) publications")
        }
        window?.subtitle = parts.joined(separator: " · ")
        window?.toolbar?.validateVisibleItems()
    }

    func selectPublication(_ id: PublicationID) {
        guard let store = folioDocument?.libraryStore, let row = store.rowIndex(for: id) else { return }
        publicationsVC.tableView.selectRowIndexes([row], byExtendingSelection: false)
        publicationsVC.tableView.scrollRowToVisible(row)
    }

    func reloadSidebar() {
        sidebarVC.reload()
    }

    private func clearSearch() {
        searchToolbarItem?.searchField.stringValue = ""
        folioDocument?.libraryStore.setSearch(query: "")
    }

    // MARK: - NSToolbarDelegate

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .importItem, .addEmpty, .copyCitation, .flexibleSpace, .search, .inspectorTrackingSeparator, .toggleInspector]
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .importItem, .addEmpty, .copyCitation, .flexibleSpace, .space, .search, .inspectorTrackingSeparator, .toggleInspector]
    }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case .toggleSidebar:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Sidebar"
            item.image = NSImage(systemSymbolName: "sidebar.leading", accessibilityDescription: "Toggle Sidebar")
            item.isBordered = true
            item.target = splitController
            item.action = #selector(NSSplitViewController.toggleSidebar(_:))
            return item

        case .toggleInspector:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Inspector"
            item.image = NSImage(systemSymbolName: "sidebar.trailing", accessibilityDescription: "Toggle Inspector")
            item.isBordered = true
            item.target = splitController
            item.action = #selector(NSSplitViewController.toggleInspector(_:))
            return item

        case .importItem:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Import"
            item.toolTip = "Import by DOI, arXiv, URL, or BibTeX"
            item.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Import")
            item.isBordered = true
            item.target = self
            item.action = #selector(showImportSheet)
            return item

        case .addEmpty:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "New"
            item.toolTip = "New Blank Publication"
            item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Publication")
            item.isBordered = true
            item.target = self
            item.action = #selector(addBlankPublication)
            return item

        case .copyCitation:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.label = "Copy Cite"
            item.toolTip = "Copy Citation"
            item.image = NSImage(systemSymbolName: "quote.opening", accessibilityDescription: "Copy Citation")
            item.isBordered = true
            item.target = self
            item.action = #selector(copyDefaultCitation)
            return item

        case .search:
            let item = NSSearchToolbarItem(itemIdentifier: itemIdentifier)
            item.searchField.placeholderString = "Search Library"
            item.searchField.delegate = self
            item.searchField.searchMenuTemplate = makeSearchScopeMenu()
            self.searchToolbarItem = item
            return item

        default:
            return nil
        }
    }

    private func makeSearchScopeMenu() -> NSMenu {
        let menu = NSMenu(title: "Search Scope")
        for scope in SearchScope.allCases {
            let mi = NSMenuItem(title: scope.rawValue, action: #selector(selectSearchScope(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = scope.rawValue
            mi.state = (folioDocument?.libraryStore.searchScope == scope) ? .on : .off
            menu.addItem(mi)
        }
        return menu
    }

    // MARK: - Actions

    @objc public func focusSearch() {
        searchToolbarItem?.beginSearchInteraction()
    }

    @objc private func selectSearchScope(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let scope = SearchScope(rawValue: raw) else { return }
        folioDocument?.libraryStore.setSearch(query: searchToolbarItem?.searchField.stringValue ?? "", scope: scope)
        searchToolbarItem?.searchField.placeholderString = scope == .allFields ? "Search Library" : "Search \(scope.rawValue)"
        searchToolbarItem?.searchField.searchMenuTemplate = makeSearchScopeMenu()
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField else { return }
        folioDocument?.libraryStore.setSearch(query: field.stringValue)
    }

    @objc public func addBlankPublication() {
        let entryType = FolioSettingsSnapshot.current().defaultEntryType
        let pub = Publication(entryType: entryType, citeKey: "", fields: ["Title": "New Publication", "Year": "\(Calendar.current.component(.year, from: Date()))"])
        folioDocument?.addPublications([pub])
    }

    @objc public func copyDefaultCitation() {
        folioDocument?.copyCitation(selection)
    }

    @objc public func consolidateFileLinks() {
        guard let report = folioDocument?.consolidateAttachments() else { return }
        let alert = NSAlert()
        alert.messageText = "File Links Consolidated"
        alert.informativeText = "Normalized \(report.normalizedCount) paths to canonical File = {:path:type} format, removed \(report.deduplicatedCount) duplicates. Missing files on disk: \(report.missingCount). Save (⌘S) to write changes."
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    @objc public func showImportSheet() {
        guard let window else { return }
        var sheetWindow: NSWindow?
        let view = ImportSheetView(
            onImport: { [weak self] pubs in
                self?.folioDocument?.addPublications(pubs)
                if let sw = sheetWindow { window.endSheet(sw) }
            },
            onCancel: {
                if let sw = sheetWindow { window.endSheet(sw) }
            }
        )
        let hosting = NSHostingController(rootView: view)
        let sw = NSWindow(contentViewController: hosting)
        sheetWindow = sw
        window.beginSheet(sw)
    }

    @objc public func showSmartGroupSheet() {
        guard let window else { return }
        var sheetWindow: NSWindow?
        let view = SmartGroupSheetView(
            onSave: { [weak self] group in
                self?.folioDocument?.addSmartGroup(group)
                if let sw = sheetWindow { window.endSheet(sw) }
            },
            onCancel: {
                if let sw = sheetWindow { window.endSheet(sw) }
            }
        )
        let hosting = NSHostingController(rootView: view)
        let sw = NSWindow(contentViewController: hosting)
        sheetWindow = sw
        window.beginSheet(sw)
    }
}

extension MainWindowController: NSMenuItemValidation, NSToolbarItemValidation {
    private var selection: [Publication] { folioDocument?.libraryStore.selectedPublications ?? [] }

    private var selectedPDF: URL? {
        let pubs = selection
        guard pubs.count == 1 else { return nil }
        return pubs.first?.pdfLink(relativeTo: folioDocument?.baseDirectoryURL).url
    }

    public func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        item.itemIdentifier != .copyCitation || folioDocument?.libraryStore.selectedIDs.isEmpty == false
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let store = folioDocument?.libraryStore else { return false }
        switch item.action {
        case #selector(toggleLibrarySidebar):
            item.title = splitController.splitViewItems.first?.isCollapsed == true ? "Show Sidebar" : "Hide Sidebar"
        case #selector(toggleLibraryInspector):
            item.title = splitController.splitViewItems.last?.isCollapsed == true ? "Show Inspector" : "Hide Inspector"
        case #selector(changeColumn(_:)):
            guard let key = item.representedObject as? String, let column = publicationsVC.column(for: key) else { return false }
            item.state = column.isHidden ? .off : .on
            return column.isHidden || publicationsVC.tableView.tableColumns.filter { !$0.isHidden }.count > 1
        case #selector(changeSort(_:)):
            item.state = (item.representedObject as? String) == store.sort.column.rawValue ? .on : .off
        case #selector(changeDirection(_:)):
            item.state = (item.tag == 1) == store.sort.ascending ? .on : .off
        case #selector(changeDensity(_:)):
            item.state = (item.tag == 1) == publicationsVC.comfortableRows ? .on : .off
        case #selector(copyDefaultCitation), #selector(copyAs(_:)):
            return !store.selectedIDs.isEmpty
        case #selector(removeSelection):
            let count = store.selectedIDs.count
            item.title = count > 1 ? "Delete \(count) Publications" : "Delete Publication"
            return count > 0
        case #selector(openPDF), #selector(revealPDF):
            return selectedPDF != nil
        case #selector(quickLookSelection):
            return selection.contains { $0.pdfLink(relativeTo: folioDocument?.baseDirectoryURL).url != nil }
        case #selector(attachPDF), #selector(regenerateKey):
            return store.selectedIDs.count == 1
        case #selector(toggleRead):
            item.title = selection.first?.isRead == true ? "Mark as Unread" : "Mark as Read"
            return store.selectedIDs.count == 1 && folioDocument?.inspectorStore.isDraftDirty == false
        default: break
        }
        return true
    }

    func populateCollections(_ menu: NSMenu) {
        publicationsVC.populateCollections(menu, for: selection)
    }

    @objc func toggleLibrarySidebar() { splitController.toggleSidebar(nil) }
    @objc func toggleLibraryInspector() { splitController.toggleInspector(nil) }
    @objc func changeColumn(_ item: NSMenuItem) { publicationsVC.toggleColumn(item) }

    @objc func changeSort(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let field = LibraryColumn(rawValue: raw) else { return }
        publicationsVC.setSort(LibrarySort(column: field, ascending: field != .year))
    }

    @objc func changeDirection(_ item: NSMenuItem) {
        guard let column = folioDocument?.libraryStore.sort.column else { return }
        publicationsVC.setSort(LibrarySort(column: column, ascending: item.tag == 1))
    }

    @objc func changeDensity(_ item: NSMenuItem) {
        UserDefaults.standard.set(item.tag == 1, forKey: "folio.comfortableRows")
    }

    @objc func quickLookSelection() { publicationsVC.quickLook(selection) }
    @objc func removeSelection() { publicationsVC.deletePublications(selection) }

    @objc func copyAs(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let style = CitationStyle(rawValue: raw) else { return }
        folioDocument?.copyCitation(selection, as: style)
    }

    @objc func attachPDF() {
        if let pub = selection.first { folioDocument?.choosePDF(for: pub.id) }
    }

    @objc func openPDF() {
        if let url = selectedPDF { folioDocument?.openInSkim(url) }
    }

    @objc func revealPDF() {
        if let url = selectedPDF { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    @objc func toggleRead() {
        folioDocument?.inspectorStore.toggleRead()
    }

    @objc func regenerateKey() {
        if let pub = selection.first { folioDocument?.regenerateCiteKey(for: pub.id) }
    }
}
