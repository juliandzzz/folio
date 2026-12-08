import Cocoa
import UniformTypeIdentifiers
import FolioCore

/// Clean-room concurrent `NSDocument`.
/// Class-level `nonisolated` so AppKit's concurrent background reading (`init`, `read(from:ofType:)`) and
/// background autosaving (`data(ofType:)`, `write(to:ofType:)`) never trip MainActor executor assertions
/// or deadlock on `DispatchQueue.main.sync`. All UI/store/Undo operations stay strictly `@MainActor`.
public final class FolioDocument: NSDocument, @unchecked Sendable {
    private struct SnapshotBox: Sendable {
        var model: LibraryDocumentModel = LibraryDocumentModel()
        var sortColumnID: String = LibraryColumn.year.rawValue
        var sortAscending: Bool = false
    }

    private let snapshotLock = NSLock()
    private var snapshotBox = SnapshotBox()

    @MainActor public private(set) var model: LibraryDocumentModel = LibraryDocumentModel()
    @MainActor public lazy var libraryStore: LibraryStore = LibraryStore()
    @MainActor public lazy var groupTreeStore: GroupTreeStore = GroupTreeStore()
    @MainActor public lazy var inspectorStore: InspectorStore = {
        let store = InspectorStore()
        store.onCommitPublication = { [weak self] updated in
            self?.updatePublication(updated)
        }
        return store
    }()

    @MainActor private var mainWindowController: MainWindowController?
    @MainActor private var hasMadeWindowControllers = false

    public nonisolated override class var autosavesInPlace: Bool { true }

    public nonisolated override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool {
        true
    }

    public nonisolated override init() {
        super.init()
    }

    @MainActor public var baseDirectoryURL: URL? {
        fileURL?.deletingLastPathComponent()
    }

    @MainActor
    public override func makeWindowControllers() {
        hasMadeWindowControllers = true
        let staged = readSnapshotBox().model
        self.model = staged
        _ = inspectorStore
        let wc = MainWindowController(document: self)
        self.mainWindowController = wc
        addWindowController(wc)
        publishModelToStores()
    }

    // MARK: - Thread-Safe Snapshot Handoff

    private func readSnapshotBox() -> SnapshotBox {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        return snapshotBox
    }

    private func writeSnapshotModel(_ newModel: LibraryDocumentModel, sortColumnID: String? = nil, sortAscending: Bool? = nil) {
        snapshotLock.lock()
        snapshotBox.model = newModel
        if let sortColumnID { snapshotBox.sortColumnID = sortColumnID }
        if let sortAscending { snapshotBox.sortAscending = sortAscending }
        snapshotLock.unlock()
    }

    // MARK: - Concurrent Off-Main Read & Bulk Transactional Save

    public nonisolated override func read(from data: Data, ofType typeName: String) throws {
        let parsed = try LibraryDocumentModel.parse(bibData: data, sidecar: nil)
        writeSnapshotModel(parsed)
        Task { @MainActor [weak self] in
            self?.installStagedModelIfLoaded()
        }
    }

    public nonisolated override func read(from url: URL, ofType typeName: String) throws {
        let data = try Data(contentsOf: url)
        let sidecar = SidecarCodec.load(for: url)
        let parsed = try LibraryDocumentModel.parse(bibData: data, sidecar: sidecar)
        writeSnapshotModel(
            parsed,
            sortColumnID: sidecar?.viewState?.sortColumnID,
            sortAscending: sidecar?.viewState?.sortAscending
        )
        Task { @MainActor [weak self] in
            self?.installStagedModelIfLoaded()
        }
    }

    @MainActor
    private func installStagedModelIfLoaded() {
        guard hasMadeWindowControllers else { return }
        let box = readSnapshotBox()
        self.model = box.model
        if let col = LibraryColumn(rawValue: box.sortColumnID) {
            libraryStore.setSort(LibrarySort(column: col, ascending: box.sortAscending))
        }
        publishModelToStores()
    }

    public nonisolated override func data(ofType typeName: String) throws -> Data {
        let snapshot = readSnapshotBox().model
        return try snapshot.serializeBibTeX()
    }

