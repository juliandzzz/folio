import Cocoa
import Quartz
import FolioCore

@MainActor
private final class FolioTableView: NSTableView {
    var onSpacebar: (() -> Void)?
    var onDeleteKey: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: // Spacebar -> native macOS QuickLook
            onSpacebar?()
        case 51, 117: // Backspace / Forward Delete
            onDeleteKey?()
        default:
            super.keyDown(with: event)
        }
    }
}

@MainActor
private final class PublicationTitleCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        textField = title
        title.font = .systemFont(ofSize: 13, weight: .medium)
        detail.font = .preferredFont(forTextStyle: .caption1)
        detail.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [title, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        for field in [title, detail] {
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            field.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ pub: Publication, comfortable: Bool) {
        title.stringValue = pub.displayTitle.isEmpty ? "Untitled" : pub.displayTitle
        detail.stringValue = pub.journalOrVenue.isEmpty ? pub.entryType : pub.journalOrVenue
        detail.isHidden = !comfortable
        toolTip = title.stringValue
    }
}

/// Direct AppKit `NSTableView` publications browser — zero `NSViewRepresentable` sandwich.
/// Owns keyboard shortcuts, Spacebar QuickLook, file drag-and-drop (PDF attach & .bib import), and context menus.
@MainActor
public final class PublicationsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, @MainActor QLPreviewPanelDataSource, @MainActor QLPreviewPanelDelegate {
    private let store: LibraryStore
    private weak var document: FolioDocument?
    private let onSelectionChanged: () -> Void

    private let scrollView = NSScrollView()
    private let internalTableView = FolioTableView()
    public var tableView: NSTableView { internalTableView }
    private var authorFormat = UserDefaults.standard.folioAuthorDisplayFormat
    private var ignoredSortTerms = UserDefaults.standard.folioIgnoredSortTerms
    private(set) var comfortableRows = UserDefaults.standard.folioComfortableRows
    private var isSyncingSelection = false
    var onPreviewPDF: (() -> Void)?
    var onClearSearch: (() -> Void)?
    private let emptyState = NSStackView()
    private let emptyTitle = NSTextField(labelWithString: "")
    private let emptyButton = NSButton(title: "", target: nil, action: nil)
    private var quickLookURLs: [URL] = []

    public init(store: LibraryStore, document: FolioDocument, onSelectionChanged: @escaping () -> Void) {
        self.store = store
        self.document = document
        self.onSelectionChanged = onSelectionChanged
        super.init(nibName: nil, bundle: nil)
    }

    public required init?(coder: NSCoder) { fatalError("Use init(store:document:...)") }

