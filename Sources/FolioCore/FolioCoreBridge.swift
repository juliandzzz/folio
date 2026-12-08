import Foundation
import CFolioCore

public enum FolioCoreError: Error, LocalizedError, Sendable {
    case parseFailed(format: String)
    case formatFailed(String)
    case ftsOpenFailed(String)
    case ftsOperationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .parseFailed(let format): return "Failed to parse \(format) input."
        case .formatFailed(let msg): return "Failed to format BibTeX: \(msg)"
        case .ftsOpenFailed(let msg): return "Failed to open FTS5 index: \(msg)"
        case .ftsOperationFailed(let msg): return "FTS5 operation failed: \(msg)"
        }
    }
}

public struct ParsedAuthorPayload: Sendable, Hashable, Codable {
    public let original: String
    public let first: String
    public let von: String
    public let last: String
    public let jr: String
    public let displayName: String
    public let sortableName: String
}

public struct ParsedEntryPayload: Sendable, Hashable {
    public let entryType: String
    public let citeKey: String
    public let displayTitle: String
    public let authorSummary: String
    public let sortableAuthor: String
    public let fields: [String: String]
    public let authors: [ParsedAuthorPayload]
}

public struct ParsedDocumentPayload: Sendable {
    public let entries: [ParsedEntryPayload]
    public let macros: [(String, String)]
    public let documentInfo: [String: String]
    public let comments: [String]
    public let preambles: [String]
}

public struct FTSHit: Sendable, Hashable, Decodable {
    public let identifier: String
    public let path: String
    public let title: String
    public let snippet: String
    public let score: Double
}

public struct FTSIncrementalStats: Sendable, Hashable {
    public let added: UInt32
    public let updated: UInt32
    public let deleted: UInt32
    public let unchanged: UInt32
}

public enum LiteratureFormat: String, Sendable, CaseIterable {
    case bibtex
    case ris
    case refer
    case medline
    case pubmedXML
}

/// Single FFI boundary to the Rust `folio_core` static library.
/// All borrowed `CBibSlice` pointers are decoded strictly within handle lifetime.
public enum FolioCoreBridge {
    public static var coreVersion: String {
        guard let ptr = bib_core_version() else { return "unknown" }
        return String(cString: ptr)
    }

    public static func texToUnicode(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        guard let ptr = input.withCString({ bib_tex_to_unicode($0) }) else { return input }
        defer { bib_string_free(ptr) }
        return String(cString: ptr)
    }

    public static func unicodeToTex(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        guard let ptr = input.withCString({ bib_unicode_to_tex($0) }) else { return input }
        defer { bib_string_free(ptr) }
        return String(cString: ptr)
    }

    public static func parseDocument(_ input: String, format: LiteratureFormat = .bibtex) throws -> ParsedDocumentPayload {
        if format == .pubmedXML {
            return try parsePubMedXML(input)
        }
        let handle: OpaquePointer? = input.withCString { cstr in
            switch format {
            case .bibtex: return bib_parse_string_handle(cstr)
            case .ris: return bib_parse_ris_handle(cstr)
            case .refer: return bib_parse_refer_handle(cstr)
            case .medline: return bib_parse_medline_handle(cstr)
            case .pubmedXML: return nil
            }
        }
        guard let handle else {
            throw FolioCoreError.parseFailed(format: format.rawValue)
        }
        defer { bib_parse_handle_free(handle) }
        return extractPayload(from: handle)
    }

    public static func parsePubMedXML(_ xml: String) throws -> ParsedDocumentPayload {
        guard let ptr = xml.withCString({ bib_parse_pubmed_xml($0) }) else {
            throw FolioCoreError.parseFailed(format: "pubmedXML")
        }
        defer { bib_string_free(ptr) }
        return try decodeJSONEntries(String(cString: ptr))
    }

    public static func extractHTMLMetadata(_ html: String) throws -> [ParsedEntryPayload] {
        guard let ptr = html.withCString({ bib_scrape_html($0) }) else {
            return []
        }
        defer { bib_string_free(ptr) }
        return try decodeJSONEntries(String(cString: ptr)).entries
    }

    public static func formatEntry(entryType: String, citeKey: String, fields: [String: String]) throws -> String {
        let jsonData = try JSONEncoder().encode(fields)
        guard let jsonString = String(data: jsonData, encoding: .utf8) else {
            throw FolioCoreError.formatFailed("UTF-8 encoding failed")
        }
        let formattedPtr: UnsafeMutablePointer<CChar>? = entryType.withCString { typePtr in
            citeKey.withCString { keyPtr in
                jsonString.withCString { fieldsPtr in
                    bib_format_entry(typePtr, keyPtr, fieldsPtr)
                }
            }
        }
        guard let formattedPtr else {
            throw FolioCoreError.formatFailed("Rust formatter rejected entry \(citeKey)")
        }
        defer { bib_string_free(formattedPtr) }
        return String(cString: formattedPtr)
    }

