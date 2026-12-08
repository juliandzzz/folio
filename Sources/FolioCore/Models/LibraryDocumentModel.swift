import Foundation

public struct SmartGroupCondition: Codable, Sendable, Hashable, Identifiable {
    public enum Operator: String, Codable, Sendable, CaseIterable {
        case contains
        case doesNotContain
        case equals
        case greaterThanOrEqual
        case lessThanOrEqual
        case isEmpty
        case isNotEmpty
    }

    public let id: UUID
    public var field: String
    public var op: Operator
    public var value: String

    public init(id: UUID = UUID(), field: String, op: Operator, value: String = "") {
        self.id = id
        self.field = field
        self.op = op
        self.value = value
    }

    public func matches(_ pub: Publication, crossrefLookup: ((String) -> Publication?)?) -> Bool {
        let raw: String
        switch field.lowercased() {
        case "any", "all":
            raw = ([pub.citeKey, pub.displayTitle, pub.authorSummary, pub.year, pub.journalOrVenue] + Array(pub.fields.values)).joined(separator: " ")
        case "citekey", "cite key": raw = pub.citeKey
        case "type", "pubtype": raw = pub.entryType
        case "title": raw = pub.displayTitle
        case "author": raw = pub.authorSummary
        default: raw = pub.fieldValue(field, inherit: true, crossrefLookup: crossrefLookup) ?? ""
        }
        switch op {
        case .contains: return raw.localizedCaseInsensitiveContains(value)
        case .doesNotContain: return !raw.localizedCaseInsensitiveContains(value)
        case .equals: return raw.caseInsensitiveCompare(value) == .orderedSame
        case .greaterThanOrEqual: return (Int(raw) ?? 0) >= (Int(value) ?? 0)
        case .lessThanOrEqual: return (Int(raw) ?? 0) <= (Int(value) ?? 0)
        case .isEmpty: return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .isNotEmpty: return !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

public struct SmartGroup: Codable, Sendable, Hashable, Identifiable {
    public enum MatchMode: String, Codable, Sendable {
        case all
        case any
    }

    public let id: UUID
    public var name: String
    public var matchMode: MatchMode
    public var conditions: [SmartGroupCondition]

    public init(id: UUID = UUID(), name: String, matchMode: MatchMode = .all, conditions: [SmartGroupCondition]) {
        self.id = id
        self.name = name
        self.matchMode = matchMode
        self.conditions = conditions
    }

    public func matches(_ pub: Publication, crossrefLookup: ((String) -> Publication?)?) -> Bool {
        guard !conditions.isEmpty else { return true }
        switch matchMode {
        case .all: return conditions.allSatisfy { $0.matches(pub, crossrefLookup: crossrefLookup) }
        case .any: return conditions.contains { $0.matches(pub, crossrefLookup: crossrefLookup) }
        }
    }
}

/// Immutable, Sendable document snapshot — the single source of truth for a `.bib` library.
public struct LibraryDocumentModel: Sendable {
    public var generation: UInt64
    public var publications: [Publication]
    public var macros: [(String, String)]
    public var documentInfo: [String: String]
    public var headerComments: [String]
    public var preambles: [String]
    public var trailingComments: [String]
    public var staticGroups: [SidecarManifest.StaticGroupRecord]
    public var smartGroups: [SmartGroup]

    public init(
        generation: UInt64 = 1,
        publications: [Publication] = [],
        macros: [(String, String)] = [],
        documentInfo: [String: String] = [:],
        headerComments: [String] = [],
        preambles: [String] = [],
        trailingComments: [String] = [],
        staticGroups: [SidecarManifest.StaticGroupRecord] = [],
        smartGroups: [SmartGroup] = Self.defaultSmartGroups
    ) {
        self.generation = generation
        self.publications = publications
        self.macros = macros
        self.documentInfo = documentInfo
        self.headerComments = headerComments
        self.preambles = preambles
        self.trailingComments = trailingComments
        self.staticGroups = staticGroups
        self.smartGroups = smartGroups
    }

    public static var defaultSmartGroups: [SmartGroup] {
        [
            SmartGroup(
                name: "Unread",
                matchMode: .all,
                conditions: [SmartGroupCondition(field: "Read", op: .doesNotContain, value: "1")]
            ),
            SmartGroup(
                name: "Recent (2024+)",
                matchMode: .all,
                conditions: [SmartGroupCondition(field: "Year", op: .greaterThanOrEqual, value: "2024")]
            ),
        ]
    }

    public func indexByCiteKey() -> [String: Publication] {
        var map: [String: Publication] = [:]
        map.reserveCapacity(publications.count)
        for pub in publications {
            map[pub.citeKey.lowercased()] = pub
        }
        return map
    }

    /// Parses a `.bib` file (UTF-8 with ISO-Latin-1 fallback) off the main thread.
    public static func parse(bibData: Data, sidecar: SidecarManifest? = nil) throws -> LibraryDocumentModel {
        let text = String(data: bibData, encoding: .utf8)
            ?? String(data: bibData, encoding: .isoLatin1)
            ?? ""
        let parsed = try FolioCoreBridge.parseDocument(text, format: .bibtex)
        let pubs = parsed.entries.map { Publication(from: $0) }

        // Separate header comments from BibDesk trailing `@comment{BibDesk ...}` blocks for lossless roundtrip
        var header: [String] = []
        var trailing: [String] = []
        for c in parsed.comments {
            let trimmed = c.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("%") {
                header.append(trimmed)
            } else if trimmed.localizedCaseInsensitiveContains("BibDesk") && trimmed.contains("<plist") {
                let wrapped = trimmed.lowercased().hasPrefix("@comment") ? trimmed : "@comment{\(trimmed)}"
                trailing.append(wrapped)
            } else {
                let wrapped = trimmed.lowercased().hasPrefix("@comment") ? trimmed : "@comment{\(trimmed)}"
                header.append(wrapped)
            }
        }

        let legacy = BibDeskLegacyGroupsCodec.parseLegacyGroups(from: parsed.comments)
        let resolvedStatic = sidecar?.groups.staticGroups ?? legacy.staticGroups
        let resolvedSmart: [SmartGroup] = {
            if let s = sidecar?.groups.smartGroups, !s.isEmpty { return s }
            if !legacy.smartGroups.isEmpty { return legacy.smartGroups }
            return Self.defaultSmartGroups
        }()

        return LibraryDocumentModel(
            generation: 1,
            publications: pubs,
            macros: parsed.macros,
            documentInfo: parsed.documentInfo,
            headerComments: header,
            preambles: parsed.preambles,
            trailingComments: trailing,
            staticGroups: resolvedStatic,
            smartGroups: resolvedSmart
        )
    }

    /// Bulk-serializes the full `.bib` document in one Rust call; never silently drops failed entries.
    public func serializeBibTeX() throws -> Data {
        let orderedPubs: [Publication]
        if FolioSettingsSnapshot.current().sortCrossrefsToBottom {
            let referenced = Set(publications.compactMap { $0.fieldValue("crossref", inherit: false)?.lowercased() })
            if referenced.isEmpty {
                orderedPubs = publications
            } else {
                let regular = publications.filter { !referenced.contains($0.citeKey.lowercased()) }
                let parents = publications.filter { referenced.contains($0.citeKey.lowercased()) }
                orderedPubs = regular + parents
            }
        } else {
            orderedPubs = publications
        }
        let entries = orderedPubs.map { pub in
            FolioCoreBridge.DocumentFormatRequest.Entry(
                entry_type: pub.entryType,
                cite_key: pub.citeKey,
                fields: pub.serializableFields()
            )
        }
        let req = FolioCoreBridge.DocumentFormatRequest(
            header_comments: headerComments,
            preambles: preambles,
            macros: macros.map { [$0.0, $0.1] },
            entries: entries,
            trailing_comments: trailingComments
        )
        let formatted = try FolioCoreBridge.formatDocument(req)
        return Data(formatted.utf8)
    }

    public struct AttachmentConsolidationReport: Sendable, Equatable {
        public let normalizedCount: Int
        public let deduplicatedCount: Int
        public let missingCount: Int
        public init(normalizedCount: Int, deduplicatedCount: Int, missingCount: Int) {
            self.normalizedCount = normalizedCount
            self.deduplicatedCount = deduplicatedCount
            self.missingCount = missingCount
        }
    }

    /// Normalizes all local attachment paths relative to `baseDirectory`, resolves bookmarks/file URLs,
    /// removes duplicate paths, and reports any links whose files do not exist on disk.
    @discardableResult
    public mutating func consolidateAttachments(baseDirectory: URL?) -> AttachmentConsolidationReport {
        var normalized = 0
        var deduplicated = 0
        var missing = 0

        for idx in publications.indices {
            var seenPaths: Set<String> = []
            var updated: [LinkedAttachment] = []
            for att in publications[idx].attachments {
                if att.kind == .remoteURL {
                    updated.append(att)
                    continue
                }
                let resolved = att.resolvedURL(relativeTo: baseDirectory)
                let canonicalPath: String?
                if let resolved {
                    canonicalPath = BdskFileCodec.relativePathString(from: baseDirectory, to: resolved) ?? resolved.path
                    if !FileManager.default.fileExists(atPath: resolved.path) {
                        missing += 1
                    }
                } else {
                    canonicalPath = att.relativePath
                    missing += 1
                }
                if let path = canonicalPath {
                    if seenPaths.contains(path) {
                        deduplicated += 1
                        continue
                    }
                    seenPaths.insert(path)
                    if path != att.relativePath || att.bookmarkData != nil {
                        normalized += 1
                    }
                    updated.append(LinkedAttachment(id: att.id, kind: .localFile, relativePath: path))
                }
            }
            publications[idx].attachments = updated
        }
        return AttachmentConsolidationReport(normalizedCount: normalized, deduplicatedCount: deduplicated, missingCount: missing)
    }
}
