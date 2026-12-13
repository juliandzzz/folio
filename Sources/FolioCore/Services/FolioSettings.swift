import Foundation

public enum StartupBehavior: String, CaseIterable, Sendable, Identifiable {
    case newDocument = "Create a new library"
    case openDefaultFile = "Open default .bib file"
    case openPanel = "Show Open dialog"
    case doNothing = "Do nothing"
    public var id: String { rawValue }
}

public enum AuthorDisplayFormat: String, CaseIterable, Sendable, Identifiable {
    case firstLast = "First Last"
    case lastFirst = "Last, First"
    case abbreviatedFirst = "F. Last"
    case lastAbbreviated = "Last, F."
    case compact = "First author et al."
    public var id: String { rawValue }

    public func format(_ authors: [AuthorName], fallback: String) -> String {
        if self == .compact, let first = authors.first {
            let surname = [first.von, first.last].filter { !$0.isEmpty }.joined(separator: " ")
            return (surname.isEmpty ? first.displayName : surname) + (authors.count > 1 ? " et al." : "")
        }
        guard !authors.isEmpty else { return fallback }
        return authors.map { a in
            let last = [a.von, a.last].filter { !$0.isEmpty }.joined(separator: " ")
            let initials = a.first.split(separator: " ").compactMap { $0.first.map { "\($0)." } }.joined(separator: " ")
            switch self {
            case .firstLast, .compact:
                return [a.first, last, a.jr].filter { !$0.isEmpty }.joined(separator: " ")
            case .lastFirst:
                return a.first.isEmpty ? last : "\(last), \(a.first)"
            case .abbreviatedFirst:
                return [initials, last].filter { !$0.isEmpty }.joined(separator: " ")
            case .lastAbbreviated:
                return initials.isEmpty ? last : "\(last), \(initials)"
            }
        }.joined(separator: ", ")
    }
}

public enum BibTeXEncodingOption: String, CaseIterable, Sendable, Identifiable {
    case utf8 = "Unicode (UTF-8)"
    case isoLatin1 = "Western (ISO Latin 1)"
    case macOSRoman = "Western (Mac OS Roman)"
    public var id: String { rawValue }
}

public enum FTSMemoryProfile: String, CaseIterable, Sendable, Identifiable {
    case compact = "Compact (8 MB Cache, 32 MB MMAP)"
    case balanced = "Balanced (16 MB Cache, 64 MB MMAP)"
    case highPerformance = "High Performance (64 MB Cache, 256 MB MMAP)"

    public var id: String { rawValue }
    public var cacheSizeKiB: Int32 {
        switch self {
        case .compact: return 8_192
        case .balanced: return 16_384
        case .highPerformance: return 65_536
        }
    }
    public var mmapSizeBytes: Int64 {
        switch self {
        case .compact: return 33_554_432
        case .balanced: return 67_108_864
        case .highPerformance: return 268_435_456
        }
    }
}

public enum CiteBracketStyle: String, CaseIterable, Sendable, Identifiable {
    case braces = "TeX { }"
    case brackets = "ConTeXt [ ]"
    case parens = "Parentheses ( )"

    public var id: String { rawValue }
    public var open: String {
        switch self { case .braces: return "{"; case .brackets: return "["; case .parens: return "(" }
    }
    public var close: String {
        switch self { case .braces: return "}"; case .brackets: return "]"; case .parens: return ")" }
    }
}

public extension UserDefaults {
    var folioAuthorDisplayFormat: AuthorDisplayFormat {
        AuthorDisplayFormat(rawValue: string(forKey: "folio.authorDisplayFormat") ?? "") ?? .firstLast
    }

    var folioShowSidebarCounts: Bool {
        object(forKey: "folio.showSidebarCounts") as? Bool ?? true
    }

    var folioIgnoredSortTerms: String {
        string(forKey: "folio.ignoredSortTerms") ?? "The, A, An"
    }

    var folioComfortableRows: Bool {
        get { bool(forKey: "folio.comfortableRows") }
        set { set(newValue, forKey: "folio.comfortableRows") }
    }
}

/// Immutable thread-safe snapshot of Folio settings backed by `UserDefaults.standard`.
public struct FolioSettingsSnapshot: Sendable {
    // General
    public var startupBehavior: StartupBehavior
    public var defaultBibFilePath: String
    public var defaultEntryType: String
    public var warnBeforeDelete: Bool
    public var warnBeforeCiteKeyChange: Bool
    public var askToTrashFiles: Bool

    // Display
    public var authorDisplayFormat: AuthorDisplayFormat
    public var showSidebarCounts: Bool
    public var ignoredSortTerms: String

    // Files & Crossref
    public var bibEncoding: BibTeXEncodingOption
    public var shouldTeXifyOnSave: Bool
    public var saveAnnoteAtEnd: Bool
    public var normalizeAuthorsOnSave: Bool
    public var sortCrossrefsToBottom: Bool
    public var duplicateBooktitleForCrossref: Bool

