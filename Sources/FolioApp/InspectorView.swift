import Cocoa
import PDFKit
import SwiftUI
import FolioCore

public enum InspectorTab: String, CaseIterable, Identifiable {
    case overview = "Info"
    case pdf = "PDF"
    case source = "BibTeX"
    case tex = "TeX"

    public var id: String { rawValue }
}

@MainActor
public struct InspectorView: View {
    @Bindable public var store: InspectorStore
    public weak var document: FolioDocument?

    @Bindable var navigation: InspectorNavigation
    @FocusState private var focusedField: String?
    @State private var feedbackTask: Task<Void, Never>?
    @State private var metadataExpanded = true
    @State private var copiedBadge: String? = nil
    @State private var pdfScale: CGFloat = 1.0
    @State private var pdfAutoScales = true
    @State private var texPDFData: Data? = nil
    @State private var texError: String? = nil
    @State private var isRenderingTeX = false

    init(store: InspectorStore, document: FolioDocument, navigation: InspectorNavigation) {
        self.navigation = navigation
        self.store = store
        self.document = document
    }

    public var body: some View {
        VStack(spacing: 0) {
            if case .single = store.subject {
                Picker("Inspector", selection: $navigation.tab) {
                    ForEach(InspectorTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider()
            }

            switch store.subject {
            case .empty:
                ContentUnavailableView("No Selection", systemImage: "books.vertical", description: Text("Select a publication to inspect metadata, PDF, or BibTeX."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .multiple(let pubs):
                multiSelectionView(pubs)
            case .single(let pub):
                singleSelectionBody(pub).id(pub.id)
            }
        }
        .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func singleSelectionBody(_ pub: Publication) -> some View {
        switch navigation.tab {
        case .overview:
            overviewTab(pub)
        case .pdf:
            pdfTab(pub)
        case .source:
            sourceTab()
        case .tex:
            texPreviewTab(pub)
        }
    }

    private func overviewTab(_ pub: Publication) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    summaryField("Title", display: pub.displayTitle, in: pub)
                        .font(.title3.weight(.semibold))
                    summaryField("Author", display: pub.authorSummary, in: pub)
                        .foregroundStyle(.secondary)
                    HStack {
                        TextField("Cite Key", text: Binding(get: { pub.citeKey }, set: store.updateCiteKey))
                            .font(.body.monospaced())
                            .textFieldStyle(.plain)
                            .help("Edit Cite Key")
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(pub.citeKey, forType: .string)
                            showCopied("key")
                        } label: {
                            Label("Copy Cite Key", systemImage: copiedBadge == "key" ? "checkmark" : "doc.on.doc")
                                .labelStyle(.iconOnly)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.borderless)
                        .help("Copy Cite Key")
                    }
                }
                citationButton([pub])
                HStack {
                    RatingControl(rating: pub.rating) { value in
                        store.updateField("Rating", value: value == 0 ? "" : String(value))
                    }
                    .fixedSize()
                    Spacer()
                    Button { store.toggleRead() } label: {
                        Label(pub.isRead ? "Read" : "Unread", systemImage: pub.isRead ? "checkmark.circle.fill" : "circle")
                    }
                    .buttonStyle(.borderless)
                    .help(pub.isRead ? "Mark as Unread" : "Mark as Read")
                    .accessibilityLabel(pub.isRead ? "Mark as Unread" : "Mark as Read")
                }
                Divider()
                attachmentsSection(pub)
                Divider()
                if !pub.abstractText.isEmpty {
                    DisclosureGroup("Abstract") {
                        Text(pub.abstractText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    }
                    Divider()
                }
                DisclosureGroup("Metadata", isExpanded: $metadataExpanded) {
                    metadataFields(pub).padding(.top, 8)
                }
            }
            .padding(16)
        }
    }

    private func summaryField(_ name: String, display: String, in pub: Publication) -> some View {
        let raw = fieldBinding(name, in: pub)
        return TextField(name, text: Binding(
            get: { focusedField == name ? raw.wrappedValue : display },
            set: { raw.wrappedValue = $0 }
        ), axis: .vertical)
        .textFieldStyle(.plain)
        .focused($focusedField, equals: name)
        .fixedSize(horizontal: false, vertical: true)
        .help("Edit \(name)")
    }

    private func metadataFields(_ pub: Publication) -> some View {
        let venue = pub.fieldValue("Booktitle", inherit: false) != nil ? "Booktitle" : "Journal"
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Type").foregroundStyle(.secondary)
                TextField("Type", text: Binding(get: { pub.entryType }, set: store.updateEntryType))
            }
            ForEach(["Year", venue, "DOI", "Keywords"], id: \.self) { name in
                let label = name == venue ? "Venue" : name
                GridRow(alignment: .firstTextBaseline) {
                    Text(label).foregroundStyle(.secondary)
                    TextField(label, text: fieldBinding(name, in: pub), prompt: Text("Add \(label)"), axis: .vertical)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textFieldStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func attachmentsSection(_ pub: Publication) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Attachments", systemImage: "paperclip")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Attach PDF…") { document?.choosePDF(for: pub.id) }
                    .controlSize(.small)
            }
            if pub.attachments.isEmpty {
                Text("No local PDFs or URLs attached.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(pub.attachments) { att in
                    attachmentRow(att, in: pub)
                }
            }
            if let firstPDF = pub.pdfLink(relativeTo: document?.baseDirectoryURL).url,
               let skimNotes = SkimNotesReader.readPlainTextNotes(at: firstPDF) {
                DisclosureGroup("Verso / Skim Notes") {
                    Text(skimNotes)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 4)
            }
        }
    }

    private var readerTitle: String {
        let reader = SkimNotesReader.preferredPDFReaderName(customPath: FolioSettingsSnapshot.current().preferredPDFAppPath)
        return reader == "PDF" ? "Open PDF" : "Open in \(reader)"
    }

    private func attachmentRow(_ link: LinkedAttachment, in pub: Publication) -> some View {
        let url = link.resolvedURL(relativeTo: document?.baseDirectoryURL)
        let local = link.kind == .localFile
        let available = url.map { !local || FileManager.default.fileExists(atPath: $0.path) } ?? false
        let pdf = local && (link.displayName as NSString).pathExtension.lowercased() == "pdf"
        return HStack(spacing: 8) {
            Image(systemName: available ? (local ? "doc" : "link") : "exclamationmark.triangle.fill")
                .foregroundStyle(available ? Color.secondary : .orange)
            VStack(alignment: .leading, spacing: 3) {
                if available, let url {
                    Button(link.displayName) {
                        if pdf { document?.openInSkim(url) } else { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(.link)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(local ? url.path : url.absoluteString)
                    if pdf && SkimNotesReader.hasSkimNotes(at: url) {
                        Text("Has Verso / Skim notes").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text(link.displayName).lineLimit(1).truncationMode(.middle)
                    Text("File not found").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if !available && pdf {
                Button("Locate…") { document?.choosePDF(for: pub.id, replacing: link) }.controlSize(.small)
            }
            Menu {
                if available, let url, local {
                    if pdf { Button(readerTitle) { document?.openInSkim(url) } }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button("AutoFile") { document?.runAutoFile(pub.id, attachmentID: link.id) }
                }
                if pdf {
                    Button("Replace PDF…") { document?.choosePDF(for: pub.id, replacing: link) }
                }
                Button("Remove Link", role: .destructive) { document?.removeAttachment(id: link.id, from: pub.id) }
            } label: {
                Label("Actions for \(link.displayName)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 24, height: 24)
        }
    }

    @ViewBuilder
    private func pdfTab(_ pub: Publication) -> some View {
        switch pub.pdfLink(relativeTo: document?.baseDirectoryURL) {
        case .available(_, let pdfURL):
            ZStack(alignment: .bottom) {
                FolioPDFKitView(url: pdfURL, scaleFactor: $pdfScale, autoScales: $pdfAutoScales)
                    .id(pdfURL)

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 10) {
                        Button {
                            pdfAutoScales = false
                            pdfScale = max(0.25, pdfScale - 0.15)
                        } label: {
                            Label("Zoom Out", systemImage: "minus.magnifyingglass").labelStyle(.iconOnly).frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)

                        Button {
                            pdfAutoScales = true
                        } label: {
                            Label("Auto Fit", systemImage: "arrow.up.left.and.arrow.down.right").labelStyle(.iconOnly).frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .help("Auto Fit")

                        Button {
                            pdfAutoScales = false
                            pdfScale = min(4.0, pdfScale + 0.15)
                        } label: {
                            Label("Zoom In", systemImage: "plus.magnifyingglass").labelStyle(.iconOnly).frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)

                        Divider().frame(height: 14)

                        Button {
                            document?.openInSkim(pdfURL)
                        } label: {
                            Label(readerTitle, systemImage: "arrow.up.forward.app")
                                .font(.callout)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                }
                .padding(.bottom, 12)
            }
        case .missing(let link):
            ContentUnavailableView {
                Label("PDF Not Found", systemImage: "exclamationmark.triangle")
            } description: {
                Text("“\(link.displayName)” may have been moved or renamed.")
            } actions: {
                Button("Locate PDF…") { document?.choosePDF(for: pub.id, replacing: link) }
                    .buttonStyle(.borderedProminent)
                Button("Remove Link") { document?.removeAttachment(id: link.id, from: pub.id) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .none:
            ContentUnavailableView {
                Label("No PDF Attached", systemImage: "doc.richtext")
            } description: {
                Text("Attach a PDF to preview it inline.")
            } actions: {
                Button("Attach PDF…") { document?.choosePDF(for: pub.id) }
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func sourceTab() -> some View {
        VStack(spacing: 0) {
            BibTeXSourceEditor(text: $store.draftBibTeX) {
                store.isDraftDirty = true
            }
            if let err = store.draftError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Revert") { store.revertDraft() }
                    .disabled(!store.isDraftDirty)
                Spacer()
                Button("Apply Changes") { store.commitBibTeXDraft() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!store.isDraftDirty)
            }
            .padding(10)
        }
    }

    private func texPreviewTab(_ pub: Publication) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("pdflatex + bibtex Preview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    renderTeX([pub])
                } label: {
                    Label("Render", systemImage: "play.fill")
                }
                .controlSize(.small)
                .disabled(isRenderingTeX)
            }
            .padding(10)
            Divider()
            if isRenderingTeX {
                ProgressView("Compiling TeX…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let data = texPDFData {
                FolioPDFDataView(data: data)
            } else if let err = texError {
                ScrollView {
                    Text(err)
                        .font(.caption.monospaced())
                        .foregroundStyle(.red)
                        .padding(12)
                }
            } else {
                ContentUnavailableView("TeX Preview", systemImage: "function", description: Text("Click Render to compile with local pdflatex."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func multiSelectionView(_ pubs: [Publication]) -> some View {
        VStack(spacing: 14) {
            Text("\(pubs.count) Publications Selected")
                .font(.headline)
                .contentTransition(.numericText())
            citationButton(pubs).padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func citationButton(_ publications: [Publication]) -> some View {
        Menu {
            ForEach(CitationStyle.allCases) { style in
                Button(style.rawValue) {
                    document?.copyCitation(publications, as: style)
                    showCopied("citation")
                }
            }
        } label: {
            let copied = copiedBadge == "citation"
            Label(copied ? "Copied" : "Copy Citation", systemImage: copied ? "checkmark" : "quote.opening")
                .frame(maxWidth: .infinity)
        } primaryAction: {
            document?.copyCitation(publications)
            showCopied("citation")
        }
        .help("Copy as \(FolioSettingsSnapshot.current().defaultCitationStyle.rawValue)")
    }

    private func showCopied(_ badge: String) {
        feedbackTask?.cancel()
        withAnimation(FolioMotion.snappy) { copiedBadge = badge }
        feedbackTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(FolioMotion.snappy) { copiedBadge = nil }
        }
    }

    private func fieldBinding(_ name: String, in pub: Publication) -> Binding<String> {
        Binding(
            get: { pub.fieldValue(name, inherit: false) ?? "" },
            set: { store.updateField(name, value: $0) }
        )
    }

    private func renderTeX(_ pubs: [Publication]) {
        isRenderingTeX = true
        texError = nil
        Task {
            do {
                let res = try await TeXPreviewService.shared.renderPreview(for: pubs)
                texPDFData = res.pdfData
            } catch {
                texError = error.localizedDescription
            }
            isRenderingTeX = false
        }
    }
}

private struct RatingControl: NSViewRepresentable {
    let rating: Int
    let update: (Int) -> Void

    final class Coordinator: NSObject {
        let update: (Int) -> Void
        init(_ update: @escaping (Int) -> Void) { self.update = update }
        @MainActor @objc func changed(_ sender: NSLevelIndicator) { update(sender.integerValue) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(update) }

    func makeNSView(context: Context) -> NSLevelIndicator {
        let control = NSLevelIndicator()
        control.levelIndicatorStyle = .rating
        control.minValue = 0
        control.maxValue = 5
        control.isEditable = true
        control.setAccessibilityLabel("Rating")
        control.target = context.coordinator
        control.action = #selector(Coordinator.changed(_:))
        return control
    }

    func updateNSView(_ control: NSLevelIndicator, context: Context) {
        control.integerValue = rating
        control.setAccessibilityValueDescription("\(rating) of 5")
    }
}

@MainActor
@Observable
final class InspectorNavigation {
    var tab: InspectorTab = .overview
}

private struct FolioPDFKitView: NSViewRepresentable {
    let url: URL
    @Binding var scaleFactor: CGFloat
    @Binding var autoScales: Bool

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = autoScales
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .textBackgroundColor
        loadDocument(url, into: view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        view.autoScales = autoScales
        if !autoScales && abs(view.scaleFactor - scaleFactor) > 0.01 {
            view.scaleFactor = scaleFactor
        }
    }

    private func loadDocument(_ url: URL, into view: PDFView) {
        Task.detached(priority: .userInitiated) {
            let doc = PDFDocument(url: url)
            await MainActor.run {
                view.document = doc
            }
        }
    }
}

private struct FolioPDFDataView: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.document = PDFDocument(data: data)
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) {
        v.document = PDFDocument(data: data)
    }
}
