import Foundation

public enum CitationStyle: String, CaseIterable, Sendable, Identifiable {
    case latex = "LaTeX (\\cite)"
    case typst = "Typst (@key)"
    case markdown = "Markdown ([@key])"
    case plain = "Plain Reference"
    case bibtex = "BibTeX"

    public var id: String { rawValue }
}

public enum CitationFormatter {
    public static func format(
        _ publications: [Publication],
        style: CitationStyle,
        settings: FolioSettingsSnapshot = .current()
    ) -> String {
        guard !publications.isEmpty else { return "" }
        switch style {
        case .latex:
            let cmd = settings.citeCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            let command = cmd.isEmpty ? "\\cite" : cmd
            let prefix = settings.prependTilde ? "~" : ""
            let open = settings.citeBracketStyle.open
            let close = settings.citeBracketStyle.close
            if settings.separateMultipleCites {
                return publications.map { "\(prefix)\(command)\(open)\($0.citeKey)\(close)" }.joined(separator: " ")
            } else {
                let keys = publications.map(\.citeKey).joined(separator: ", ")
                return "\(prefix)\(command)\(open)\(keys)\(close)"
            }
        case .typst:
            return publications.map { "@\($0.citeKey)" }.joined(separator: " ")
        case .markdown:
            let keys = publications.map { "@\($0.citeKey)" }.joined(separator: "; ")
            return "[\(keys)]"
        case .plain:
            return publications.map { pub in
                let author = pub.authorSummary.isEmpty ? "Unknown" : pub.authorSummary
                let year = pub.year.isEmpty ? "n.d." : pub.year
                let venue = pub.journalOrVenue.isEmpty ? "" : ". \(pub.journalOrVenue)"
                return "\(author) (\(year)). \(pub.displayTitle)\(venue)."
            }.joined(separator: "\n")
        case .bibtex:
            return publications.compactMap { try? $0.formattedBibTeX() }.joined(separator: "\n")
        }
    }

    /// Generates a deterministic, collision-free CiteKey using BibDesk-compatible format tokens (`%a1`, `%Y`, `%y`, `%T5`, `%t`, `%u2`, `%n0`).
    public static func generateCiteKey(
        for pub: Publication,
        existingKeys: Set<String>,
        format: String? = nil,
        lowercase: Bool? = nil
    ) -> String {
        let settings = FolioSettingsSnapshot.current()
        let fmt = format ?? settings.citeKeyFormat
        let forceLower = lowercase ?? settings.citeKeyLowercase
        return BibDeskFormatParser.render(
            format: fmt,
            for: pub,
            mode: .citeKey,
            lowercase: forceLower,
            isCollision: { existingKeys.contains($0) }
        )
    }
}
