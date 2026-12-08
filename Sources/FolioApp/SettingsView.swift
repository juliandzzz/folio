import Cocoa
import SwiftUI
import Observation
import FolioCore

public enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    case general = "General"
    case display = "Display"
    case citations = "Citations"
    case files = "Files & BibTeX"
    case autoFile = "AutoFile"
    case citeKeys = "Cite Keys"
    case texPreview = "TeX Preview"
    case searchVerso = "Search & Verso"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .general: return "gearshape.fill"
        case .display: return "textformat.size"
        case .citations: return "quote.opening"
        case .files: return "doc.text.fill"
        case .autoFile: return "folder.fill"
        case .citeKeys: return "key.fill"
        case .texPreview: return "function"
        case .searchVerso: return "magnifyingglass"
        }
    }

    public var badgeColor: Color {
        switch self {
        case .general: return .gray
        case .display: return .blue
        case .citations: return .purple
        case .files: return .indigo
        case .autoFile: return .orange
        case .citeKeys: return .pink
        case .texPreview: return .teal
        case .searchVerso: return .green
        }
    }
}

@MainActor
@Observable
public final class SettingsNavigationModel {
    public static let shared = SettingsNavigationModel()
    public var selectedPane: SettingsPane = .general
}

/// Modern macOS 27 System Settings-style window: native `NSSplitViewController` with Liquid Glass translucent sidebar
/// extending behind the traffic lights + SwiftUI `.formStyle(.grouped)` detail panes.
@MainActor
public final class SettingsWindowController: NSWindowController {
    public static let shared = SettingsWindowController()
    private let splitController = NSSplitViewController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.toolbarStyle = .unified
        window.titleVisibility = .visible
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 680, height: 460)
        window.maxSize = NSSize(width: 980, height: 760)
        window.center()
        super.init(window: window)

        let nav = SettingsNavigationModel.shared
        let sidebarHost = NSHostingController(rootView: SettingsSidebarView(nav: nav))
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarHost)
        sidebarItem.minimumThickness = 195
        sidebarItem.maximumThickness = 230
        sidebarItem.canCollapse = false

        let detailHost = NSHostingController(rootView: SettingsDetailContainerView(nav: nav))
        let detailItem = NSSplitViewItem(viewController: detailHost)
        detailItem.minimumThickness = 460

        splitController.addSplitViewItem(sidebarItem)
        splitController.addSplitViewItem(detailItem)
        window.contentViewController = splitController
    }

    public required init?(coder: NSCoder) { fatalError() }
}

@MainActor
private struct SettingsSidebarView: View {
    @Bindable var nav: SettingsNavigationModel

