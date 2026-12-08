import Foundation
import Testing
@testable import FolioCore

@Suite("FolioCore Roundtrip, Codecs, Services, FTS5, and Scale")
struct FolioCoreTests {

    @Test("BibTeX bulk parse and lossless roundtrip preserves @preamble, @string macros, comments, and fields")
    func bibTeXRoundtrip() throws {
        let sample = """
        % Top comment
        @preamble{"\\newcommand{\\noopsort}[1]{}"}
        @string{nips = {Advances in Neural Information Processing Systems}}

        @inproceedings{vaswani2017attention,
            author = {Vaswani, Ashish and Shazeer, Noam},
            title = {{Attention Is All You Need}},
            booktitle = {NeurIPS},
            year = {2017},
            doi = {10.48550/arXiv.1706.03762}
        }

        @article{knuth1984,
            author = {Knuth, Donald E.},
            title = {{Literate Programming}},
            journal = {The Computer Journal},
            year = {1984},
            keywords = {programming, tex}
        }
        """
        let model = try LibraryDocumentModel.parse(bibData: Data(sample.utf8))
        #expect(model.publications.count == 2)
        #expect(model.macros.count == 1)
        #expect(model.preambles.count == 1)
        #expect(model.publications[0].citeKey == "vaswani2017attention")
        #expect(model.publications[0].displayTitle == "Attention Is All You Need")

        let serialized = try model.serializeBibTeX()
        let reparsed = try LibraryDocumentModel.parse(bibData: serialized)
        #expect(reparsed.publications.count == 2)
        #expect(reparsed.macros.count == 1)
        #expect(reparsed.preambles.count == 1)
        #expect(reparsed.publications[0].fieldValue("doi") == "10.48550/arXiv.1706.03762")
        #expect(reparsed.publications[1].keywords == ["programming", "tex"])
    }

    @Test("BibDesk legacy @comment Static & Smart Groups parse cleanly and survive roundtrip")
    func legacyBibDeskGroupsCodec() throws {
        let bib = """
        @article{einstein1905,
            author = {Einstein, Albert},
            title = {Zur Elektrodynamik bewegter K{\\"o}rper},
            year = {1905}
        }

        @comment{BibDesk Static Groups{
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <array>
            <dict>
                <key>group name</key>
                <string>Classics</string>
                <key>keys</key>
                <string>einstein1905</string>
            </dict>
        </array>
        </plist>}}
        """
        let model = try LibraryDocumentModel.parse(bibData: Data(bib.utf8))
        #expect(model.staticGroups.count == 1)
        #expect(model.staticGroups[0].name == "Classics")
        #expect(model.staticGroups[0].citeKeys == ["einstein1905"])
        #expect(model.trailingComments.count == 1)

        let saved = try model.serializeBibTeX()
        let savedText = String(decoding: saved, as: UTF8.self)
        #expect(savedText.contains("BibDesk Static Groups"))
    }

    @Test("Crossref inheritance resolves booktitle from parent title")
    func crossrefInheritance() throws {
        let bib = """
        @inproceedings{child2025,
            author = {Doe, Jane},
            title = {Fast Parsing},
            crossref = {proc2025}
        }
        @proceedings{proc2025,
            title = {Proceedings of Systems Conf},
            year = {2025},
            publisher = {ACM}
        }
        """
        let model = try LibraryDocumentModel.parse(bibData: Data(bib.utf8))
        let map = model.indexByCiteKey()
        let child = try #require(map["child2025"])
        let lookup: (String) -> Publication? = { map[$0.lowercased()] }
        #expect(child.fieldValue("booktitle", inherit: true, crossrefLookup: lookup) == "Proceedings of Systems Conf")
        #expect(child.fieldValue("publisher", inherit: true, crossrefLookup: lookup) == "ACM")
        #expect(child.fieldValue("year", inherit: true, crossrefLookup: lookup) == "2025")
    }

