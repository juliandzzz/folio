import Foundation

/// Immutable representation of a publication attachment (local file or remote URL).
/// Local attachments serialize canonically to the standard plain-text BibTeX `File = {:path:type}` field.
public struct LinkedAttachment: Sendable, Hashable, Identifiable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case localFile
        case remoteURL
    }

    public let id: UUID
    public let kind: Kind
    public let relativePath: String?
    /// Optional macOS bookmark retained in memory when migrating legacy `Bdsk-File-N` entries.
    public let bookmarkData: Data?
    public let remoteURL: URL?

    public init(
        id: UUID = UUID(),
        kind: Kind,
        relativePath: String? = nil,
        bookmarkData: Data? = nil,
        remoteURL: URL? = nil
    ) {
        self.id = id
        self.kind = kind
        self.relativePath = relativePath
        self.bookmarkData = bookmarkData
        self.remoteURL = remoteURL
    }

    public var displayName: String {
        if let rel = relativePath, !rel.isEmpty {
            return (rel as NSString).lastPathComponent
        }
        if let url = remoteURL {
            return url.lastPathComponent.isEmpty ? url.absoluteString : url.lastPathComponent
        }
        return "Attachment"
    }

    /// Resolves this attachment to a concrete local file URL relative to the `.bib` directory.
    public func resolvedURL(relativeTo baseDirectory: URL?) -> URL? {
        if kind == .remoteURL { return remoteURL }
        let primary = relativePath.flatMap { Self.resolveSinglePath($0, relativeTo: baseDirectory) }
        if let primary, FileManager.default.fileExists(atPath: primary.path) {
            return primary
        }
        if let bm = bookmarkData {
            var stale = false
            if let resolved = try? URL(resolvingBookmarkData: bm, options: [.withoutUI, .withoutMounting], relativeTo: baseDirectory, bookmarkDataIsStale: &stale) {
                return resolved.standardizedFileURL
            }
        }
        return primary
    }

    private static func resolveSinglePath(_ raw: String, relativeTo baseDirectory: URL?) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("file:"), let fileURL = URL(string: trimmed), fileURL.isFileURL {
            return fileURL.standardizedFileURL
        }
        let expanded = (trimmed as NSString).expandingTildeInPath
        if (expanded as NSString).isAbsolutePath {
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }
        if let base = baseDirectory {
            return base.appendingPathComponent(trimmed).standardizedFileURL
        }
        return URL(fileURLWithPath: expanded).standardizedFileURL
    }
}

/// Canonical plain-text `File = {:path:type}` attachment codec with legacy import (`Local-Url`, `Bdsk-File-N`, `Pdf`).
public enum BdskFileCodec {
    /// Decodes a legacy BibDesk `Bdsk-File-N` base64 binary plist into a `LinkedAttachment`.
    public static func decodeBdskFile(_ base64String: String) -> LinkedAttachment {
        var cleaned = base64String.replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")

        if cleaned.hasPrefix("YnBsaXN0") {
            let rem = cleaned.count % 4
            if rem > 0 {
                cleaned.append(String(repeating: "=", count: 4 - rem))
            }
            if let data = Data(base64Encoded: cleaned),
               let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                let bookmark = (plist["bookmark"] as? Data) ?? (plist["aliasData"] as? Data)
                let relPath = plist["relativePath"] as? String
                let urlStr = plist["URL"] as? String
                return LinkedAttachment(
                    kind: .localFile,
                    relativePath: relPath,
                    bookmarkData: bookmark,
                    remoteURL: urlStr.flatMap(URL.init(string:))
                )
            }
        }