    // AutoFile
    public var autoFileAutomatically: Bool
    public var autoFilePapersDirectory: String
    public var autoFileFormat: String
    public var autoFileLowercase: Bool

    // Cite Keys
    public var autoGenerateCiteKey: Bool
    public var citeKeyFormat: String
    public var citeKeyLowercase: Bool

    // Citations
    public var defaultCitationStyle: CitationStyle
    public var citeCommand: String
    public var citeBracketStyle: CiteBracketStyle
    public var separateMultipleCites: Bool
    public var prependTilde: Bool

    // TeX Preview
    public var texPreviewEnabled: Bool
    public var texBinDirectory: String
    public var texBibStyle: String

    // Search & Verso
    public var ftsMemoryProfile: FTSMemoryProfile
    public var preferredPDFAppPath: String

    public static func current() -> FolioSettingsSnapshot {
        let d = UserDefaults.standard
        return FolioSettingsSnapshot(
            startupBehavior: StartupBehavior(rawValue: d.string(forKey: "folio.startupBehavior") ?? "") ?? .newDocument,
            defaultBibFilePath: d.string(forKey: "folio.defaultBibFilePath") ?? "",
            defaultEntryType: d.string(forKey: "folio.defaultEntryType") ?? "article",
            warnBeforeDelete: d.object(forKey: "folio.warnBeforeDelete") as? Bool ?? true,
            warnBeforeCiteKeyChange: d.object(forKey: "folio.warnBeforeCiteKeyChange") as? Bool ?? false,
            askToTrashFiles: d.object(forKey: "folio.askToTrashFiles") as? Bool ?? true,
            authorDisplayFormat: d.folioAuthorDisplayFormat,
            showSidebarCounts: d.folioShowSidebarCounts,
            ignoredSortTerms: d.folioIgnoredSortTerms,
            bibEncoding: BibTeXEncodingOption(rawValue: d.string(forKey: "folio.bibEncoding") ?? "") ?? .utf8,
            shouldTeXifyOnSave: d.bool(forKey: "folio.shouldTeXifyOnSave"),
            saveAnnoteAtEnd: d.bool(forKey: "folio.saveAnnoteAtEnd"),
            normalizeAuthorsOnSave: d.bool(forKey: "folio.normalizeAuthorsOnSave"),
            sortCrossrefsToBottom: d.object(forKey: "folio.sortCrossrefsToBottom") as? Bool ?? true,
            duplicateBooktitleForCrossref: d.object(forKey: "folio.duplicateBooktitleForCrossref") as? Bool ?? true,
            autoFileAutomatically: d.bool(forKey: "folio.autoFileAutomatically"),
            autoFilePapersDirectory: d.string(forKey: "autoFilePapersDirectory") ?? "",
            autoFileFormat: d.string(forKey: "autoFileFormat") ?? AutoFiler.defaultFormat,
            autoFileLowercase: d.bool(forKey: "folio.autoFileLowercase"),
            autoGenerateCiteKey: d.object(forKey: "folio.autoGenerateCiteKey") as? Bool ?? true,
            citeKeyFormat: d.string(forKey: "folio.citeKeyFormat") ?? "%a%Y%t",
            citeKeyLowercase: d.object(forKey: "folio.citeKeyLowercase") as? Bool ?? true,
            defaultCitationStyle: CitationStyle(rawValue: d.string(forKey: "defaultCitationStyle") ?? "") ?? .latex,
            citeCommand: d.string(forKey: "folio.citeCommand") ?? "\\cite",
            citeBracketStyle: CiteBracketStyle(rawValue: d.string(forKey: "folio.citeBracketStyle") ?? "") ?? .braces,
            separateMultipleCites: d.bool(forKey: "folio.separateMultipleCites"),
            prependTilde: d.bool(forKey: "folio.prependTilde"),
            texPreviewEnabled: d.object(forKey: "folio.texPreviewEnabled") as? Bool ?? true,
            texBinDirectory: d.string(forKey: "texBinDirectory") ?? "/Library/TeX/texbin",
            texBibStyle: d.string(forKey: "texBibStyle") ?? "abbrv",
            ftsMemoryProfile: FTSMemoryProfile(rawValue: d.string(forKey: "folio.ftsMemoryProfile") ?? "") ?? .balanced,
            preferredPDFAppPath: d.string(forKey: "folio.preferredPDFAppPath") ?? ""
        )
    }

    public var parsedIgnoredSortPrefixes: [String] {
        ignoredSortTerms
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    }

    public func sortableTitle(for title: String) -> String {
        let lower = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in parsedIgnoredSortPrefixes {
            let token = prefix + " "
            if lower.hasPrefix(token) {
                return String(lower.dropFirst(token.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return lower
    }
}
