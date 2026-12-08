import Foundation

/// Stable identity independent of mutable `citeKey`.
public struct PublicationID: Sendable, Hashable, Codable, RawRepresentable {
    public let rawValue: UUID
    public init(rawValue: UUID = UUID()) { self.rawValue = rawValue }
    public var uuidString: String { rawValue.uuidString }
}

public struct AuthorName: Sendable, Hashable, Codable {
    public let original: String
    public let first: String
    public let von: String
    public let last: String
    public let jr: String
    public let displayName: String
    public let sortableName: String

    public init(
        original: String,
        first: String = "",
        von: String = "",
        last: String,
        jr: String = "",
        displayName: String? = nil,
        sortableName: String? = nil
    ) {
        self.original = original
        self.first = first
        self.von = von
        self.last = last
        self.jr = jr
        let joined = [first, von, last, jr].filter { !$0.isEmpty }.joined(separator: " ")
        self.displayName = displayName ?? (joined.isEmpty ? original : joined)
        self.sortableName = sortableName ?? last.lowercased()
    }

    public init(from payload: ParsedAuthorPayload) {
        self.original = payload.original
        self.first = payload.first
        self.von = payload.von
        self.last = payload.last
        self.jr = payload.jr
        self.displayName = payload.displayName
        self.sortableName = payload.sortableName
    }
}

/// Immutable value-type publication record.
/// All mutations produce a new `Publication` value inside the document command reducer.
public struct Publication: Sendable, Hashable, Identifiable, Codable {
    public let id: PublicationID
    public var entryType: String
    public var citeKey: String
    /// Raw BibTeX fields excluding extracted `Bdsk-File-*` / `Bdsk-Url-*` attachments.
    public var fields: [String: String]
    public var attachments: [LinkedAttachment]
    public var displayTitle: String
    public var authorSummary: String
    public var sortableAuthor: String
    public var authors: [AuthorName]

    public init(
        id: PublicationID = PublicationID(),
        entryType: String,
        citeKey: String,
        fields: [String: String],
        attachments: [LinkedAttachment] = [],
        displayTitle: String? = nil,
        authorSummary: String? = nil,
        sortableAuthor: String? = nil,
        authors: [AuthorName] = []
    ) {
        self.id = id
        self.entryType = entryType.lowercased()
        self.citeKey = citeKey
        self.fields = fields
        self.attachments = attachments
        let rawTitle = Self.lookupField("title", in: fields) ?? ""
        self.displayTitle = displayTitle ?? Self.cleanBraces(FolioCoreBridge.texToUnicode(rawTitle))
        let rawAuthor = Self.lookupField("author", in: fields) ?? Self.lookupField("editor", in: fields) ?? ""
        self.authorSummary = authorSummary ?? rawAuthor
        self.sortableAuthor = sortableAuthor ?? rawAuthor.lowercased()
        self.authors = authors
    }

    public init(from parsed: ParsedEntryPayload, id: PublicationID = PublicationID()) {
        let (attachments, remaining) = BdskFileCodec.extractAttachments(from: parsed.fields)
        self.id = id
        self.entryType = parsed.entryType.lowercased()
        self.citeKey = parsed.citeKey
        self.fields = remaining
        self.attachments = attachments
        self.displayTitle = parsed.displayTitle.isEmpty
            ? Self.cleanBraces(FolioCoreBridge.texToUnicode(Self.lookupField("title", in: remaining) ?? ""))
            : parsed.displayTitle
        self.authorSummary = parsed.authorSummary
        self.sortableAuthor = parsed.sortableAuthor
        self.authors = parsed.authors.map(AuthorName.init(from:))
    }

    /// Case-insensitive field lookup with optional `crossref` parent inheritance.
    public func fieldValue(
        _ name: String,
        inherit: Bool = true,
        crossrefLookup: ((String) -> Publication?)? = nil
    ) -> String? {
        if let direct = Self.lookupField(name, in: fields), !direct.isEmpty {
            return direct
        }
        guard inherit, let lookup = crossrefLookup,
              let parentKey = Self.lookupField("crossref", in: fields),
              !parentKey.isEmpty,
              let parent = lookup(parentKey) else {
            return nil
        }
        // Standard BibTeX rule: inproceedings/incollection inherit booktitle from parent title.
        if name.lowercased() == "booktitle", let parentTitle = Self.lookupField("title", in: parent.fields), !parentTitle.isEmpty {
            return parentTitle
        }
        return Self.lookupField(name, in: parent.fields)
    }