    public override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 600))
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        internalTableView.style = .fullWidth
        internalTableView.allowsMultipleSelection = true
        internalTableView.allowsColumnReordering = true
        internalTableView.allowsColumnResizing = true
        internalTableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        applyDensity()
        internalTableView.intercellSpacing = NSSize(width: 8, height: 2)
        internalTableView.dataSource = self
        internalTableView.delegate = self
        internalTableView.registerForDraggedTypes([.fileURL])
        internalTableView.setDraggingSourceOperationMask(.copy, forLocal: true)
        internalTableView.action = #selector(handleTableClick)
        internalTableView.doubleAction = #selector(openPrimaryAttachment)
        internalTableView.target = self
        internalTableView.onSpacebar = { [weak self] in self?.toggleQuickLook() }
        internalTableView.onDeleteKey = { [weak self] in self?.deleteSelected() }

        let rowMenu = NSMenu(title: "Publication")
        rowMenu.delegate = self
        internalTableView.menu = rowMenu

        let headerMenu = NSMenu(title: "Columns")
        headerMenu.delegate = self
        internalTableView.headerView?.menu = headerMenu

        configureColumns()
        scrollView.documentView = internalTableView
        root.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        self.view = root

        configureEmptyState(in: root)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleUserDefaultsChanged),
            name: UserDefaults.didChangeNotification,
            object: UserDefaults.standard
        )
    }

    private func configureEmptyState(in root: NSView) {
        emptyTitle.font = .preferredFont(forTextStyle: .headline)
        emptyTitle.alignment = .center
        emptyTitle.maximumNumberOfLines = 2
        emptyTitle.lineBreakMode = .byTruncatingTail
        emptyButton.target = self
        emptyButton.action = #selector(performEmptyAction)
        emptyState.orientation = .vertical
        emptyState.spacing = 12
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        emptyState.addArrangedSubview(emptyTitle)
        emptyState.addArrangedSubview(emptyButton)
        root.addSubview(emptyState)
        NSLayoutConstraint.activate([
            emptyState.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyState.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            emptyState.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -48),
        ])
        updateEmptyState()
    }

    private func updateEmptyState() {
        emptyState.isHidden = !store.rows.isEmpty
        if !store.rows.isEmpty { return }
        emptyButton.isHidden = store.isSearching
        if store.isSearching {
            emptyTitle.stringValue = "Searching…"
        } else if store.hasQuery {
            emptyTitle.stringValue = "No Results for “\(store.searchQuery)”"
            emptyButton.title = "Clear Search"
        } else if store.sidebarSelection != .allPublications {
            emptyTitle.stringValue = "No Publications in This Group"
            emptyButton.title = "Show All Publications"
        } else {
            emptyTitle.stringValue = "No Publications"
            emptyButton.title = "Import Publications…"
        }
    }

    @objc private func performEmptyAction() {
        if store.hasQuery {
            onClearSearch?()
        } else if store.sidebarSelection != .allPublications {
            document?.groupTreeStore.selection = .allPublications
            store.setSidebarSelection(.allPublications)
            document?.reloadSidebar()
        } else {
            NSApp.sendAction(#selector(MainWindowController.showImportSheet), to: nil, from: self)
        }
    }

    @objc private func handleUserDefaultsChanged() {
        let defaults = UserDefaults.standard
        let density = defaults.folioComfortableRows
        let format = defaults.folioAuthorDisplayFormat
        let terms = defaults.folioIgnoredSortTerms
        let densityChanged = density != comfortableRows
        let formatChanged = format != authorFormat
        let needsSort = terms != ignoredSortTerms && store.sort.column == .title
        ignoredSortTerms = terms
        authorFormat = format
        if densityChanged {
            comfortableRows = density
            applyDensity()
        }
        if needsSort {
            store.refreshSort()
        } else if densityChanged || formatChanged {
            reloadPreservingSelection()
        }
    }

    public func reloadPreservingSelection() {
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        internalTableView.reloadData()
        updateEmptyState()
        var indexes = IndexSet()
        for id in store.selectedIDs {
            if let row = store.rowIndex(for: id) {
                indexes.insert(row)
            }
        }
        internalTableView.selectRowIndexes(indexes, byExtendingSelection: false)
    }

    private func configureColumns() {
        for field in LibraryColumn.allCases where field != .relevance {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(field.rawValue))
            column.title = field == .attachment ? "" : field.title
            column.headerToolTip = field.title
            switch field {
            case .attachment: column.minWidth = 24
            case .title: column.minWidth = 120
            case .year: column.minWidth = 56
            default: column.minWidth = 64
            }
            column.width = field.defaultWidth
            column.resizingMask = field == .title ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            column.sortDescriptorPrototype = NSSortDescriptor(key: field.rawValue, ascending: field != .year)
            column.isHidden = !LibraryColumn.defaultVisible.contains(field)
            internalTableView.addTableColumn(column)
        }
        internalTableView.autosaveName = "FolioPublications"
        internalTableView.autosaveTableColumns = true
        setSort(store.sort)
    }

    func setSort(_ sort: LibrarySort) {
        internalTableView.sortDescriptors = [NSSortDescriptor(key: sort.column.rawValue, ascending: sort.ascending)]
    }

    private func applyDensity() {
        internalTableView.rowHeight = comfortableRows ? 44 : 26
        internalTableView.usesAlternatingRowBackgroundColors = !comfortableRows
    }

    func column(for key: String) -> NSTableColumn? {
        internalTableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(key))
    }

    @objc func toggleColumn(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let column = column(for: key) else { return }
        guard column.isHidden || internalTableView.tableColumns.filter({ !$0.isHidden }).count > 1 else { return }
        column.isHidden.toggle()
        internalTableView.sizeToFit()
    }

    // MARK: - QuickLook (Spacebar)

    @objc public func toggleQuickLook() {
        quickLook(clickedOrSelectedPublications())
    }

    func quickLook(_ publications: [Publication]) {
        let urls = publications.compactMap { $0.pdfLink(relativeTo: document?.baseDirectoryURL).url }
        guard !urls.isEmpty else { return }
        quickLookURLs = urls
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        quickLookURLs.count
    }

    public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        quickLookURLs[index] as NSURL
    }

    // MARK: - NSTableViewDataSource & Drag/Drop

    public func numberOfRows(in tableView: NSTableView) -> Int {
        store.rows.count
    }

    public func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let first = tableView.sortDescriptors.first,
              let key = first.key,
              let col = LibraryColumn(rawValue: key) else { return }
        store.setSort(LibrarySort(column: col, ascending: first.ascending))
    }

    public func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard row >= 0, row < store.rows.count else { return nil }
        return store.rows[row].citeKey as NSString
    }

    public func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty else { return [] }
        let isLitImport = urls.allSatisfy { ["bib", "bibtex", "ris", "enw", "refer", "nbib"].contains($0.pathExtension.lowercased()) }
        if isLitImport {
            tableView.setDropRow(-1, dropOperation: .on)
            return .copy
        }
        if dropOperation == .on && row >= 0 && row < store.rows.count {
            return .copy
        }
        return []
    }

    public func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty else { return false }
        let isLitImport = urls.allSatisfy { ["bib", "bibtex", "ris", "enw", "refer", "nbib"].contains($0.pathExtension.lowercased()) }
        if isLitImport {
            document?.importLiteratureFiles(urls)
            return true
        }
        guard row >= 0, row < store.rows.count else { return false }
        let pubID = store.rows[row].id
        for url in urls {
            document?.attachFile(url: url, to: pubID)
        }
        return true
    }

    // MARK: - NSTableViewDelegate

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colID = tableColumn?.identifier.rawValue,
              let col = LibraryColumn(rawValue: colID),
              row >= 0, row < store.rows.count else { return nil }
        let pub = store.rows[row]

        if col == .attachment {
            let id = NSUserInterfaceItemIdentifier("AttachmentCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(iv)
                v.imageView = iv
                NSLayoutConstraint.activate([
                    iv.centerXAnchor.constraint(equalTo: v.centerXAnchor),
                    iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 14),
                    iv.heightAnchor.constraint(equalToConstant: 14),
                ])
                return v
            }()
            let status = pub.pdfLink(relativeTo: document?.baseDirectoryURL)
            switch status {
            case .available:
                cell.imageView?.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Preview PDF")
                cell.imageView?.contentTintColor = .secondaryLabelColor
                cell.toolTip = "Preview PDF"
            case .missing:
                cell.imageView?.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "PDF Not Found")
                cell.imageView?.contentTintColor = .systemOrange
                cell.toolTip = "PDF Not Found — Locate PDF…"
            case .none:
                cell.imageView?.image = pub.localFiles.isEmpty ? nil : NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Attachment")
                cell.imageView?.contentTintColor = .secondaryLabelColor
                cell.toolTip = pub.localFiles.isEmpty ? nil : "Attachment"
            }
            return cell
        }

        let cellID = NSUserInterfaceItemIdentifier("TextCell_\(col.rawValue)")
        if col == .title {
            let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? PublicationTitleCell
                ?? PublicationTitleCell(identifier: cellID)
            cell.configure(pub, comfortable: comfortableRows)
            return cell
        }
        let cell = (tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = cellID
            let tf = NSTextField(labelWithString: "")
            tf.translatesAutoresizingMaskIntoConstraints = false
            tf.lineBreakMode = .byTruncatingTail
            tf.maximumNumberOfLines = 1
            switch col {
            case .citeKey:
                tf.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
                tf.textColor = .secondaryLabelColor
            case .year:
                tf.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
                tf.textColor = .secondaryLabelColor
            default:
                tf.font = .systemFont(ofSize: 12.5, weight: .regular)
                tf.textColor = .secondaryLabelColor
            }
            v.addSubview(tf)
            v.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            ])
            return v
        }()

        switch col {
        case .pubType: cell.textField?.stringValue = pub.entryType
        case .citeKey: cell.textField?.stringValue = pub.citeKey
        case .author:
            cell.textField?.stringValue = authorFormat.format(pub.authors, fallback: pub.authorSummary)
        case .year: cell.textField?.stringValue = pub.year
        case .journal: cell.textField?.stringValue = pub.journalOrVenue
        case .rating: cell.textField?.stringValue = pub.rating > 0 ? String(repeating: "★", count: pub.rating) : ""
        case .relevance: cell.textField?.stringValue = String(format: "%.1f", store.relevanceByID[pub.id] ?? 0)
        case .title, .attachment: break
        }
        cell.toolTip = col == .author ? pub.authorSummary : cell.textField?.stringValue
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        let ids = Set(internalTableView.selectedRowIndexes.compactMap { row -> PublicationID? in
            guard row >= 0, row < store.rows.count else { return nil }
            return store.rows[row].id
        })
        store.selectedIDs = ids
        onSelectionChanged()
    }

    // MARK: - Context Menus & Actions

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === internalTableView.headerView?.menu {
            for col in LibraryColumn.allCases where col != .relevance {
                let item = NSMenuItem(title: col.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = col.rawValue
                item.state = column(for: col.rawValue)?.isHidden == false ? .on : .off
                menu.addItem(item)
            }
            return
        }

        let targetPubs = clickedOrSelectedPublications()
        guard !targetPubs.isEmpty else { return }

        if targetPubs.count == 1,
           case .available(let att, let fileURL) = targetPubs[0].pdfLink(relativeTo: document?.baseDirectoryURL) {
            let ql = NSMenuItem(title: "Quick Look PDF", action: #selector(toggleQuickLook), keyEquivalent: "")
            ql.target = self
            menu.addItem(ql)
            let readerName = SkimNotesReader.preferredPDFReaderName(customPath: FolioSettingsSnapshot.current().preferredPDFAppPath)
            let openSkim = NSMenuItem(title: "Open in \(readerName)", action: #selector(openInSkimAction(_:)), keyEquivalent: "")
            openSkim.representedObject = fileURL
            openSkim.target = self
            menu.addItem(openSkim)
            let autoFile = NSMenuItem(title: "AutoFile Attachment", action: #selector(autoFileAction(_:)), keyEquivalent: "")
            autoFile.representedObject = (targetPubs[0].id, att.id)
            autoFile.target = self
            menu.addItem(autoFile)
            let reveal = NSMenuItem(title: "Show in Finder", action: #selector(revealAttachment(_:)), keyEquivalent: "")
            reveal.representedObject = fileURL
            reveal.target = self
            menu.addItem(reveal)
            menu.addItem(.separator())
        }

        for style in CitationStyle.allCases {
            let item = NSMenuItem(title: "Copy as \(style.rawValue)", action: #selector(copyWithStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            menu.addItem(item)
        }

        let collections = NSMenu(title: "Add to Collection")
        populateCollections(collections, for: targetPubs)
        if !collections.items.isEmpty {
            menu.addItem(.separator())
            menu.addItem(withTitle: collections.title, action: nil, keyEquivalent: "").submenu = collections
        }

        if targetPubs.count == 1 {
            menu.addItem(.separator())
            let genKey = NSMenuItem(title: "Regenerate Cite Key", action: #selector(regenerateCiteKeyAction(_:)), keyEquivalent: "")
            genKey.target = self
            genKey.representedObject = targetPubs[0].id
            menu.addItem(genKey)
        }

        menu.addItem(.separator())
        let del = NSMenuItem(title: targetPubs.count > 1 ? "Delete \(targetPubs.count) Publications" : "Delete Publication", action: #selector(deleteSelected), keyEquivalent: "")
        del.target = self
        menu.addItem(del)
    }

    func populateCollections(_ menu: NSMenu, for publications: [Publication]) {
        guard let groups = document?.model.staticGroups else { return }
        let keys = publications.map(\.citeKey)
        for group in groups {
            let action = keys.isEmpty ? nil : #selector(addToCollectionAction(_:))
            let item = menu.addItem(withTitle: group.name, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = (keys, group.id)
        }
    }

    private func clickedOrSelectedPublications() -> [Publication] {
        let clicked = internalTableView.clickedRow
        if clicked >= 0 && !internalTableView.selectedRowIndexes.contains(clicked) && clicked < store.rows.count {
            return [store.rows[clicked]]
        }
        return store.selectedPublications
    }

    @objc private func copyWithStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let style = CitationStyle(rawValue: raw) else { return }
        document?.copyCitation(clickedOrSelectedPublications(), as: style)
    }

    @objc private func handleTableClick() {
        let index = internalTableView.clickedColumn
        guard index >= 0, internalTableView.clickedRow >= 0,
              internalTableView.tableColumns[index].identifier.rawValue == LibraryColumn.attachment.rawValue,
              store.selectedIDs.count == 1, let pub = store.selectedPublications.first,
              pub.pdfLink(relativeTo: document?.baseDirectoryURL) != .none else { return }
        onPreviewPDF?()
    }

    @objc private func openPrimaryAttachment() {
        guard let pub = clickedOrSelectedPublications().first else { return }
        let base = document?.baseDirectoryURL
        if let url = pub.pdfLink(relativeTo: base).url {
            document?.openInSkim(url)
        } else if let url = pub.primaryExistingLocalFileURL(relativeTo: base) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openInSkimAction(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        document?.openInSkim(url)
    }

    @objc private func autoFileAction(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (PublicationID, UUID) else { return }
        document?.runAutoFile(pair.0, attachmentID: pair.1)
    }

    @objc private func addToCollectionAction(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? ([String], UUID) else { return }
        document?.assignCiteKeys(pair.0, toStaticGroup: pair.1)
    }

    @objc private func regenerateCiteKeyAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? PublicationID else { return }
        document?.regenerateCiteKey(for: id)
    }

    @objc private func revealAttachment(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc public func deleteSelected() {
        deletePublications(clickedOrSelectedPublications())
    }

    func deletePublications(_ targets: [Publication]) {
        guard !targets.isEmpty else { return }
        if FolioSettingsSnapshot.current().warnBeforeDelete {
            let alert = NSAlert()
            alert.messageText = targets.count == 1 ? "Delete Publication?" : "Delete \(targets.count) Publications?"
            alert.informativeText = "You can undo this action with ⌘Z."
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            alert.alertStyle = .warning
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        document?.deletePublications(ids: Set(targets.map(\.id)))
    }
}
