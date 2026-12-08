import AppIntents
import AppKit
import FolioCore

/// Native macOS App Intents replacing legacy AppleScript for Shortcuts and Raycast.
public struct SearchFolioLibraryIntent: AppIntent {
    public static let title: LocalizedStringResource = "Search Folio Library"
    public static let description = IntentDescription("Search open Folio BibTeX libraries and return matching cite keys and titles.")

    @Parameter(title: "Query")
    public var query: String

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        let docs = NSDocumentController.shared.documents.compactMap { $0 as? FolioDocument }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var matches: [String] = []
        for doc in docs {
            for pub in doc.model.publications {
                if trimmed.isEmpty || pub.displayTitle.localizedCaseInsensitiveContains(trimmed) || pub.citeKey.localizedCaseInsensitiveContains(trimmed) || pub.authorSummary.localizedCaseInsensitiveContains(trimmed) {
                    matches.append("\(pub.citeKey): \(pub.displayTitle)")
                }
            }
        }
        return .result(value: Array(matches.prefix(50)))
    }
}

public struct ImportDOIWorkIntent: AppIntent {
    public static let title: LocalizedStringResource = "Import Publication by DOI or arXiv"
    public static let description = IntentDescription("Resolve a DOI or arXiv ID and add it to the frontmost Folio library.")

    @Parameter(title: "Identifier")
    public var identifier: String

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let pubs = try await AcademicResolver.shared.resolve(input: identifier)
        let keys = await MainActor.run { () -> [String] in
            guard let doc = NSDocumentController.shared.currentDocument as? FolioDocument
                ?? NSDocumentController.shared.documents.compactMap({ $0 as? FolioDocument }).first else {
                return pubs.map(\.citeKey)
            }
            doc.addPublications(pubs)
            return pubs.map(\.citeKey)
        }
        return .result(value: keys.joined(separator: ", "))
    }
}

public struct FolioShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SearchFolioLibraryIntent(),
            phrases: ["Search \(.applicationName) library"],
            shortTitle: "Search Library",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: ImportDOIWorkIntent(),
            phrases: ["Import DOI into \(.applicationName)"],
            shortTitle: "Import DOI",
            systemImageName: "square.and.arrow.down"
        )
    }
}
