import Cocoa
import FolioCore

/// Native AppKit `NSOutlineView` (.sourceList) sidebar.
/// Supports collections, smart groups, dynamic category fields, context menus, and drag-and-drop.
@MainActor
public final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    private let groupStore: GroupTreeStore
    private var showCounts = UserDefaults.standard.folioShowSidebarCounts
    private let onSelect: (SidebarSelection) -> Void
    private let onCreateCollection: (String) -> Void
    private let onRenameCollection: (UUID, String) -> Void
    private let onDeleteStaticGroup: (UUID) -> Void
    private let onDeleteSmartGroup: (UUID) -> Void
    private let onRequestSmartGroupSheet: () -> Void
    private let onChangeCategoryField: (String) -> Void
    private let onDropCiteKeys: ([String], UUID) -> Void

    private let scrollView = NSScrollView()
    private let outlineView = NSOutlineView()
    private var sectionBoxes: [SectionBox] = []

    private final class SectionBox: NSObject {
        let section: SidebarSection
        let children: [ItemBox]
        init(_ section: SidebarSection) {
            self.section = section
            self.children = section.items.map(ItemBox.init)
        }
    }

    private final class ItemBox: NSObject {
        let item: SidebarItem
        init(_ item: SidebarItem) { self.item = item }
    }

    public init(
        groupStore: GroupTreeStore,
        onSelect: @escaping (SidebarSelection) -> Void,
        onCreateCollection: @escaping (String) -> Void,
        onRenameCollection: @escaping (UUID, String) -> Void,
        onDeleteStaticGroup: @escaping (UUID) -> Void,
        onDeleteSmartGroup: @escaping (UUID) -> Void,
        onRequestSmartGroupSheet: @escaping () -> Void,
        onChangeCategoryField: @escaping (String) -> Void,
        onDropCiteKeys: @escaping ([String], UUID) -> Void
    ) {
        self.groupStore = groupStore
        self.onSelect = onSelect
        self.onCreateCollection = onCreateCollection
        self.onRenameCollection = onRenameCollection
        self.onDeleteStaticGroup = onDeleteStaticGroup
        self.onDeleteSmartGroup = onDeleteSmartGroup
        self.onRequestSmartGroupSheet = onRequestSmartGroupSheet
        self.onChangeCategoryField = onChangeCategoryField
        self.onDropCiteKeys = onDropCiteKeys
        super.init(nibName: nil, bundle: nil)
    }

    public required init?(coder: NSCoder) { fatalError("Use init(groupStore:...)") }

    public override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 600))
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarColumn"))
        col.resizingMask = .autoresizingMask
        outlineView.addTableColumn(col)
        outlineView.outlineTableColumn = col
        outlineView.headerView = nil
        outlineView.style = .sourceList
        outlineView.floatsGroupRows = false
        outlineView.rowSizeStyle = .default
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.registerForDraggedTypes([.string])

        let menu = NSMenu(title: "Sidebar")
        menu.delegate = self
        outlineView.menu = menu

        scrollView.documentView = outlineView
        container.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        self.view = container
        reload()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleUserDefaultsChanged),
            name: UserDefaults.didChangeNotification,
            object: UserDefaults.standard
        )
    }

    @objc private func handleUserDefaultsChanged() {
        let showCounts = UserDefaults.standard.folioShowSidebarCounts
        guard showCounts != self.showCounts else { return }
        self.showCounts = showCounts
        let visible = outlineView.rows(in: outlineView.visibleRect)
        if visible.length > 0 {
            outlineView.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<NSMaxRange(visible)),
                                   columnIndexes: IndexSet(integer: 0))
        }
    }

    public func reload() {
        sectionBoxes = groupStore.sections.map(SectionBox.init)
        outlineView.reloadData()
        for box in sectionBoxes {
            outlineView.expandItem(box)
        }
        restoreSelection()
    }

    private func restoreSelection() {
        for row in 0..<outlineView.numberOfRows {
            if let box = outlineView.item(atRow: row) as? ItemBox, box.item.selection == groupStore.selection {
                outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                return
            }
        }
    }

    // MARK: - Dynamic Context Menu

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let newCol = NSMenuItem(title: "New Collection…", action: #selector(promptNewCollection), keyEquivalent: "")
        newCol.target = self
        menu.addItem(newCol)

        let newSmart = NSMenuItem(title: "New Smart Group…", action: #selector(requestSmartGroup), keyEquivalent: "")
        newSmart.target = self
        menu.addItem(newSmart)

        let clickedRow = outlineView.clickedRow
        if clickedRow >= 0, let box = outlineView.item(atRow: clickedRow) as? ItemBox {
            switch box.item.selection {
            case .staticGroup(let id):
                menu.addItem(.separator())
                let rename = NSMenuItem(title: "Rename Collection…", action: #selector(promptRenameCollection(_:)), keyEquivalent: "")
                rename.target = self
                rename.representedObject = (id, box.item.title)
                menu.addItem(rename)
                let del = NSMenuItem(title: "Delete Collection", action: #selector(deleteStaticGroupAction(_:)), keyEquivalent: "")
                del.target = self
                del.representedObject = id
                menu.addItem(del)
            case .smartGroup(let id):
                menu.addItem(.separator())
                let del = NSMenuItem(title: "Delete Smart Group", action: #selector(deleteSmartGroupAction(_:)), keyEquivalent: "")
                del.target = self
                del.representedObject = id
                menu.addItem(del)
            default:
                break
            }
        }

        menu.addItem(.separator())
        let catItem = NSMenuItem(title: "Group Categories By", action: nil, keyEquivalent: "")
        let catSubmenu = NSMenu(title: "Category Field")
        for field in ["Keywords", "Year", "Author", "Journal"] {
            let mi = NSMenuItem(title: field, action: #selector(selectCategoryField(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = field
            mi.state = (groupStore.categoryField.caseInsensitiveCompare(field) == .orderedSame) ? .on : .off
            catSubmenu.addItem(mi)
        }
        catItem.submenu = catSubmenu
        menu.addItem(catItem)
    }

    @objc private func promptNewCollection() {
        let alert = NSAlert()
        alert.messageText = "New Collection"
        alert.informativeText = "Enter a name for this static collection."
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Reading List"
        alert.accessoryView = field
        if alert.runModal() == .alertFirstButtonReturn {
            onCreateCollection(field.stringValue)
        }
    }

    @objc private func promptRenameCollection(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? (UUID, String) else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Collection"
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = pair.1
        alert.accessoryView = field
        if alert.runModal() == .alertFirstButtonReturn {
            onRenameCollection(pair.0, field.stringValue)
        }
    }

    @objc private func deleteStaticGroupAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        onDeleteStaticGroup(id)
    }

    @objc private func deleteSmartGroupAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        onDeleteSmartGroup(id)
    }

    @objc private func requestSmartGroup() {
        onRequestSmartGroupSheet()
    }

    @objc private func selectCategoryField(_ sender: NSMenuItem) {
        guard let field = sender.representedObject as? String else { return }
        onChangeCategoryField(field)
    }

    // MARK: - NSOutlineViewDataSource

    public func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return sectionBoxes.count }
        if let sec = item as? SectionBox { return sec.children.count }
        return 0
    }

    public func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil { return sectionBoxes[index] }
        return (item as! SectionBox).children[index]
    }

    public func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is SectionBox
    }

    public func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        item is SectionBox
    }

    public func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        item is ItemBox
    }

    public func outlineView(_ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard let box = item as? ItemBox, case .staticGroup = box.item.selection else { return [] }
        return .copy
    }

    public func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let box = item as? ItemBox, case .staticGroup(let groupID) = box.item.selection else { return false }
        guard let payload = info.draggingPasteboard.string(forType: .string) else { return false }
        let keys = payload.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        guard !keys.isEmpty else { return false }
        onDropCiteKeys(keys, groupID)
        return true
    }

    // MARK: - NSOutlineViewDelegate

    public func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let sec = item as? SectionBox {
            let id = NSUserInterfaceItemIdentifier("HeaderCell")
            let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = id
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 11, weight: .semibold)
                tf.textColor = .secondaryLabelColor
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(tf)
                v.textField = tf
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                ])
                return v
            }()
            cell.textField?.stringValue = sec.section.title
            return cell
        }

        guard let box = item as? ItemBox else { return nil }
        let id = NSUserInterfaceItemIdentifier("SidebarItemCell")
        let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? SidebarCountCellView) ?? {
            let v = SidebarCountCellView()
            v.identifier = id
            return v
        }()
        cell.configure(title: box.item.title, symbolName: box.item.symbolName, count: showCounts ? box.item.count : 0)
        return cell
    }

    public func outlineViewSelectionDidChange(_ notification: Notification) {
        let row = outlineView.selectedRow
        guard row >= 0, let box = outlineView.item(atRow: row) as? ItemBox else { return }
        groupStore.selection = box.item.selection
        onSelect(box.item.selection)
    }
}

@MainActor
private final class SidebarCountCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.font = .systemFont(ofSize: 13)
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        countLabel.textColor = .secondaryLabelColor
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(countLabel)
        self.imageView = iconView
        self.textField = titleLabel

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -6),
            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, symbolName: String, count: Int) {
        titleLabel.stringValue = title
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        countLabel.stringValue = count > 0 ? String(count) : ""
    }
}
