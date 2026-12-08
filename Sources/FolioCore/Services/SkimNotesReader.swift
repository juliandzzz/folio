import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Reads Verso / Skim PDF annotations from macOS extended attributes, `.skim` sidecars, and `.pdfd` bundles.
/// Fully compatible with Verso (`io.verso.app`) and classic Skim xattr format.
public enum SkimNotesReader {
    public static let notesAttribute = "net_sourceforge_skim-app_notes"
    public static let textNotesAttribute = "net_sourceforge_skim-app_text_notes"

    public static func readPlainTextNotes(at url: URL) -> String? {
        if url.pathExtension.lowercased() == "pdfd" {
            let txt = url.appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension("txt")
            if let content = try? String(contentsOf: txt, encoding: .utf8), !content.isEmpty {
                return content
            }
        }
        if let data = readExtendedAttribute(url: url, name: textNotesAttribute),
           let text = String(data: data, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return text
        }
        let sidecarTxt = url.deletingPathExtension().appendingPathExtension("txt")
        if let text = try? String(contentsOf: sidecarTxt, encoding: .utf8), !text.isEmpty {
            return text
        }
        return nil
    }

    public static func hasSkimNotes(at url: URL) -> Bool {
        if url.pathExtension.lowercased() == "pdfd" {
            let skimFile = url.appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension("skim")
            return FileManager.default.fileExists(atPath: skimFile.path)
        }
        if hasExtendedAttribute(url: url, name: notesAttribute) { return true }
        let sidecar = url.deletingPathExtension().appendingPathExtension("skim")
        return FileManager.default.fileExists(atPath: sidecar.path)
    }

    private static func hasExtendedAttribute(url: URL, name: String) -> Bool {
        #if canImport(Darwin)
        return url.path.withCString { pathPtr in
            name.withCString { namePtr in
                getxattr(pathPtr, namePtr, nil, 0, 0, 0) > 0
            }
        }
        #else
        return false
        #endif
    }

    private static func readExtendedAttribute(url: URL, name: String) -> Data? {
        #if canImport(Darwin)
        let size = url.path.withCString { pathPtr in
            name.withCString { namePtr in
                getxattr(pathPtr, namePtr, nil, 0, 0, 0)
            }
        }
        guard size > 0 else { return nil }
        var buffer = Data(count: size)
        let read = buffer.withUnsafeMutableBytes { bytes in
            url.path.withCString { pathPtr in
                name.withCString { namePtr in
                    getxattr(pathPtr, namePtr, bytes.baseAddress, size, 0, 0)
                }
            }
        }
        guard read >= 0 else { return nil }
        buffer.count = read
        return buffer
        #else
        return nil
        #endif
    }

    /// Locates `Verso.app` (preferred) or `Skim.app` for opening PDFs with native annotation support.
    public static func preferredSkimApplicationURL() -> URL? {
        let fm = FileManager.default
        let candidates = [
            "/Applications/Verso.app",
            NSHomeDirectory() + "/Applications/Verso.app",
            "/Applications/Skim.app",
            NSHomeDirectory() + "/Applications/Skim.app",
            NSHomeDirectory() + "/projects/Verso/build/release/Verso.app",
            NSHomeDirectory() + "/projects/Verso/build/debug/Verso.app",
        ]
        for path in candidates where fm.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    /// User-facing name of the configured or auto-detected PDF reader (e.g. `Verso`, `Skim`).
    public static func preferredPDFReaderName(customPath: String = "") -> String {
        let url = !customPath.isEmpty ? URL(fileURLWithPath: customPath) : preferredSkimApplicationURL()
        guard let url else { return "PDF" }
        let name = url.deletingPathExtension().lastPathComponent
        return name.isEmpty ? "PDF" : name
    }

    /// Writes plain-text Skim notes extended attribute (useful for tests and sync helpers).
    @discardableResult
    public static func writePlainTextNotes(_ text: String, to url: URL) -> Bool {
        #if canImport(Darwin)
        let data = Data(text.utf8)
        let rc = data.withUnsafeBytes { bytes in
            url.path.withCString { pathPtr in
                textNotesAttribute.withCString { namePtr in
                    setxattr(pathPtr, namePtr, bytes.baseAddress, data.count, 0, 0)
                }
            }
        }
        return rc == 0
        #else
        return false
        #endif
    }
}