    @Test("Legacy Bdsk-File-N base64 binary plist decodes cleanly into canonical File format")
    func bdskFileCodecLegacyDecode() throws {
        let plist: [String: Any] = [
            "relativePath": "Papers/2025/vaswani2017.pdf"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let b64 = data.base64EncodedString()
        let decoded = BdskFileCodec.decodeBdskFile(b64)
        #expect(decoded.kind == .localFile)
        #expect(decoded.relativePath == "Papers/2025/vaswani2017.pdf")
        #expect(BdskFileCodec.encodeFileField([decoded]) == ":Papers/2025/vaswani2017.pdf:pdf")
    }

    @Test("AutoFiler moves files safely and handles destination collisions")
    func autoFilerMovesAndDeduplicates() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("folio-autofile-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let src1 = tmp.appendingPathComponent("raw1.pdf")
        let src2 = tmp.appendingPathComponent("raw2.pdf")
        try Data("pdf1".utf8).write(to: src1)
        try Data("pdf2".utf8).write(to: src2)
        let papersDir = tmp.appendingPathComponent("Papers", isDirectory: true)
        let pub = Publication(entryType: "article", citeKey: "vaswani2017", fields: ["Title": "Attention", "Year": "2017"])

        let dest1 = try AutoFiler.fileAttachment(at: src1, for: pub, papersDirectory: papersDir, format: "%y/%k%e", move: true)
        let dest2 = try AutoFiler.fileAttachment(at: src2, for: pub, papersDirectory: papersDir, format: "%y/%k%e", move: true)
        #expect(dest1.lastPathComponent == "vaswani2017.pdf")
        #expect(dest2.lastPathComponent == "vaswani2017-2.pdf")
        #expect(fm.fileExists(atPath: dest1.path))
        #expect(fm.fileExists(atPath: dest2.path))
        #expect(!fm.fileExists(atPath: src1.path))
    }

    @Test("SkimNotesReader reads and writes macOS extended attribute notes compatible with Verso and Skim")
    func skimNotesXattrRoundtrip() throws {
        let fm = FileManager.default
        let tmpFile = fm.temporaryDirectory.appendingPathComponent("folio-skim-\(UUID().uuidString).pdf")
        try Data("%PDF-1.4".utf8).write(to: tmpFile)
        defer { try? fm.removeItem(at: tmpFile) }

        let ok = SkimNotesReader.writePlainTextNotes("Key lemma on page 4: convergence holds.", to: tmpFile)
        #expect(ok)
        let readBack = SkimNotesReader.readPlainTextNotes(at: tmpFile)
        #expect(readBack == "Key lemma on page 4: convergence holds.")
    }

    @Test("SidecarCodec persists and verifies SHA-256 bib file anchors")
    func sidecarRoundtrip() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("folio-sidecar-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let bibURL = tmp.appendingPathComponent("refs.bib")
        let bibData = Data("@article{k1, title={Hello}}".utf8)
        try bibData.write(to: bibURL)
        let hash = SidecarCodec.sha256Hex(of: bibData)
        let manifest = SidecarManifest(
            anchors: .init(bibFileName: "refs.bib", bibFileHash: hash, publicationCount: 1),
            groups: .init(staticGroups: [.init(name: "Favorites", citeKeys: ["k1"])], smartGroups: []),
            viewState: .init(sortColumnID: "year", sortAscending: false)
        )
        try SidecarCodec.save(manifest, for: bibURL)
        let loaded = try #require(SidecarCodec.load(for: bibURL))
        #expect(loaded.anchors.bibFileHash == hash)
        #expect(loaded.groups.staticGroups.first?.name == "Favorites")
    }

    @Test("Rust FTS5 incremental indexing and BM25 search")
    func fts5Search() throws {
        let fts = try FolioFTSIndex(path: nil)
        let stats = try fts.indexIncremental(documents: [
            (id: "id-1", path: "", title: "Attention Is All You Need", content: "Transformer neural sequence transduction"),
            (id: "id-2", path: "", title: "Literate Programming", content: "Knuth TeX documentation systems"),
        ])
        #expect(stats.added == 2)
        let hits = fts.search(query: "Transformer", limit: 10)
        #expect(hits.count == 1)
        #expect(hits[0].identifier == "id-1")
    }

    @Test("AcademicResolver identifier extraction & offline HTML/arXiv parsing")
    func academicResolverOffline() throws {
        #expect(AcademicResolver.extractDOI(from: "https://doi.org/10.1145/3292500.3330701.") == "10.1145/3292500.3330701")
        #expect(AcademicResolver.extractArXivID(from: "https://arxiv.org/abs/1706.03762v7") == "1706.03762v7")
        let html = """
        <html><head>
        <meta name="citation_title" content="Neural Scaling Laws">
        <meta name="citation_author" content="Kaplan, Jared">
        <meta name="citation_date" content="2020/01/23">
        </head></html>
        """
        let extracted = try FolioCoreBridge.extractHTMLMetadata(html)
        #expect(extracted.count == 1)
        #expect(extracted[0].fields["Title"] == "Neural Scaling Laws")
    }

    @Test("LibraryStore sorting, SmartGroup filtering, and CiteKey generation")
    @MainActor
    func libraryStoreAndSmartGroups() throws {
        let p1 = Publication(entryType: "article", citeKey: "a2020", fields: ["Title": "Old Paper", "Year": "2020", "Read": "1"])
        let p2 = Publication(entryType: "article", citeKey: "b2025", fields: ["Title": "New Paper", "Year": "2025"])
        let model = LibraryDocumentModel(generation: 1, publications: [p1, p2])

        let groupStore = GroupTreeStore()
        groupStore.rebuild(from: model)
        #expect(groupStore.sections.first?.items.first?.count == 2)

        let libStore = LibraryStore()
        libStore.apply(model: model, baseDirectory: nil)
        #expect(libStore.rows.count == 2)
        #expect(libStore.rows[0].citeKey == "b2025")

        let unreadID = try #require(model.smartGroups.first(where: { $0.name == "Unread" })?.id)
        libStore.setSidebarSelection(.smartGroup(unreadID))
        #expect(libStore.rows.count == 1)
        #expect(libStore.rows[0].citeKey == "b2025")

        let key = CitationFormatter.generateCiteKey(for: p2, existingKeys: ["b2025"])
        #expect(!key.isEmpty)
    }

    @Test("Filtering drops hidden selections before notifying observers and preserves visible drafts")
    @MainActor
    func filterSelection() async {
        let a = Publication(entryType: "article", citeKey: "one", fields: ["Title": "First", "Year": "2020"])
        let b = Publication(entryType: "article", citeKey: "two", fields: ["Title": "Second", "Year": "2021"])
        let store = LibraryStore()
        let inspector = InspectorStore()
        store.apply(model: LibraryDocumentModel(publications: [a, b]), baseDirectory: nil)
        store.selectedIDs = [a.id, b.id]
        store.onRowsDidChange = { inspector.updateSelection(store.selectedPublications) }
        store.setSidebarSelection(.category(field: "Year", value: "2020"))
        #expect(store.selectedIDs == [a.id])
        #expect(inspector.subject == .single(a))
        inspector.draftBibTeX = "draft"
        inspector.isDraftDirty = true
        store.setSidebarSelection(.allPublications)
        #expect(inspector.draftBibTeX == "draft")
        #expect(store.selectedIDs == [a.id])
        store.setSearch(query: "First", scope: .title)
        await store.setSearch(query: "Second", scope: .title)?.value
        #expect(store.rows == [b])
        #expect(store.selectedIDs.isEmpty)
        #expect(inspector.subject == .empty)
        store.setSearch(query: "")
        #expect(store.rows.count == 2)
        #expect(!store.isSearching)
        store.onRowsDidChange = nil
    }

    @Test("Editing a rating preserves formatted authors and a changed name never displays stale authors")
    @MainActor
    func inspectorMetadata() {
        let author = AuthorName(original: "Smith, Alex", first: "Alex", last: "Smith")
        let pub = Publication(entryType: "article", citeKey: "smith", fields: ["Author": "Smith, Alex"],
                              authorSummary: "Alex Smith", authors: [author])
        let store = InspectorStore()
        store.updateSelection([pub])
        store.toggleRead()
        guard case .single(let read) = store.subject else { Issue.record("Expected a publication"); return }
        #expect(read.isRead)
        #expect(read.authorSummary == "Alex Smith")
        #expect(AuthorDisplayFormat.compact.format([author, author], fallback: "") == "Smith et al.")
        store.updateField("Author", value: "Jones, Sam")
        guard case .single(let edited) = store.subject else { Issue.record("Expected an edited publication"); return }
        #expect(AuthorDisplayFormat.compact.format(edited.authors, fallback: edited.authorSummary) == "Jones, Sam")
        store.draftBibTeX = "draft"
        store.isDraftDirty = true
        store.revertDraft()
        #expect(!store.isDraftDirty && store.draftBibTeX.contains("Jones"))
    }

    @Test("Scale verification: 5,000-entry bulk parse, sort, and serialize completes cleanly")
    @MainActor
    func scaleFiveThousandEntries() throws {
        var lines: [String] = []
        lines.reserveCapacity(5000)
        for i in 0..<5000 {
            lines.append("@article{key\(i), author={Author, Test \(i)}, title={{Scalable Reference Management \(i)}}, year={\(2000 + (i % 27))}, journal={J. Systems}}")
        }
        let bibData = Data(lines.joined(separator: "\n").utf8)
        let t0 = ContinuousClock.now
        let model = try LibraryDocumentModel.parse(bibData: bibData)
        let parseElapsed = ContinuousClock.now - t0
        #expect(model.publications.count == 5000)

        let t1 = ContinuousClock.now
        let store = LibraryStore()
        store.apply(model: model, baseDirectory: nil)
        store.setSort(LibrarySort(column: .title, ascending: true))
        let sortElapsed = ContinuousClock.now - t1
        #expect(store.rows.count == 5000)

        let t2 = ContinuousClock.now
        let out = try model.serializeBibTeX()
        let saveElapsed = ContinuousClock.now - t2
        #expect(out.count > 400_000)
        _ = (parseElapsed, sortElapsed, saveElapsed)
    }

    @Test("Settings snapshot: author formatting, ignored sort articles, citations, cite key format, and AutoFile lowercase")
    func settingsFormattingAndSortBehavior() throws {
        let author = AuthorName(original: "Vaswani, Ashish", first: "Ashish", von: "", last: "Vaswani")
        #expect(AuthorDisplayFormat.firstLast.format([author], fallback: "") == "Ashish Vaswani")
        #expect(AuthorDisplayFormat.lastFirst.format([author], fallback: "") == "Vaswani, Ashish")
        #expect(AuthorDisplayFormat.abbreviatedFirst.format([author], fallback: "") == "A. Vaswani")
        #expect(AuthorDisplayFormat.lastAbbreviated.format([author], fallback: "") == "Vaswani, A.")

        var snap = FolioSettingsSnapshot.current()
        snap.ignoredSortTerms = "The, A, An"
        #expect(snap.sortableTitle(for: "The Art of Computer Programming") == "art of computer programming")
        #expect(snap.sortableTitle(for: "A Brief History of Time") == "brief history of time")
        #expect(snap.sortableTitle(for: "An Introduction to Algorithms") == "introduction to algorithms")
        #expect(snap.sortableTitle(for: "Thesis on Systems") == "thesis on systems")

        let p1 = Publication(entryType: "article", citeKey: "vaswani2017", fields: ["Title": "Attention Is All You Need", "Year": "2017"], authors: [author])
        let p2 = Publication(entryType: "article", citeKey: "devlin2019", fields: ["Title": "BERT", "Year": "2019"])

        snap.citeCommand = "\\citep"
        snap.citeBracketStyle = .brackets
        snap.separateMultipleCites = true
        snap.prependTilde = true
        #expect(CitationFormatter.format([p1, p2], style: .latex, settings: snap) == "~\\citep[vaswani2017] ~\\citep[devlin2019]")

        snap.separateMultipleCites = false
        snap.prependTilde = false
        snap.citeBracketStyle = .braces
        #expect(CitationFormatter.format([p1, p2], style: .latex, settings: snap) == "\\citep{vaswani2017, devlin2019}")

        let customKey = CitationFormatter.generateCiteKey(for: p1, existingKeys: [], format: "%a_%Y_%t", lowercase: false)
        #expect(customKey == "Vaswani_2017_Attention")

        // Real BibDesk format parity: %a1:%Y%u2 and %a1/%T5%n0%e
        let bdKey1 = CitationFormatter.generateCiteKey(for: p1, existingKeys: [], format: "%a1:%Y%u2", lowercase: false)
        #expect(bdKey1 == "Vaswani:2017aa")
        let bdKey2 = CitationFormatter.generateCiteKey(for: p1, existingKeys: ["Vaswani:2017aa"], format: "%a1:%Y%u2", lowercase: false)
        #expect(bdKey2 == "Vaswani:2017ab")
        let twoDigitKey = CitationFormatter.generateCiteKey(for: p1, existingKeys: [], format: "%a1%y", lowercase: true)
        #expect(twoDigitKey == "vaswani17")

        let bdPath1 = AutoFiler.proposedRelativePath(for: p1, sourceExtension: "pdf", format: "%a1/%T5%n0%e", lowercase: false)
        #expect(bdPath1 == "Vaswani/Attention Is All You Need.pdf")
        let bdPath2 = AutoFiler.proposedRelativePath(for: p1, sourceExtension: "pdf", format: "%a1/%T5%n0%e", lowercase: false, isOccupied: { $0 == "Vaswani/Attention Is All You Need.pdf" })
        #expect(bdPath2 == "Vaswani/Attention Is All You Need1.pdf")

        let lowerPath = AutoFiler.proposedRelativePath(for: p1, sourceExtension: "PDF", format: "%Y/%a_%k%e", lowercase: true)
        #expect(lowerPath == "2017/vaswani_vaswani2017.pdf")
    }

    @Test("Canonical File field roundtrip handles escaping (; and :), multi-file, legacy migration, and consolidation")
    func canonicalFileFieldCodecAndConsolidation() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("folio-att-\(UUID().uuidString)", isDirectory: true)
        let papersDir = tmpDir.appendingPathComponent("Papers/Rubin", isDirectory: true)
        try FileManager.default.createDirectory(at: papersDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let trickyPDF = papersDir.appendingPathComponent("Fast &amp; Safe: IO.pdf")
        try Data("%PDF-1.4".utf8).write(to: trickyPDF)

        // Canonical File encoding escapes ; and : cleanly and roundtrips losslessly
        let att = BdskFileCodec.makeLocalAttachment(fileURL: trickyPDF, relativeTo: tmpDir)
        let encoded = try #require(BdskFileCodec.encodeFileField([att]))
        #expect(encoded == ":Papers/Rubin/Fast &amp\\; Safe\\: IO.pdf:pdf")
        #expect(BdskFileCodec.parseFileField(encoded) == ["Papers/Rubin/Fast &amp; Safe: IO.pdf"])

        // Multi-file roundtrip + single-source-of-truth injection (no Bdsk-File-N or Local-Url bloat)
        let second = LinkedAttachment(kind: .localFile, relativePath: "Papers/Rubin/Slides.pdf")
        let remote = LinkedAttachment(kind: .remoteURL, remoteURL: URL(string: "https://example.org/paper"))
        var paper = Publication(entryType: "article", citeKey: "demo", fields: [:], attachments: [remote])
        #expect(paper.pdfLink(relativeTo: tmpDir) == .none)
        paper.attachments.append(second)
        #expect(paper.pdfLink(relativeTo: tmpDir) == .missing(second))
        paper.attachments.append(att)
        #expect(paper.pdfLink(relativeTo: tmpDir) == .available(att, trickyPDF))

        let fieldsOut = BdskFileCodec.injectAttachments([att, second, remote], into: ["Title": "Test"])
        #expect(fieldsOut["File"] == ":Papers/Rubin/Fast &amp\\; Safe\\: IO.pdf:pdf;:Papers/Rubin/Slides.pdf:pdf")
        #expect(fieldsOut["Bdsk-File-1"] == nil)
        #expect(fieldsOut["Local-Url"] == nil)
        #expect(fieldsOut["Bdsk-Url-1"] == "https://example.org/paper")

        let (reExtracted, remaining) = BdskFileCodec.extractAttachments(from: fieldsOut)
        #expect(remaining["File"] == nil)
        #expect(reExtracted.filter { $0.kind == .localFile }.map(\.relativePath) == ["Papers/Rubin/Fast &amp; Safe: IO.pdf", "Papers/Rubin/Slides.pdf"])
        #expect(reExtracted.first?.resolvedURL(relativeTo: tmpDir)?.standardizedFileURL == trickyPDF.standardizedFileURL)

        // Legacy Local-Url migrates cleanly into canonical File when File is absent
        let (migrated, migRem) = BdskFileCodec.extractAttachments(from: ["Local-Url": "Papers/Rubin/Fast &amp; Safe: IO.pdf"])
        #expect(migRem["Local-Url"] == nil)
        let migOut = BdskFileCodec.injectAttachments(migrated, into: migRem)
        #expect(migOut["File"] == ":Papers/Rubin/Fast &amp\\; Safe\\: IO.pdf:pdf")
        #expect(migOut["Local-Url"] == nil)

        // Consolidation normalizes absolute paths and removes duplicates
        let absAtt = LinkedAttachment(kind: .localFile, relativePath: trickyPDF.path)
        let dupAtt = LinkedAttachment(kind: .localFile, relativePath: "Papers/Rubin/Fast &amp; Safe: IO.pdf")
        var model = LibraryDocumentModel(publications: [Publication(entryType: "article", citeKey: "Rubin:2024aa", fields: [:], attachments: [absAtt, dupAtt])])
        let report = model.consolidateAttachments(baseDirectory: tmpDir)
        #expect(report.normalizedCount == 1)
        #expect(report.deduplicatedCount == 1)
        #expect(report.missingCount == 0)
        #expect(model.publications[0].attachments.count == 1)
        #expect(model.publications[0].attachments[0].relativePath == "Papers/Rubin/Fast &amp; Safe: IO.pdf")
    }
}