    public nonisolated override func write(to url: URL, ofType typeName: String) throws {
        let box = readSnapshotBox()
        let bibData = try box.model.serializeBibTeX()
        try bibData.write(to: url, options: .atomic)

        let hasCustomGroups = !box.model.staticGroups.isEmpty
        if hasCustomGroups || FileManager.default.fileExists(atPath: SidecarCodec.sidecarURL(for: url).path) {
            let manifest = SidecarManifest(
                anchors: .init(
                    bibFileName: url.lastPathComponent,
                    bibFileHash: SidecarCodec.sha256Hex(of: bibData),
                    publicationCount: box.model.publications.count
                ),
                groups: .init(staticGroups: box.model.staticGroups, smartGroups: box.model.smartGroups),
                viewState: .init(sortColumnID: box.sortColumnID, sortAscending: box.sortAscending, visibleColumnIDs: nil)
            )
            try? SidecarCodec.save(manifest, for: url)
        }
    }

    // MARK: - Single MainActor Command Reducer (with UndoManager)

    @MainActor
    public func applyMutation(actionName: String, _ mutate: (inout LibraryDocumentModel) -> Void) {
        let previous = model
        var next = model
        mutate(&next)
        next.generation = model.generation &+ 1
        model = next
        writeSnapshotModel(next, sortColumnID: libraryStore.sort.column.rawValue, sortAscending: libraryStore.sort.ascending)
        publishModelToStores()
        updateChangeCount(.changeDone)

        undoManager?.registerUndo(withTarget: self) { doc in
            MainActor.assumeIsolated {
                doc.restoreSnapshot(previous, actionName: actionName)
            }
        }
        undoManager?.setActionName(actionName)
    }

    @MainActor
    private func restoreSnapshot(_ snapshot: LibraryDocumentModel, actionName: String) {
        let current = model
        var restored = snapshot
        restored.generation = current.generation &+ 1
        model = restored
        writeSnapshotModel(restored, sortColumnID: libraryStore.sort.column.rawValue, sortAscending: libraryStore.sort.ascending)
        publishModelToStores()
        undoManager?.registerUndo(withTarget: self) { doc in
            MainActor.assumeIsolated {
                doc.restoreSnapshot(current, actionName: actionName)
            }
        }
        undoManager?.setActionName(actionName)
    }

    @MainActor
    public func addPublications(_ newPubs: [Publication]) {
        guard !newPubs.isEmpty else { return }
        applyMutation(actionName: newPubs.count == 1 ? "Add Publication" : "Add Publications") { m in
            var existingKeys = Set(m.publications.map(\.citeKey))
            for var pub in newPubs {
                if pub.citeKey.isEmpty || existingKeys.contains(pub.citeKey) {
                    pub.citeKey = CitationFormatter.generateCiteKey(for: pub, existingKeys: existingKeys)
                }
                existingKeys.insert(pub.citeKey)
                m.publications.append(pub)
            }
        }
        if let last = model.publications.last {
            mainWindowController?.selectPublication(last.id)
        }
    }

    @MainActor
    public func updatePublication(_ updated: Publication) {
        applyMutation(actionName: "Edit Publication") { m in
            if let idx = m.publications.firstIndex(where: { $0.id == updated.id }) {
                m.publications[idx] = updated
            }
        }
    }

    @MainActor
    public func deletePublications(ids: Set<PublicationID>) {
        guard !ids.isEmpty else { return }
        applyMutation(actionName: ids.count == 1 ? "Delete Publication" : "Delete Publications") { m in
            m.publications.removeAll { ids.contains($0.id) }
        }
    }

    @MainActor
    public func regenerateCiteKey(for id: PublicationID) {
        guard var pub = libraryStore.publication(for: id) else { return }
        let existing = Set(model.publications.filter { $0.id != id }.map(\.citeKey))
        pub.citeKey = CitationFormatter.generateCiteKey(for: pub, existingKeys: existing)
        updatePublication(pub)
    }

