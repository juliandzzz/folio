import Foundation

public enum AutoFileError: Error, LocalizedError, Sendable {
    case sourceMissing(URL)
    case invalidDestination(String)

    public var errorDescription: String? {
        switch self {
        case .sourceMissing(let url): return "Attachment does not exist at \(url.path)."
        case .invalidDestination(let path): return "Invalid AutoFile destination: \(path)"
        }
    }
}

/// Safely files PDF attachments into a papers directory using a BibDesk-compatible format pattern.
/// Supported tokens: `%a<n>` (authors), `%Y`/`%y` (year), `%T<n>` (title words), `%t` (short title), `%k` (citeKey), `%n<n>`/`%u<n>` (unique), `%e` (extension).
public enum AutoFiler {
    public static let defaultFormat = "%Y/%k%e"

    public static func proposedRelativePath(
        for pub: Publication,
        sourceExtension: String,
        format: String = defaultFormat,
        lowercase: Bool = false,
        isOccupied: (String) -> Bool = { _ in false }
    ) -> String {
        BibDeskFormatParser.render(
            format: format,
            for: pub,
            mode: .localFile,
            sourceExtension: sourceExtension,
            lowercase: lowercase,
            isCollision: isOccupied
        )
    }

    public static func fileAttachment(
        at sourceURL: URL,
        for pub: Publication,
        papersDirectory: URL,
        format: String = defaultFormat,
        lowercase: Bool = false,
        move: Bool = true
    ) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw AutoFileError.sourceMissing(sourceURL)
        }
        let standardizedSource = sourceURL.standardizedFileURL
        let standardizedRoot = papersDirectory.standardizedFileURL
        let rel = proposedRelativePath(
            for: pub,
            sourceExtension: sourceURL.pathExtension,
            format: format,
            lowercase: lowercase,
            isOccupied: { candidateRel in
                let candidateURL = standardizedRoot.appendingPathComponent(candidateRel).standardizedFileURL
                return candidateURL != standardizedSource && fm.fileExists(atPath: candidateURL.path)
            }
        )
        let dest = standardizedRoot.appendingPathComponent(rel).standardizedFileURL
        guard dest.path.hasPrefix(standardizedRoot.path) else {
            throw AutoFileError.invalidDestination(dest.path)
        }
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if standardizedSource == dest { return dest }
        if move {
            try fm.moveItem(at: sourceURL, to: dest)
        } else {
            try fm.copyItem(at: sourceURL, to: dest)
        }
        return dest
    }
}
