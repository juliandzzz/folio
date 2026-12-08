import Foundation
import CryptoKit

/// Compatible with BibDesk 2.0 `<name>.bibdesk` JSON sidecar manifest.
public struct SidecarManifest: Codable, Sendable, Equatable {
    public struct Anchors: Codable, Sendable, Equatable {
        public var bibFileName: String
        public var bibFileHash: String
        public var publicationCount: Int

        public init(bibFileName: String, bibFileHash: String, publicationCount: Int) {
            self.bibFileName = bibFileName
            self.bibFileHash = bibFileHash
            self.publicationCount = publicationCount
        }
    }

    public struct StaticGroupRecord: Codable, Sendable, Equatable, Identifiable {
        public var id: UUID
        public var name: String
        public var citeKeys: [String]

        public init(id: UUID = UUID(), name: String, citeKeys: [String] = []) {
            self.id = id
            self.name = name
            self.citeKeys = citeKeys
        }
    }

    public struct GroupsPayload: Codable, Sendable, Equatable {
        public var staticGroups: [StaticGroupRecord]
        public var smartGroups: [SmartGroup]

        public init(staticGroups: [StaticGroupRecord] = [], smartGroups: [SmartGroup] = []) {
            self.staticGroups = staticGroups
            self.smartGroups = smartGroups
        }
    }

    public struct ViewState: Codable, Sendable, Equatable {
        public var sortColumnID: String?
        public var sortAscending: Bool?
        public var visibleColumnIDs: [String]?

        public init(sortColumnID: String? = nil, sortAscending: Bool? = nil, visibleColumnIDs: [String]? = nil) {
            self.sortColumnID = sortColumnID
            self.sortAscending = sortAscending
            self.visibleColumnIDs = visibleColumnIDs
        }
    }

    public var version: Int
    public var appVersion: String
    public var lastSaved: Date
    public var anchors: Anchors
    public var groups: GroupsPayload
    public var viewState: ViewState?

    public init(
        version: Int = 1,
        appVersion: String = "Folio 0.1",
        lastSaved: Date = Date(),
        anchors: Anchors,
        groups: GroupsPayload,
        viewState: ViewState? = nil
    ) {
        self.version = version
        self.appVersion = appVersion
        self.lastSaved = lastSaved
        self.anchors = anchors
        self.groups = groups
        self.viewState = viewState
    }
}

public enum SidecarCodec {
    public static func sidecarURL(for bibURL: URL) -> URL {
        bibURL.deletingPathExtension().appendingPathExtension("bibdesk")
    }

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func load(for bibURL: URL) -> SidecarManifest? {
        let url = sidecarURL(for: bibURL)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SidecarManifest.self, from: data)
    }

    public static func save(_ manifest: SidecarManifest, for bibURL: URL) throws {
        let url = sidecarURL(for: bibURL)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(manifest)
        try data.write(to: url, options: .atomic)
    }
}