    @MainActor
    public func createStaticGroup(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        applyMutation(actionName: "New Collection") { m in
            m.staticGroups.append(SidecarManifest.StaticGroupRecord(name: trimmed))
        }
    }

    @MainActor
    public func renameStaticGroup(id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        applyMutation(actionName: "Rename Collection") { m in
            if let idx = m.staticGroups.firstIndex(where: { $0.id == id }) {
                m.staticGroups[idx].name = trimmed
            }
        }
    }

    @MainActor
    public func deleteStaticGroup(id: UUID) {
        applyMutation(actionName: "Delete Collection") { m in
            m.staticGroups.removeAll { $0.id == id }
        }
        if case .staticGroup(id) = groupTreeStore.selection {
            groupTreeStore.selection = .allPublications
            libraryStore.setSidebarSelection(.allPublications)
        }
    }

    @MainActor
    public func addSmartGroup(_ group: SmartGroup) {
        applyMutation(actionName: "New Smart Group") { m in
            m.smartGroups.append(group)
        }
    }

    @MainActor
    public func deleteSmartGroup(id: UUID) {
        applyMutation(actionName: "Delete Smart Group") { m in
            m.smartGroups.removeAll { $0.id == id }
        }
        if case .smartGroup(id) = groupTreeStore.selection {
            groupTreeStore.selection = .allPublications
            libraryStore.setSidebarSelection(.allPublications)
        }
    }

    @MainActor
    public func assignCiteKeys(_ citeKeys: [String], toStaticGroup groupID: UUID) {
        guard !citeKeys.isEmpty else { return }
        applyMutation(actionName: "Add to Collection") { m in
            guard let idx = m.staticGroups.firstIndex(where: { $0.id == groupID }) else { return }
            var set = Set(m.staticGroups[idx].citeKeys)
            for key in citeKeys { set.insert(key) }
            m.staticGroups[idx].citeKeys = set.sorted()
        }
    }

    @MainActor
    func copyCitation(_ publications: [Publication], as style: CitationStyle? = nil) {
        guard !publications.isEmpty else { return }
        let text = CitationFormatter.format(publications, style: style ?? FolioSettingsSnapshot.current().defaultCitationStyle)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @MainActor
    func choosePDF(for id: PublicationID, replacing link: LinkedAttachment? = nil) {
        guard let window = mainWindowController?.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.prompt = link == nil ? "Attach" : "Choose"
        if let link { panel.message = "Select the PDF to link in place of “\(link.displayName)”." }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            if let link {
                guard var pub = libraryStore.publication(for: id),
                      let index = pub.attachments.firstIndex(where: { $0.id == link.id }) else { return }
                let base = baseDirectoryURL
                if pub.localFiles.contains(where: { $0.id != link.id && $0.resolvedURL(relativeTo: base)?.standardizedFileURL == url.standardizedFileURL }) {
                    pub.attachments.remove(at: index)
                } else {
                    pub.attachments[index] = BdskFileCodec.makeLocalAttachment(fileURL: url, relativeTo: base)
                }
                updatePublication(pub)
            } else {
                attachFile(url: url, to: id)
            }
        }
    }

    @MainActor
    public func attachFile(url: URL, to publicationID: PublicationID) {
        guard var pub = libraryStore.publication(for: publicationID) else { return }
        let standardized = url.standardizedFileURL
        // Avoid duplicate attachments pointing at the exact same file
        if pub.localFiles.contains(where: { $0.resolvedURL(relativeTo: baseDirectoryURL)?.standardizedFileURL == standardized }) {
            return
        }
        let att = BdskFileCodec.makeLocalAttachment(fileURL: standardized, relativeTo: baseDirectoryURL)
        pub.attachments.append(att)
        updatePublication(pub)
        let settings = FolioSettingsSnapshot.current()
        if settings.autoFileAutomatically {
            let papersDir = resolvedPapersDirectory()
            let alreadyInPapersDir = standardized.path.hasPrefix(papersDir.standardizedFileURL.path + "/")
            if !alreadyInPapersDir {
                runAutoFile(publicationID, attachmentID: att.id)
            }
        }
    }