    var body: some View {
        List(SettingsPane.allCases, selection: $nav.selectedPane) { pane in
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(pane.badgeColor.gradient)
                        .frame(width: 22, height: 22)
                    Image(systemName: pane.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text(pane.rawValue)
                    .font(.system(size: 13))
            }
            .padding(.vertical, 2)
            .tag(pane)
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(205)
    }
}

@MainActor
private struct SettingsDetailContainerView: View {
    @Bindable var nav: SettingsNavigationModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(nav.selectedPane.badgeColor.gradient)
                        .frame(width: 26, height: 26)
                    Image(systemName: nav.selectedPane.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text(nav.selectedPane.rawValue)
                    .font(.title2.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 8)

            Group {
                switch nav.selectedPane {
                case .general: GeneralSettingsPane()
                case .display: DisplaySettingsPane()
                case .citations: CitationsSettingsPane()
                case .files: FilesSettingsPane()
                case .autoFile: AutoFileSettingsPane()
                case .citeKeys: CiteKeysSettingsPane()
                case .texPreview: TeXPreviewSettingsPane()
                case .searchVerso: SearchVersoSettingsPane()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 1. General

@MainActor
private struct GeneralSettingsPane: View {
    @AppStorage("folio.startupBehavior") private var startupBehavior: String = StartupBehavior.newDocument.rawValue
    @AppStorage("folio.defaultBibFilePath") private var defaultBibFilePath: String = ""
    @AppStorage("folio.defaultEntryType") private var defaultEntryType: String = "article"
    @AppStorage("folio.warnBeforeDelete") private var warnBeforeDelete: Bool = true
    @AppStorage("folio.warnBeforeCiteKeyChange") private var warnBeforeCiteKeyChange: Bool = false
    @AppStorage("folio.askToTrashFiles") private var askToTrashFiles: Bool = true

    private let entryTypes = ["article", "inproceedings", "book", "incollection", "phdthesis", "mastersthesis", "techreport", "misc", "unpublished"]

    var body: some View {
        Form {
            Section("Startup") {
                Picker("When Folio starts", selection: $startupBehavior) {
                    ForEach(StartupBehavior.allCases) { opt in
                        Text(opt.rawValue).tag(opt.rawValue)
                    }
                }
                if startupBehavior == StartupBehavior.openDefaultFile.rawValue {
                    HStack {
                        TextField("Default .bib file", text: $defaultBibFilePath, prompt: Text("~/Documents/library.bib"))
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = true
                            panel.canChooseDirectories = false
                            if panel.runModal() == .OK, let url = panel.url {
                                defaultBibFilePath = (url.path as NSString).abbreviatingWithTildeInPath
                            }
                        }
                    }
                }
            }

            Section("New Publications") {
                Picker("Default entry type", selection: $defaultEntryType) {
                    ForEach(entryTypes, id: \.self) { t in
                        Text("@\(t)").tag(t)
                    }
                }
            }

            Section("Confirmations") {
                Toggle("Warn before deleting publications", isOn: $warnBeforeDelete)
                Toggle("Warn when modifying an existing Cite Key", isOn: $warnBeforeCiteKeyChange)
                Toggle("Ask before moving linked PDFs to Trash", isOn: $askToTrashFiles)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 2. Display

@MainActor
private struct DisplaySettingsPane: View {
    @AppStorage("folio.authorDisplayFormat") private var authorDisplayFormat: String = AuthorDisplayFormat.firstLast.rawValue
    @AppStorage("folio.showSidebarCounts") private var showSidebarCounts: Bool = true
    @AppStorage("folio.ignoredSortTerms") private var ignoredSortTerms: String = "The, A, An"

    var body: some View {
        Form {
            Section("Author Names") {
                Picker("Display format", selection: $authorDisplayFormat) {
                    ForEach(AuthorDisplayFormat.allCases) { fmt in
                        Text(fmt.rawValue).tag(fmt.rawValue)
                    }
                }
                LabeledContent("Example") {
                    let sample = AuthorName(original: "Vaswani, Ashish", first: "Ashish", last: "Vaswani")
                    let fmt = AuthorDisplayFormat(rawValue: authorDisplayFormat) ?? .firstLast
                    Text(fmt.format([sample], fallback: "Ashish Vaswani"))
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            Section("Sidebar & Sorting") {
                Toggle("Show item counts in sidebar groups", isOn: $showSidebarCounts)
                TextField("Ignored leading sort articles", text: $ignoredSortTerms)
                Text("Comma-separated prefixes ignored when sorting titles (e.g. The, A, An).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 3. Citations

@MainActor
private struct CitationsSettingsPane: View {
    @AppStorage("defaultCitationStyle") private var defaultCitationStyle: String = CitationStyle.latex.rawValue
    @AppStorage("folio.citeCommand") private var citeCommand: String = "\\cite"
    @AppStorage("folio.citeBracketStyle") private var citeBracketStyle: String = CiteBracketStyle.braces.rawValue
    @AppStorage("folio.separateMultipleCites") private var separateMultipleCites: Bool = false
    @AppStorage("folio.prependTilde") private var prependTilde: Bool = false

    private var livePreview: String {
        let p1 = Publication(entryType: "article", citeKey: "shannon1948", fields: ["Title": "A Mathematical Theory of Communication", "Author": "Shannon, Claude", "Year": "1948"])
        let p2 = Publication(entryType: "article", citeKey: "turing1936", fields: ["Title": "On Computable Numbers", "Author": "Turing, Alan", "Year": "1936"])
        let style = CitationStyle(rawValue: defaultCitationStyle) ?? .latex
        return CitationFormatter.format([p1, p2], style: style)
    }

    var body: some View {
        Form {
            Section("Copy & Drag Default") {
                Picker("Default citation format", selection: $defaultCitationStyle) {
                    ForEach(CitationStyle.allCases) { style in
                        Text(style.rawValue).tag(style.rawValue)
                    }
                }
            }

            Section("LaTeX / TeX Citation Syntax") {
                TextField("Command", text: $citeCommand)
                    .font(.body.monospaced())
                Picker("Brackets", selection: $citeBracketStyle) {
                    ForEach(CiteBracketStyle.allCases) { b in
                        Text(b.rawValue).tag(b.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("Separate command per item (\\cite{a} \\cite{b})", isOn: $separateMultipleCites)
                Toggle("Prepend non-breaking space (~)", isOn: $prependTilde)
            }

            Section("Live Preview") {
                Text(livePreview)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tint)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 4. Files & BibTeX

@MainActor
private struct FilesSettingsPane: View {
    @AppStorage("folio.bibEncoding") private var bibEncoding: String = BibTeXEncodingOption.utf8.rawValue
    @AppStorage("folio.shouldTeXifyOnSave") private var shouldTeXifyOnSave: Bool = false
    @AppStorage("folio.saveAnnoteAtEnd") private var saveAnnoteAtEnd: Bool = false
    @AppStorage("folio.normalizeAuthorsOnSave") private var normalizeAuthorsOnSave: Bool = false
    @AppStorage("folio.sortCrossrefsToBottom") private var sortCrossrefsToBottom: Bool = true
    @AppStorage("folio.duplicateBooktitleForCrossref") private var duplicateBooktitleForCrossref: Bool = true

    var body: some View {
        Form {
            Section("BibTeX Serialization") {
                Picker("File encoding", selection: $bibEncoding) {
                    ForEach(BibTeXEncodingOption.allCases) { enc in
                        Text(enc.rawValue).tag(enc.rawValue)
                    }
                }
                Toggle("Convert accented Unicode characters to TeX escapes on save", isOn: $shouldTeXifyOnSave)
                Toggle("Save normalized author names (Last, First)", isOn: $normalizeAuthorsOnSave)
                Toggle("Place Annote and Abstract at bottom of each entry", isOn: $saveAnnoteAtEnd)
            }

            Section("Crossref Inheritance") {
                Toggle("Sort crossref parent entries to bottom of .bib file", isOn: $sortCrossrefsToBottom)
                Toggle("Inherit Booktitle from parent Title for proceedings", isOn: $duplicateBooktitleForCrossref)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 5. AutoFile

@MainActor
private struct AutoFileSettingsPane: View {
    @AppStorage("folio.autoFileAutomatically") private var autoFileAutomatically: Bool = false
    @AppStorage("autoFilePapersDirectory") private var autoFilePapersDirectory: String = ""
    @AppStorage("autoFileFormat") private var autoFileFormat: String = AutoFiler.defaultFormat
    @AppStorage("folio.autoFileLowercase") private var autoFileLowercase: Bool = false

    private let presets: [(String, String)] = [
        ("Author / Title (BibDesk: %a1/%T5%n0%e)", "%a1/%T5%n0%e"),
        ("Year / CiteKey (%Y/%k%e)", "%Y/%k%e"),
        ("Author / Year / CiteKey (%a1/%Y/%k%e)", "%a1/%Y/%k%e"),
        ("Flat CiteKey (%k%e)", "%k%e"),
    ]

    private var previewPath: String {
        let sample = Publication(entryType: "article", citeKey: "shannon1948", fields: ["Title": "A Mathematical Theory of Communication", "Author": "Shannon, Claude", "Year": "1948"])
        let rel = AutoFiler.proposedRelativePath(for: sample, sourceExtension: "pdf", format: autoFileFormat, lowercase: autoFileLowercase)
        let root = autoFilePapersDirectory.isEmpty ? "<Library>/Papers" : autoFilePapersDirectory
        return "\(root)/\(rel)"
    }

    var body: some View {
        Form {
            Section("Behavior") {
                Toggle("Automatically file PDFs when attached or dropped", isOn: $autoFileAutomatically)
            }

            Section("Repository & Naming") {
                HStack {
                    TextField("Papers Folder", text: $autoFilePapersDirectory, prompt: Text("Default: <library>/Papers"))
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.canCreateDirectories = true
                        if panel.runModal() == .OK, let url = panel.url {
                            autoFilePapersDirectory = (url.path as NSString).abbreviatingWithTildeInPath
                        }
                    }
                    if !autoFilePapersDirectory.isEmpty {
                        Button {
                            let expanded = (autoFilePapersDirectory as NSString).expandingTildeInPath
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: expanded)])
                        } label: {
                            Image(systemName: "arrow.up.right.square")
                        }
                        .buttonStyle(.borderless)
                        .help("Reveal in Finder")
                    }
                }
                HStack {
                    TextField("Format Pattern", text: $autoFileFormat)
                        .font(.body.monospaced())
                    Menu("Presets") {
                        ForEach(presets, id: \.1) { preset in
                            Button(preset.0) { autoFileFormat = preset.1 }
                        }
                    }
                    .fixedSize()
                }
                Toggle("Force lowercase file and folder names", isOn: $autoFileLowercase)
                Text("BibDesk tokens: %a1 (authors), %T5 (title words), %Y/%y (year), %k (citeKey), %n0/%u2 (unique), %e (.ext)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Live Path Preview") {
                Label(previewPath, systemImage: "doc.fill")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.tint)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 6. Cite Keys

@MainActor
private struct CiteKeysSettingsPane: View {
    @AppStorage("folio.autoGenerateCiteKey") private var autoGenerateCiteKey: Bool = true
    @AppStorage("folio.citeKeyFormat") private var citeKeyFormat: String = "%a%Y%t"
    @AppStorage("folio.citeKeyLowercase") private var citeKeyLowercase: Bool = true

    private let presets: [(String, String)] = [
        ("Author:Year+Unique (Shannon:1948aa)", "%a1:%Y%u2"),
        ("AuthorYearTitle (shannon1948mathematical)", "%a%Y%t"),
        ("Author:Year (shannon:1948)", "%a1:%Y"),
        ("Author-Year-Title (shannon-1948-mathematical)", "%a1-%Y-%t"),
    ]

    private var liveKey: String {
        let sample = Publication(entryType: "article", citeKey: "", fields: ["Title": "A Mathematical Theory of Communication", "Author": "Shannon, Claude", "Year": "1948"])
        return CitationFormatter.generateCiteKey(for: sample, existingKeys: [], format: citeKeyFormat, lowercase: citeKeyLowercase)
    }

    var body: some View {
        Form {
            Section("Automatic Generation") {
                Toggle("Auto-generate Cite Key when importing or creating items", isOn: $autoGenerateCiteKey)
                HStack {
                    TextField("Cite Key Format", text: $citeKeyFormat)
                        .font(.body.monospaced())
                    Menu("Presets") {
                        ForEach(presets, id: \.1) { preset in
                            Button(preset.0) { citeKeyFormat = preset.1 }
                        }
                    }
                    .fixedSize()
                }
                Toggle("Force lowercase Cite Keys", isOn: $citeKeyLowercase)
                Text("BibDesk tokens: %a1 (author surname), %Y (4-digit year), %y (2-digit year), %T5/%t (title), %u2/%n0 (unique)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Live Preview") {
                Label(liveKey, systemImage: "key.fill")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tint)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 7. TeX Preview

@MainActor
private struct TeXPreviewSettingsPane: View {
    @AppStorage("folio.texPreviewEnabled") private var texPreviewEnabled: Bool = true
    @AppStorage("texBinDirectory") private var texBinDirectory: String = "/Library/TeX/texbin"
    @AppStorage("texBibStyle") private var texBibStyle: String = "abbrv"

    private let bibStyles = ["abbrv", "plain", "alpha", "unsrt", "acm", "ieeetr", "apalike"]

    private var hasPDFLaTeX: Bool {
        FileManager.default.isExecutableFile(atPath: (texBinDirectory as NSString).appendingPathComponent("pdflatex"))
    }
    private var hasBibTeX: Bool {
        FileManager.default.isExecutableFile(atPath: (texBinDirectory as NSString).appendingPathComponent("bibtex"))
    }

    var body: some View {
        Form {
            Section("TeX Engine") {
                Toggle("Enable local TeX bibliography preview", isOn: $texPreviewEnabled)
                HStack {
                    TextField("TeX Bin Directory", text: $texBinDirectory)
                        .font(.body.monospaced())
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let url = panel.url {
                            texBinDirectory = url.path
                        }
                    }
                }
                HStack(spacing: 14) {
                    Label("pdflatex", systemImage: hasPDFLaTeX ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(hasPDFLaTeX ? .green : .red)
                    Label("bibtex", systemImage: hasBibTeX ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(hasBibTeX ? .green : .red)
                }
                .font(.caption.monospaced())
            }

            Section("Style") {
                Picker("Bibliography Style", selection: $texBibStyle) {
                    ForEach(bibStyles, id: \.self) { s in
                        Text(s).tag(s)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: texBinDirectory) { _, newVal in
            Task { await TeXPreviewService.shared.configure(texBinDirectory: newVal, bibliographyStyle: texBibStyle) }
        }
        .onChange(of: texBibStyle) { _, newVal in
            Task { await TeXPreviewService.shared.configure(texBinDirectory: texBinDirectory, bibliographyStyle: newVal) }
        }
    }
}

// MARK: - 8. Search & Verso

@MainActor
private struct SearchVersoSettingsPane: View {
    @AppStorage("folio.ftsMemoryProfile") private var ftsMemoryProfile: String = FTSMemoryProfile.balanced.rawValue
    @AppStorage("folio.preferredPDFAppPath") private var preferredPDFAppPath: String = ""

    private var detectedSkimURL: URL? {
        if !preferredPDFAppPath.isEmpty {
            return URL(fileURLWithPath: preferredPDFAppPath)
        }
        return SkimNotesReader.preferredSkimApplicationURL()
    }

    var body: some View {
        Form {
            Section("Full-Text Search Engine") {
                LabeledContent("Engine") {
                    HStack(spacing: 6) {
                        Circle().fill(.green).frame(width: 8, height: 8)
                        Text("Rust folio-core FTS5 (v\(FolioCoreBridge.coreVersion))")
                            .font(.callout.weight(.medium))
                    }
                }
                Picker("Memory Profile", selection: $ftsMemoryProfile) {
                    ForEach(FTSMemoryProfile.allCases) { p in
                        Text(p.rawValue).tag(p.rawValue)
                    }
                }
            }

            Section("Verso / Skim PDF Reader") {
                LabeledContent("Detected Reader") {
                    if let url = detectedSkimURL {
                        Label(url.lastPathComponent, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Text("System Default (Preview)")
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    TextField("Custom PDF App", text: $preferredPDFAppPath, prompt: Text("Auto-detect Verso / Skim"))
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = true
                        panel.canChooseDirectories = false
                        panel.directoryURL = URL(fileURLWithPath: "/Applications")
                        if panel.runModal() == .OK, let url = panel.url {
                            preferredPDFAppPath = url.path
                        }
                    }
                    if !preferredPDFAppPath.isEmpty {
                        Button("Reset") { preferredPDFAppPath = "" }
                    }
                }
                Text("Reads Verso & Skim extended-attribute annotations (net_sourceforge_skim-app_text_notes) automatically for full-text search and Inspector previews.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
