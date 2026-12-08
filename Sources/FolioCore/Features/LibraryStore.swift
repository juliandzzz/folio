import Foundation
import Observation

public enum LibraryColumn: String, CaseIterable, Sendable, Identifiable {
    case attachment
    case title
    case author
    case year
    case citeKey
    case pubType
    case journal
    case rating
    case relevance

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .attachment: return "Files"
        case .pubType: return "Type"
        case .citeKey: return "Cite Key"
        case .title: return "Title"
        case .author: return "Author"
        case .year: return "Year"
        case .journal: return "Venue"
        case .rating: return "Rating"
        case .relevance: return "Relevance"
        }
    }

    public var defaultWidth: CGFloat {
        switch self {
        case .attachment: return 28
        case .pubType: return 120
        case .citeKey: return 140
        case .title: return 340
        case .author: return 120
        case .year: return 58
        case .journal: return 180
        case .rating: return 74
        case .relevance: return 78
        }
    }

    public static let defaultVisible: [LibraryColumn] = [.attachment, .title, .author, .year, .citeKey]
}

public enum SearchScope: String, CaseIterable, Sendable, Identifiable {
    case allFields = "All Fields"
    case title = "Title"
    case author = "Author"
    case citeKey = "Cite Key"
    case skimNotes = "Skim Notes"

    public var id: String { rawValue }
}

public struct LibrarySort: Equatable, Sendable {
    public var column: LibraryColumn
    public var ascending: Bool

    public init(column: LibraryColumn = .year, ascending: Bool = false) {
        self.column = column
        self.ascending = ascending
    }
}