    @MainActor
    public func removeAttachment(id attachmentID: UUID, from publicationID: PublicationID) {
        guard var pub = libraryStore.publication(for: publicationID),
              let idx = pub.attachments.firstIndex(where: { $0.id == attachmentID }) else { return }
        pub.attachments.remove(at: idx)
        updatePublication(pub)
    }

    @MainActor
    public func consolidateAttachments() -> LibraryDocumentModel.AttachmentConsolidationReport {
        var report = LibraryDocumentModel.AttachmentConsolidationReport(normalizedCount: 0, deduplicatedCount: 0, missingCount: 0)
        let baseDir = baseDirectoryURL
        applyMutation(actionName: "Consolidate File Links") { m in
            report = m.consolidateAttachments(baseDirectory: baseDir)
        }
        return report
    }

    @MainActor
    private func resolvedPapersDirectory() -> URL {
        let configuredDir = UserDefaults.standard.string(forKey: "autoFilePapersDirectory")
        if let configuredDir, !configuredDir.isEmpty {
            return URL(fileURLWithPath: (configuredDir as NSString).expandingTildeInPath, isDirectory: true)
        } else if let base = baseDirectoryURL {
            return base.appendingPathComponent("Papers", isDirectory: true)
        } else {
            return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Papers", isDirectory: true)
        }
    }

    @MainActor
    func runAutoFile(_ id: PublicationID, attachmentID: UUID) {
        do {
            try autoFileAttachment(for: id, attachmentID: attachmentID)
        } catch {
            presentError(error)
        }
    }

    @MainActor
    public func autoFileAttachment(for publicationID: PublicationID, attachmentID: UUID) throws {
        guard var pub = libraryStore.publication(for: publicationID),
              let idx = pub.attachments.firstIndex(where: { $0.id == attachmentID }),
              let sourceURL = pub.attachments[idx].resolvedURL(relativeTo: baseDirectoryURL) else { return }
        let papersDir = resolvedPapersDirectory()
        let settings = FolioSettingsSnapshot.current()
        let movedURL = try AutoFiler.fileAttachment(at: sourceURL, for: pub, papersDirectory: papersDir, format: settings.autoFileFormat, lowercase: settings.autoFileLowercase, move: true)
        pub.attachments[idx] = BdskFileCodec.makeLocalAttachment(fileURL: movedURL, relativeTo: baseDirectoryURL)
        updatePublication(pub)
    }

    @MainActor
    public func importLiteratureFiles(_ urls: [URL]) {
        var imported: [Publication] = []
        for url in urls {
            let ext = url.pathExtension.lowercased()
            guard let content = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { continue }
            let format: LiteratureFormat
            switch ext {
            case "ris": format = .ris
            case "enw", "refer": format = .refer
            case "nbib": format = .medline
            case "xml": format = .pubmedXML
            default: format = .bibtex
            }
            if let parsed = try? FolioCoreBridge.parseDocument(content, format: format) {
                imported.append(contentsOf: parsed.entries.map { Publication(from: $0) })
            }
        }
        addPublications(imported)
    }

    @MainActor
    public func openInSkim(_ url: URL) {
        let customPath = FolioSettingsSnapshot.current().preferredPDFAppPath
        let preferred = !customPath.isEmpty ? URL(fileURLWithPath: customPath) : SkimNotesReader.preferredSkimApplicationURL()
        if let skimApp = preferred {
            NSWorkspace.shared.open([url], withApplicationAt: skimApp, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    public func syncInspectorSelection() {
        inspectorStore.updateSelection(libraryStore.selectedPublications)
    }

    @MainActor
    func reloadSidebar() {
        mainWindowController?.reloadSidebar()
    }

    @MainActor
    public func setCategoryField(_ field: String) {
        groupTreeStore.categoryField = field
        groupTreeStore.rebuild(from: model)
        mainWindowController?.reloadSidebar()
    }

    @MainActor
    private func publishModelToStores() {
        groupTreeStore.rebuild(from: model)
        libraryStore.apply(model: model, baseDirectory: baseDirectoryURL)
        mainWindowController?.reloadSidebar()
    }
}