    public struct DocumentFormatRequest: Encodable, Sendable {
        public struct Entry: Encodable, Sendable {
            public let entry_type: String
            public let cite_key: String
            public let fields: [String: String]
        }
        public let header_comments: [String]
        public let preambles: [String]
        public let macros: [[String]]
        public let entries: [Entry]
        public let trailing_comments: [String]
    }

    public static func formatDocument(_ request: DocumentFormatRequest) throws -> String {
        let data = try JSONEncoder().encode(request)
        guard let json = String(data: data, encoding: .utf8) else {
            throw FolioCoreError.formatFailed("UTF-8 encoding failed")
        }
        guard let ptr = json.withCString({ bib_format_document_json($0) }) else {
            throw FolioCoreError.formatFailed("Rust bulk document formatter returned null")
        }
        defer { bib_string_free(ptr) }
        return String(cString: ptr)
    }

    // MARK: - Handle Decoding (Borrowed CBibSlice -> Owned Swift Strings)

    private static func decodeSlice(_ slice: CBibSlice) -> String {
        guard slice.len > 0, let ptr = slice.ptr else { return "" }
        return String(decoding: UnsafeBufferPointer(start: ptr, count: Int(slice.len)), as: UTF8.self)
    }

    private static func extractPayload(from handle: OpaquePointer) -> ParsedDocumentPayload {
        let count = bib_parse_handle_item_count(handle)
        var entries: [ParsedEntryPayload] = []
        entries.reserveCapacity(Int(count))

        var rawItem = CBibItem()
        for idx in 0..<count {
            guard bib_parse_handle_get_item(handle, idx, &rawItem) else { continue }
            var fields: [String: String] = [:]
            fields.reserveCapacity(Int(rawItem.field_count))
            if let fieldPtr = rawItem.fields {
                for fIdx in 0..<Int(rawItem.field_count) {
                    let f = fieldPtr[fIdx]
                    fields[decodeSlice(f.key)] = decodeSlice(f.value)
                }
            }
            var authors: [ParsedAuthorPayload] = []
            authors.reserveCapacity(Int(rawItem.author_count))
            if let authorPtr = rawItem.authors {
                for aIdx in 0..<Int(rawItem.author_count) {
                    let a = authorPtr[aIdx]
                    authors.append(ParsedAuthorPayload(
                        original: decodeSlice(a.original),
                        first: decodeSlice(a.first),
                        von: decodeSlice(a.von),
                        last: decodeSlice(a.last),
                        jr: decodeSlice(a.jr),
                        displayName: decodeSlice(a.display_name),
                        sortableName: decodeSlice(a.sortable_name)
                    ))
                }
            }
            entries.append(ParsedEntryPayload(
                entryType: decodeSlice(rawItem.entry_type),
                citeKey: decodeSlice(rawItem.cite_key),
                displayTitle: decodeSlice(rawItem.display_title),
                authorSummary: decodeSlice(rawItem.author_summary),
                sortableAuthor: decodeSlice(rawItem.sortable_author),
                fields: fields,
                authors: authors
            ))
        }

        var macros: [(String, String)] = []
        var macroPtr: UnsafePointer<CBibField>?
        let macroCount = bib_parse_handle_get_macros(handle, &macroPtr)
        if let macroPtr {
            macros.reserveCapacity(Int(macroCount))
            for i in 0..<Int(macroCount) {
                macros.append((decodeSlice(macroPtr[i].key), decodeSlice(macroPtr[i].value)))
            }
        }

        var docInfo: [String: String] = [:]
        var infoPtr: UnsafePointer<CBibField>?
        let infoCount = bib_parse_handle_get_doc_info(handle, &infoPtr)
        if let infoPtr {
            for i in 0..<Int(infoCount) {
                docInfo[decodeSlice(infoPtr[i].key)] = decodeSlice(infoPtr[i].value)
            }
        }

        var comments: [String] = []
        var commentPtr: UnsafePointer<CBibSlice>?
        let commentCount = bib_parse_handle_get_comments(handle, &commentPtr)
        if let commentPtr {
            comments.reserveCapacity(Int(commentCount))
            for i in 0..<Int(commentCount) {
                comments.append(decodeSlice(commentPtr[i]))
            }
        }

        var preambles: [String] = []
        var preamblePtr: UnsafePointer<CBibSlice>?
        let preambleCount = bib_parse_handle_get_preambles(handle, &preamblePtr)
        if let preamblePtr {
            preambles.reserveCapacity(Int(preambleCount))
            for i in 0..<Int(preambleCount) {
                preambles.append(decodeSlice(preamblePtr[i]))
            }
        }

        return ParsedDocumentPayload(
            entries: entries,
            macros: macros,
            documentInfo: docInfo,
            comments: comments,
            preambles: preambles
        )
    }