/// Single unidirectional `@Observable @MainActor` store for the publications browser.
/// Maintains O(1) `rowIndex(for:)` and cached sort keys; delegates full-text ranking to Rust FTS5.
@MainActor
@Observable
public final class LibraryStore {
    public private(set) var rows: [Publication] = []
    public private(set) var totalCount: Int = 0
    public private(set) var relevanceByID: [PublicationID: Double] = [:]
    public var selectedIDs: Set<PublicationID> = []
    public var sort: LibrarySort = LibrarySort()
    public private(set) var searchQuery: String = ""
    public private(set) var searchScope: SearchScope = .allFields
    public var hasQuery: Bool { !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var isSearching: Bool { searchTask != nil }
    public var sidebarSelection: SidebarSelection = .allPublications

    private var model = LibraryDocumentModel()
    private var byID: [PublicationID: Publication] = [:]
    private var rowIndexByID: [PublicationID: Int] = [:]
    private var ftsIndex: FolioFTSIndex?
    private var searchTask: Task<Void, Never>?
    private var indexing: Task<Void, Never>?
    private var baseDirectory: URL?

    public var onRowsDidChange: (() -> Void)?

    public init() {
        self.ftsIndex = try? FolioFTSIndex(path: nil)
    }

    public var selectedPublications: [Publication] {
        if let id = selectedIDs.first, selectedIDs.count == 1, let row = rowIndexByID[id] { return [rows[row]] }
        return selectedIDs.isEmpty ? [] : rows.filter { selectedIDs.contains($0.id) }
    }

    public func rowIndex(for id: PublicationID) -> Int? {
        rowIndexByID[id]
    }

    public func publication(for id: PublicationID) -> Publication? {
        byID[id]
    }

    public func apply(model: LibraryDocumentModel, baseDirectory: URL?) {
        self.model = model
        self.baseDirectory = baseDirectory
        self.totalCount = model.publications.count
        self.byID = Dictionary(uniqueKeysWithValues: model.publications.map { ($0.id, $0) })
        rebuildFTSIndexInBackground(for: model)
        recomputeRows()
        if hasQuery { setSearch(query: searchQuery) }
    }

    public func setSidebarSelection(_ selection: SidebarSelection) {
        guard selection != sidebarSelection else { return }
        sidebarSelection = selection
        recomputeRows()
    }

    public func setSort(_ newSort: LibrarySort) {
        guard newSort != sort else { return }
        sort = newSort
        recomputeRows()
    }

    public func refreshSort() {
        recomputeRows()
    }

    @discardableResult
    public func setSearch(query: String, scope: SearchScope? = nil) -> Task<Void, Never>? {
        searchQuery = query
        if let scope { searchScope = scope }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask?.cancel()
        if trimmed.isEmpty {
            searchTask = nil
            relevanceByID = [:]
            recomputeRows()
            return nil
        }
        let scopeSnapshot = searchScope
        let index = ftsIndex
        let pendingIndex = indexing
        let pubsSnapshot = model.publications
        let baseDir = baseDirectory
        searchTask = Task.detached(priority: .userInitiated) {
            var scores: [PublicationID: Double] = [:]
            if scopeSnapshot == .allFields, let index {
                await pendingIndex?.value
                guard !Task.isCancelled else { return }
                let hits = index.search(query: trimmed, limit: 1000)
                for hit in hits {
                    if let uuid = UUID(uuidString: hit.identifier) {
                        scores[PublicationID(rawValue: uuid)] = abs(hit.score) + 1.0
                    }
                }
            }
            if scores.isEmpty {
                for pub in pubsSnapshot {
                    guard !Task.isCancelled else { return }
                    let matched: Bool
                    switch scopeSnapshot {
                    case .allFields:
                        matched = pub.displayTitle.localizedCaseInsensitiveContains(trimmed)
                            || pub.authorSummary.localizedCaseInsensitiveContains(trimmed)
                            || pub.citeKey.localizedCaseInsensitiveContains(trimmed)
                            || pub.journalOrVenue.localizedCaseInsensitiveContains(trimmed)
                            || pub.abstractText.localizedCaseInsensitiveContains(trimmed)
                            || pub.year.contains(trimmed)
                    case .title:
                        matched = pub.displayTitle.localizedCaseInsensitiveContains(trimmed)
                    case .author:
                        matched = pub.authorSummary.localizedCaseInsensitiveContains(trimmed)
                    case .citeKey:
                        matched = pub.citeKey.localizedCaseInsensitiveContains(trimmed)
                    case .skimNotes:
                        let notes = pub.localFiles
                            .compactMap { $0.resolvedURL(relativeTo: baseDir) }
                            .compactMap { SkimNotesReader.readPlainTextNotes(at: $0) }
                            .joined(separator: "\n")
                        matched = notes.localizedCaseInsensitiveContains(trimmed)
                    }
                    if matched { scores[pub.id] = 1.0 }
                }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [scores] in
                guard !Task.isCancelled else { return }
                self.searchTask = nil
                self.relevanceByID = scores
                self.recomputeRows()
            }
        }
        onRowsDidChange?()
        return searchTask
    }

    public func recomputeRows() {
        let lookup = model.indexByCiteKey()
        let crossref: (String) -> Publication? = { key in lookup[key.lowercased()] }
        let groupFiltered: [Publication]
        switch sidebarSelection {
        case .allPublications:
            groupFiltered = model.publications
        case .staticGroup(let id):
            if let g = model.staticGroups.first(where: { $0.id == id }) {
                let keys = Set(g.citeKeys.map { $0.lowercased() })
                groupFiltered = model.publications.filter { keys.contains($0.citeKey.lowercased()) }
            } else {
                groupFiltered = []
            }
        case .smartGroup(let id):
            if let g = model.smartGroups.first(where: { $0.id == id }) {
                groupFiltered = model.publications.filter { g.matches($0, crossrefLookup: crossref) }
            } else {
                groupFiltered = []
            }
        case .category(let field, let value):
            groupFiltered = model.publications.filter { pub in
                switch field.lowercased() {
                case "keywords": return pub.keywords.contains { $0.caseInsensitiveCompare(value) == .orderedSame }
                case "year": return pub.year == value
                case "author": return pub.authors.contains { $0.displayName.caseInsensitiveCompare(value) == .orderedSame }
                case "journal": return pub.journalOrVenue.caseInsensitiveCompare(value) == .orderedSame
                default: return (pub.fieldValue(field, inherit: false) ?? "").caseInsensitiveCompare(value) == .orderedSame
                }
            }
        }

        let filtered = hasQuery ? groupFiltered.filter { relevanceByID[$0.id] != nil } : groupFiltered

        let sorted = sortPublications(filtered, by: sort, isSearching: hasQuery)
        self.rows = sorted
        var indexMap: [PublicationID: Int] = [:]
        indexMap.reserveCapacity(sorted.count)
        for (idx, pub) in sorted.enumerated() {
            indexMap[pub.id] = idx
        }
        self.rowIndexByID = indexMap
        selectedIDs = selectedIDs.filter { indexMap[$0] != nil }
        onRowsDidChange?()
    }

    private func sortPublications(_ items: [Publication], by sort: LibrarySort, isSearching: Bool) -> [Publication] {
        if isSearching && sort.column == .relevance {
            return items.sorted { a, b in
                let sa = relevanceByID[a.id] ?? 0
                let sb = relevanceByID[b.id] ?? 0
                return sort.ascending ? sa < sb : sa > sb
            }
        }
        // Schwartzian transform: extract sort keys once (O(n)) instead of O(n log n) in comparator.
        switch sort.column {
        case .year:
            let keyed = items.map { ($0, $0.yearNumber) }
            return keyed.sorted { sort.ascending ? $0.1 < $1.1 : $0.1 > $1.1 }.map(\.0)
        case .rating:
            let keyed = items.map { ($0, $0.rating) }
            return keyed.sorted { sort.ascending ? $0.1 < $1.1 : $0.1 > $1.1 }.map(\.0)
        case .attachment:
            let keyed = items.map { ($0, $0.attachments.count) }
            return keyed.sorted { sort.ascending ? $0.1 < $1.1 : $0.1 > $1.1 }.map(\.0)
        case .relevance:
            return items
        default:
            let settings = FolioSettingsSnapshot.current()
            let keyed: [(Publication, String)] = items.map { pub in
                let k: String
                switch sort.column {
                case .citeKey: k = pub.citeKey.lowercased()
                case .title: k = settings.sortableTitle(for: pub.displayTitle)
                case .author: k = pub.sortableAuthor
                case .journal: k = pub.journalOrVenue.lowercased()
                case .pubType: k = pub.entryType
                default: k = pub.citeKey.lowercased()
                }
                return (pub, k)
            }
            return keyed.sorted { sort.ascending ? $0.1 < $1.1 : $0.1 > $1.1 }.map(\.0)
        }
    }

    private func rebuildFTSIndexInBackground(for model: LibraryDocumentModel) {
        guard let index = ftsIndex else { return }
        let previous = indexing
        previous?.cancel()
        let docs: [(id: String, path: String, title: String, content: String)] = model.publications.map { pub in
            let content = [pub.citeKey, pub.authorSummary, pub.year, pub.journalOrVenue, pub.abstractText, pub.notesText, pub.keywords.joined(separator: " ")].joined(separator: " ")
            return (pub.id.uuidString, pub.localFiles.first?.relativePath ?? "", pub.displayTitle, content)
        }
        indexing = Task.detached(priority: .utility) {
            await previous?.value
            guard !Task.isCancelled else { return }
            _ = try? index.indexIncremental(documents: docs)
        }
    }
}