    public mutating func setField(_ name: String, value: String?) {
        let lower = name.lowercased()
        let existingKey = fields.keys.first { $0.lowercased() == lower }
        if let val = value, !val.isEmpty {
            fields[existingKey ?? name] = val
        } else if let existingKey {
            fields.removeValue(forKey: existingKey)
        }
        if lower == "title" {
            displayTitle = Self.cleanBraces(FolioCoreBridge.texToUnicode(value ?? ""))
        } else if lower == "author" || lower == "editor" {
            let raw = Self.lookupField("author", in: fields) ?? Self.lookupField("editor", in: fields) ?? ""
            authors = []
            authorSummary = raw
            sortableAuthor = raw.lowercased()
        }
    }

    // MARK: - Convenience Accessors

    public var year: String { fieldValue("year", inherit: false) ?? "" }
    public var yearNumber: Int { Int(year.prefix(4)) ?? 0 }
    public var journalOrVenue: String { fieldValue("journal", inherit: false) ?? fieldValue("booktitle", inherit: false) ?? fieldValue("publisher", inherit: false) ?? "" }
    public var doi: String? { fieldValue("doi", inherit: false) }
    public var urlString: String? { fieldValue("url", inherit: false) ?? attachments.first(where: { $0.kind == .remoteURL })?.remoteURL?.absoluteString }
    public var abstractText: String { fieldValue("abstract", inherit: false) ?? "" }
    public var notesText: String { fieldValue("annote", inherit: false) ?? fieldValue("note", inherit: false) ?? "" }
    public var keywords: [String] {
        guard let raw = fieldValue("keywords", inherit: false) else { return [] }
        return raw.split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
    public var isRead: Bool {
        let v = fieldValue("read", inherit: false)?.lowercased()
        return v == "1" || v == "true" || v == "yes"
    }
    public var rating: Int {
        min(5, max(0, Int(fieldValue("rating", inherit: false) ?? "0") ?? 0))
    }
    public var localFiles: [LinkedAttachment] {
        attachments.filter { $0.kind == .localFile }
    }

    public enum PDFLink: Equatable {
        case none
        case missing(LinkedAttachment)
        case available(LinkedAttachment, URL)

        public var url: URL? {
            if case .available(_, let url) = self { return url }
            return nil
        }
    }

    public func pdfLink(relativeTo baseDirectory: URL?) -> PDFLink {
        var missing: LinkedAttachment?
        for file in localFiles {
            let url = file.resolvedURL(relativeTo: baseDirectory)
            let ext = url?.pathExtension ?? (file.displayName as NSString).pathExtension
            guard ext.lowercased() == "pdf" else { continue }
            if let url, FileManager.default.fileExists(atPath: url.path) { return .available(file, url) }
            if missing == nil { missing = file }
        }
        return missing.map(PDFLink.missing) ?? .none
    }

    /// Returns the first attached local file whose resolved path currently exists on disk.
    public func primaryExistingLocalFileURL(relativeTo baseDirectory: URL?) -> URL? {
        localFiles
            .compactMap { $0.resolvedURL(relativeTo: baseDirectory) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Produces the full BibTeX field dictionary including `Bdsk-File-*` / `Bdsk-Url-*` for lossless save.
    public func serializableFields() -> [String: String] {
        BdskFileCodec.injectAttachments(attachments, into: fields)
    }

    public func formattedBibTeX() throws -> String {
        try FolioCoreBridge.formatEntry(entryType: entryType, citeKey: citeKey, fields: serializableFields())
    }

    public static func lookupField(_ name: String, in dict: [String: String]) -> String? {
        if let exact = dict[name] { return exact }
        let lower = name.lowercased()
        return dict.first { $0.key.lowercased() == lower }?.value
    }

    private static func cleanBraces(_ s: String) -> String {
        s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
    }
}