    private struct RawJSONEntry: Decodable {
        let entry_type: String?
        let cite_key: String?
        let fields: [String: String]?
    }

    private static func decodeJSONEntries(_ json: String) throws -> ParsedDocumentPayload {
        let data = Data(json.utf8)
        let raw = try JSONDecoder().decode([RawJSONEntry].self, from: data)
        let entries: [ParsedEntryPayload] = raw.map { item in
            let fields = item.fields ?? [:]
            let title = fields["Title"] ?? fields["title"] ?? ""
            let author = fields["Author"] ?? fields["author"] ?? ""
            return ParsedEntryPayload(
                entryType: item.entry_type ?? "article",
                citeKey: item.cite_key ?? "",
                displayTitle: texToUnicode(title),
                authorSummary: author,
                sortableAuthor: author.lowercased(),
                fields: fields,
                authors: []
            )
        }
        return ParsedDocumentPayload(entries: entries, macros: [], documentInfo: [:], comments: [], preambles: [])
    }
}

/// Thread-safe RAII wrapper over Rust's SQLite FTS5 index.
public final class FolioFTSIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: OpaquePointer?

    public init(path: String? = nil, cacheSizeKiB: Int32 = 16_384, mmapSizeBytes: Int64 = 67_108_864) throws {
        let opened: OpaquePointer?
        if let path {
            opened = path.withCString { bib_fts_open_with_options($0, cacheSizeKiB, mmapSizeBytes) }
        } else {
            opened = bib_fts_open_with_options(nil, cacheSizeKiB, mmapSizeBytes)
        }
        guard let opened else {
            throw FolioCoreError.ftsOpenFailed(path ?? ":memory:")
        }
        self.handle = opened
    }

    deinit {
        lock.lock()
        if let h = handle {
            bib_fts_close(h)
            handle = nil
        }
        lock.unlock()
    }

    public func indexIncremental(documents: [(id: String, path: String, title: String, content: String)]) throws -> FTSIncrementalStats {
        let tuples = documents.map { [$0.id, $0.path, $0.title, $0.content] }
        let jsonData = try JSONEncoder().encode(tuples)
        guard let json = String(data: jsonData, encoding: .utf8) else {
            throw FolioCoreError.ftsOperationFailed("JSON UTF-8 encoding failed")
        }
        return try lock.withLock {
            guard let h = handle else { throw FolioCoreError.ftsOperationFailed("Index closed") }
            var stats = BibIncrementalStats()
            let rc = json.withCString { bib_fts_batch_index_incremental(h, $0, &stats) }
            guard rc == 0 else {
                throw FolioCoreError.ftsOperationFailed("Incremental batch index returned \(rc)")
            }
            return FTSIncrementalStats(added: stats.added, updated: stats.updated, deleted: stats.deleted, unchanged: stats.unchanged)
        }
    }

    public func setMetadata(key: String, value: String) throws {
        try lock.withLock {
            guard let h = handle else { throw FolioCoreError.ftsOperationFailed("Index closed") }
            let rc = key.withCString { k in value.withCString { v in bib_fts_set_meta(h, k, v) } }
            guard rc == 0 else {
                throw FolioCoreError.ftsOperationFailed("set_meta failed (\(rc))")
            }
        }
    }

    public func metadata(forKey key: String) -> String? {
        lock.withLock {
            guard let h = handle else { return nil }
            guard let ptr = key.withCString({ bib_fts_get_meta(h, $0) }) else { return nil }
            defer { bib_string_free(ptr) }
            return String(cString: ptr)
        }
    }

    public func search(query: String, limit: UInt32 = 500) -> [FTSHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return lock.withLock {
            guard let h = handle else { return [] }
            guard let ptr = trimmed.withCString({ bib_fts_search(h, $0, limit) }) else { return [] }
            defer { bib_string_free(ptr) }
            let data = Data(String(cString: ptr).utf8)
            return (try? JSONDecoder().decode([FTSHit].self, from: data)) ?? []
        }
    }
}
