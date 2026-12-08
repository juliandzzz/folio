import Foundation
import Observation

public enum SidebarSelection: Hashable, Sendable {
    case allPublications
    case staticGroup(UUID)
    case smartGroup(UUID)
    case category(field: String, value: String)
}

public struct SidebarItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let symbolName: String
    public let count: Int
    public let selection: SidebarSelection
}

public struct SidebarSection: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let items: [SidebarItem]
}

@MainActor
@Observable
public final class GroupTreeStore {
    public private(set) var sections: [SidebarSection] = []
    public var selection: SidebarSelection = .allPublications
    public var categoryField: String = "Keywords"

    public init() {}

    public func rebuild(from model: LibraryDocumentModel) {
        let lookup = model.indexByCiteKey()
        let crossref: (String) -> Publication? = { key in lookup[key.lowercased()] }

        let librarySection = SidebarSection(
            id: "library",
            title: "Library",
            items: [
                SidebarItem(
                    id: "all",
                    title: "All Publications",
                    symbolName: "books.vertical",
                    count: model.publications.count,
                    selection: .allPublications
                )
            ]
        )

        let smartItems = model.smartGroups.map { group in
            let count = model.publications.reduce(0) { acc, pub in
                acc + (group.matches(pub, crossrefLookup: crossref) ? 1 : 0)
            }
            return SidebarItem(
                id: "smart:\(group.id.uuidString)",
                title: group.name,
                symbolName: "gearshape.2",
                count: count,
                selection: .smartGroup(group.id)
            )
        }

        let staticItems = model.staticGroups.map { group in
            let keys = Set(group.citeKeys.map { $0.lowercased() })
            let count = model.publications.reduce(0) { $0 + (keys.contains($1.citeKey.lowercased()) ? 1 : 0) }
            return SidebarItem(
                id: "static:\(group.id.uuidString)",
                title: group.name,
                symbolName: "folder",
                count: count,
                selection: .staticGroup(group.id)
            )
        }

        var categoryCounts: [String: Int] = [:]
        for pub in model.publications {
            for val in categoryValues(for: pub, field: categoryField) {
                categoryCounts[val, default: 0] += 1
            }
        }
        let categoryItems = categoryCounts.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.prefix(80).map { value in
            SidebarItem(
                id: "cat:\(categoryField):\(value)",
                title: value,
                symbolName: "tag",
                count: categoryCounts[value] ?? 0,
                selection: .category(field: categoryField, value: value)
            )
        }

        var result = [librarySection]
        if !smartItems.isEmpty {
            result.append(SidebarSection(id: "smart", title: "Smart Groups", items: smartItems))
        }
        if !staticItems.isEmpty {
            result.append(SidebarSection(id: "collections", title: "Collections", items: staticItems))
        }
        if !categoryItems.isEmpty {
            result.append(SidebarSection(id: "categories", title: categoryField, items: categoryItems))
        }
        self.sections = result
    }

    public func categoryValues(for pub: Publication, field: String) -> [String] {
        switch field.lowercased() {
        case "keywords": return pub.keywords
        case "year": return pub.year.isEmpty ? [] : [pub.year]
        case "author": return pub.authors.map(\.displayName).filter { !$0.isEmpty }
        case "journal": return pub.journalOrVenue.isEmpty ? [] : [pub.journalOrVenue]
        default:
            guard let v = pub.fieldValue(field, inherit: false), !v.isEmpty else { return [] }
            return [v]
        }
    }
}
