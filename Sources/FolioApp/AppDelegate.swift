import Cocoa
import FolioCore

public final class FolioDocumentController: NSDocumentController {
    public nonisolated override var defaultType: String? { "BibTeX Bibliography" }
    public nonisolated override func documentClass(forType typeName: String) -> AnyClass? { FolioDocument.self }
}

@main
@MainActor
public final class FolioAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var documentController: FolioDocumentController?

    public static func main() {
        let app = NSApplication.shared
        let delegate = FolioAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    public func applicationWillFinishLaunching(_ notification: Notification) {
        self.documentController = FolioDocumentController()
        buildMainMenu()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        let settings = FolioSettingsSnapshot.current()
        if NSDocumentController.shared.documents.isEmpty {
            switch settings.startupBehavior {
            case .openDefaultFile:
                if !settings.defaultBibFilePath.isEmpty {
                    let path = (settings.defaultBibFilePath as NSString).expandingTildeInPath
                    let url = URL(fileURLWithPath: path)
                    if FileManager.default.fileExists(atPath: url.path) {
                        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
                    }
                }
            case .openPanel:
                NSDocumentController.shared.openDocument(nil)
            case .newDocument, .doNothing:
                break
            }
        }
    }

    public func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        FolioSettingsSnapshot.current().startupBehavior == .newDocument
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.showWindow(nil)
        SettingsWindowController.shared.window?.makeKeyAndOrderFront(nil)
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let controller = NSApp.mainWindow?.windowController as? MainWindowController {
            controller.populateCollections(menu)
        }
        if menu.items.isEmpty {
            menu.addItem(withTitle: "No Collections", action: nil, keyEquivalent: "")
        }
    }

    private func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(withTitle: "Show Sidebar", action: #selector(MainWindowController.toggleLibrarySidebar), keyEquivalent: "s").keyEquivalentModifierMask = [.control, .command]
        menu.addItem(withTitle: "Show Inspector", action: #selector(MainWindowController.toggleLibraryInspector), keyEquivalent: "i").keyEquivalentModifierMask = [.option, .command]
        menu.addItem(.separator())
        let columns = NSMenu(title: "Columns")
        let sort = NSMenu(title: "Sort By")
        for field in LibraryColumn.allCases where field != .relevance {
            columns.addItem(withTitle: field.title, action: #selector(MainWindowController.changeColumn(_:)), keyEquivalent: "").representedObject = field.rawValue
            sort.addItem(withTitle: field.title, action: #selector(MainWindowController.changeSort(_:)), keyEquivalent: "").representedObject = field.rawValue
        }
        sort.addItem(.separator())
        for title in ["Ascending", "Descending"] {
            sort.addItem(withTitle: title, action: #selector(MainWindowController.changeDirection(_:)), keyEquivalent: "").tag = title == "Ascending" ? 1 : 0
        }
        let density = NSMenu(title: "Row Density")
        for title in ["Compact", "Comfortable"] {
            density.addItem(withTitle: title, action: #selector(MainWindowController.changeDensity(_:)), keyEquivalent: "").tag = title == "Comfortable" ? 1 : 0
        }
        for submenu in [columns, sort, density] {
            menu.addItem(withTitle: submenu.title, action: nil, keyEquivalent: "").submenu = submenu
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quick Look PDF", action: #selector(MainWindowController.quickLookSelection), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show Toolbar", action: #selector(NSWindow.toggleToolbarShown(_:)), keyEquivalent: "t").keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Customize Toolbar…", action: #selector(NSWindow.runToolbarCustomizationPalette(_:)), keyEquivalent: "")
        return menu
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Folio")
        appMenu.addItem(withTitle: "About Folio", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Folio", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Folio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // File menu
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "New Library", action: #selector(NSDocumentController.newDocument(_:)), keyEquivalent: "n")
        fileMenu.addItem(withTitle: "Open…", action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Save", action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
        let saveAs = NSMenuItem(title: "Save As…", action: #selector(NSDocument.saveAs(_:)), keyEquivalent: "S")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(saveAs)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // Edit menu
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Find in Library…", action: #selector(MainWindowController.focusSearch), keyEquivalent: "f")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        mainMenu.addItem(withTitle: "View", action: nil, keyEquivalent: "").submenu = viewMenu()

        // Publication menu
        let pubItem = NSMenuItem()
        let pubMenu = NSMenu(title: "Publication")
        pubMenu.addItem(withTitle: "Import DOI / arXiv / BibTeX…", action: #selector(MainWindowController.showImportSheet), keyEquivalent: "i")
        let newPub = NSMenuItem(title: "New Publication", action: #selector(MainWindowController.addBlankPublication), keyEquivalent: "n")
        newPub.keyEquivalentModifierMask = [.command, .option]
        pubMenu.addItem(newPub)
        let copyCite = NSMenuItem(title: "Copy Citation", action: #selector(MainWindowController.copyDefaultCitation), keyEquivalent: "c")
        copyCite.keyEquivalentModifierMask = [.command, .option]
        pubMenu.addItem(copyCite)
        let copyAs = NSMenu(title: "Copy Citation As")
        for style in CitationStyle.allCases {
            copyAs.addItem(withTitle: style.rawValue, action: #selector(MainWindowController.copyAs(_:)), keyEquivalent: "").representedObject = style.rawValue
        }
        pubMenu.addItem(withTitle: copyAs.title, action: nil, keyEquivalent: "").submenu = copyAs
        pubMenu.addItem(.separator())
        pubMenu.addItem(withTitle: "Open PDF", action: #selector(MainWindowController.openPDF), keyEquivalent: "")
        pubMenu.addItem(withTitle: "Attach PDF…", action: #selector(MainWindowController.attachPDF), keyEquivalent: "")
        pubMenu.addItem(withTitle: "Show in Finder", action: #selector(MainWindowController.revealPDF), keyEquivalent: "")
        pubMenu.addItem(.separator())
        let collections = NSMenu(title: "Add to Collection")
        collections.delegate = self
        pubMenu.addItem(withTitle: collections.title, action: nil, keyEquivalent: "").submenu = collections
        pubMenu.addItem(withTitle: "Mark as Read", action: #selector(MainWindowController.toggleRead), keyEquivalent: "")
        pubMenu.addItem(withTitle: "Regenerate Cite Key", action: #selector(MainWindowController.regenerateKey), keyEquivalent: "")
        pubMenu.addItem(withTitle: "Delete Publication…", action: #selector(MainWindowController.removeSelection), keyEquivalent: "")
        pubMenu.addItem(.separator())
        pubMenu.addItem(withTitle: "Consolidate File Links…", action: #selector(MainWindowController.consolidateFileLinks), keyEquivalent: "")
        pubItem.submenu = pubMenu
        mainMenu.addItem(pubItem)

        // Window menu
        let winItem = NSMenuItem()
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        winItem.submenu = winMenu
        mainMenu.addItem(winItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = winMenu
    }
}