        return LinkedAttachment(
            kind: .localFile,
            relativePath: base64String.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    public static func makeLocalAttachment(fileURL: URL, relativeTo baseDirectory: URL?) -> LinkedAttachment {
        let standardized = fileURL.standardizedFileURL
        let relPath = relativePathString(from: baseDirectory, to: standardized) ?? standardized.path
        return LinkedAttachment(kind: .localFile, relativePath: relPath)
    }

    /// Extracts attachments into `LinkedAttachment` values and strips all raw attachment fields from `remainingFields`.
    /// Canonical priority: `File` > `Local-Url` > `Bdsk-File-N` > `Pdf`.
    public static func extractAttachments(from fields: [String: String]) -> (attachments: [LinkedAttachment], remainingFields: [String: String]) {
        var remaining = fields
        var attachments: [LinkedAttachment] = []

        // Remove all local-file fields so `Publication.attachments` is the single source of truth.
        let fileField = removeCaseInsensitive("file", from: &remaining)
        let localUrlField = removeCaseInsensitive("local-url", from: &remaining)
        let pdfField = removeCaseInsensitive("pdf", from: &remaining)
        let bdskFileKeys = remaining.keys
            .filter { $0.lowercased().hasPrefix("bdsk-file-") }
            .sorted { numericSuffix($0) < numericSuffix($1) }
        let bdskFileValues = bdskFileKeys.compactMap { remaining.removeValue(forKey: $0) }.filter { !$0.isEmpty }

        let filePaths = parseFileField(fileField)
        if !filePaths.isEmpty {
            attachments.append(contentsOf: filePaths.map { LinkedAttachment(kind: .localFile, relativePath: $0) })
        } else if let local = localUrlField?.trimmingCharacters(in: .whitespacesAndNewlines), !local.isEmpty {
            attachments.append(LinkedAttachment(kind: .localFile, relativePath: local))
        } else if !bdskFileValues.isEmpty {
            attachments.append(contentsOf: bdskFileValues.map(decodeBdskFile))
        } else if let pdf = pdfField?.trimmingCharacters(in: .whitespacesAndNewlines), !pdf.isEmpty {
            attachments.append(LinkedAttachment(kind: .localFile, relativePath: pdf))
        }

        let bdskUrlKeys = remaining.keys
            .filter { $0.lowercased().hasPrefix("bdsk-url-") }
            .sorted { numericSuffix($0) < numericSuffix($1) }
        for key in bdskUrlKeys {
            if let val = remaining.removeValue(forKey: key), let url = URL(string: val.trimmingCharacters(in: .whitespacesAndNewlines)) {
                attachments.append(LinkedAttachment(kind: .remoteURL, remoteURL: url))
            }
        }

        return (attachments, remaining)
    }

    /// Serializes local files exclusively to the canonical `File = {:path:type}` field and remote URLs to `Bdsk-Url-N`.
    public static func injectAttachments(_ attachments: [LinkedAttachment], into fields: [String: String]) -> [String: String] {
        var out = fields
        let localFiles = attachments.filter { $0.kind == .localFile }
        if let encodedFile = encodeFileField(localFiles) {
            out["File"] = encodedFile
        }
        var urlIndex = 1
        for att in attachments where att.kind == .remoteURL {
            if let url = att.remoteURL {
                out["Bdsk-Url-\(urlIndex)"] = url.absoluteString
                urlIndex += 1
            }
        }
        return out
    }

    /// Encodes local attachments into standard JabRef/Zotero `File` syntax (`:escapedPath:type`, `;`-delimited).
    public static func encodeFileField(_ localFiles: [LinkedAttachment]) -> String? {
        let segments: [String] = localFiles.compactMap { att in
            guard let raw = att.relativePath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            let ext = (raw as NSString).pathExtension.lowercased()
            let typeToken = ext.isEmpty ? "file" : ext
            return ":\(escapeFileSegment(raw)):\(typeToken)"
        }
        return segments.isEmpty ? nil : segments.joined(separator: ";")
    }

    /// Escape-aware parser for standard JabRef/Zotero `File = {desc:path:type;...}` fields.
    public static func parseFileField(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        var results: [String] = []
        for segment in splitUnescaped(raw, delimiter: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let parts = splitUnescaped(trimmed, delimiter: ":")
            let extracted: String
            if parts.count >= 3 {
                extracted = parts[1..<(parts.count - 1)].joined(separator: ":")
            } else if parts.count == 2 {
                extracted = parts[1].isEmpty ? parts[0] : parts[1]
            } else {
                extracted = parts[0]
            }
            let path = unescapeFileSegment(extracted).trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty && !results.contains(path) {
                results.append(path)
            }
        }
        return results
    }

    public static func escapeFileSegment(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        for ch in raw {
            switch ch {
            case "\\", ":", ";":
                out.append("\\")
                out.append(ch)
            default:
                out.append(ch)
            }
        }
        return out
    }

    public static func unescapeFileSegment(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        var escaped = false
        for ch in raw {
            if escaped {
                out.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else {
                out.append(ch)
            }
        }
        if escaped { out.append("\\") }
        return out
    }

    private static func splitUnescaped(_ input: String, delimiter: Character) -> [String] {
        var parts: [String] = []
        var current = ""
        var escaped = false
        for ch in input {
            if escaped {
                current.append("\\")
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == delimiter {
                parts.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        parts.append(current)
        return parts
    }

    private static func removeCaseInsensitive(_ lowerKey: String, from dict: inout [String: String]) -> String? {
        guard let match = dict.keys.first(where: { $0.lowercased() == lowerKey }) else { return nil }
        return dict.removeValue(forKey: match)
    }

    private static func numericSuffix(_ key: String) -> Int {
        Int(key.split(separator: "-").last ?? "") ?? Int.max
    }

    public static func relativePathString(from base: URL?, to target: URL) -> String? {
        guard let base else { return nil }
        let baseComps = base.standardizedFileURL.pathComponents
        let targetComps = target.standardizedFileURL.pathComponents
        var common = 0
        while common < baseComps.count && common < targetComps.count && baseComps[common] == targetComps[common] {
            common += 1
        }
        guard common > 0 else { return nil }
        let ups = Array(repeating: "..", count: baseComps.count - common)
        let downs = Array(targetComps[common...])
        let joined = (ups + downs).joined(separator: "/")
        return joined.isEmpty ? target.lastPathComponent : joined
    }
}
