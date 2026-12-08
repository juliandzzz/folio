import Foundation

/// Parses and renders BibDesk-compatible format strings used by Cite Key generation and AutoFile.
/// Supports `%a<n>`, `%A<n>`, `%Y` (4-digit year), `%y` (2-digit year), `%T<n>` (title words),
/// `%t<n>` (short title), `%k` (cite key), `%e` (file extension), and unique specifiers
/// `%u<n>` (lowercase letters), `%U<n>` (uppercase letters), `%n<n>` (digits).
public enum BibDeskFormatParser {
    public enum Mode: Sendable {
        case citeKey
        case localFile
    }

    private struct UniqueSpec {
        enum Kind {
            case lowercaseLetters
            case uppercaseLetters
            case digits
        }
        let kind: Kind
        let minLength: Int

        var alphabet: [Character] {
            switch kind {
            case .lowercaseLetters: return Array("abcdefghijklmnopqrstuvwxyz")
            case .uppercaseLetters: return Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
            case .digits: return Array("0123456789")
            }
        }

        func token(forIndex index: Int) -> String {
            let chars = alphabet
            let base = chars.count
            if minLength == 0 {
                if index == 0 { return "" }
                // 1-based for %n0 / %u0 so first collision produces "1" or "a"
                return encode(index: kind == .digits ? index : index - 1, chars: chars, minDigits: 1, zeroBasedFirst: kind != .digits)
            }
            return encode(index: index, chars: chars, minDigits: minLength, zeroBasedFirst: true)
        }

        private func encode(index: Int, chars: [Character], minDigits: Int, zeroBasedFirst: Bool) -> String {
            let base = chars.count
            if !zeroBasedFirst {
                // Standard decimal representation for %n0 collisions (1, 2, ..., 9, 10, ...)
                return String(index)
            }
            var value = index
            var out: [Character] = []
            repeat {
                out.append(chars[value % base])
                value /= base
            } while value > 0
            while out.count < minDigits {
                out.append(chars[0])
            }
            return String(out.reversed())
        }
    }

    public static func render(
        format: String,
        for pub: Publication,
        mode: Mode,
        sourceExtension: String = "",
        lowercase: Bool = false,
        isCollision: (String) -> Bool = { _ in false }
    ) -> String {
        var prefix = ""
        var suffix = ""
        var uniqueSpec: UniqueSpec?
        let chars = Array(format)
        var i = 0

        func append(_ text: String) {
            if uniqueSpec == nil {
                prefix += text
            } else {
                suffix += text
            }
        }

        func scanOptionalCount() -> Int? {
            var digits = ""
            while i < chars.count, chars[i].isASCII, chars[i].isNumber {
                digits.append(chars[i])
                i += 1
            }
            return digits.isEmpty ? nil : Int(digits)
        }

        while i < chars.count {
            let ch = chars[i]
            guard ch == "%", i + 1 < chars.count else {
                append(String(ch))
                i += 1
                continue
            }
            i += 1
            let spec = chars[i]
            i += 1

            switch spec {
            case "%":
                append("%")
            case "a", "A", "p", "P":
                let count = scanOptionalCount() ?? 1
                append(authorToken(for: pub, maxAuthors: count, mode: mode))
            case "Y":
                append(yearToken(for: pub, fourDigit: true, mode: mode))
            case "y":
                append(yearToken(for: pub, fourDigit: false, mode: mode))
            case "T":
                let maxWords = scanOptionalCount() ?? 0
                append(titleWordsToken(for: pub, maxSignificantWords: maxWords, mode: mode))
            case "t":
                let limit = scanOptionalCount()
                append(shortTitleToken(for: pub, charLimit: limit, mode: mode))
            case "k":
                let raw = pub.citeKey.isEmpty ? "Untitled" : pub.citeKey
                append(mode == .localFile ? sanitizePathComponent(raw) : sanitizeCiteKeyToken(raw))
            case "e":
                if !sourceExtension.isEmpty {
                    append(sourceExtension.hasPrefix(".") ? sourceExtension : ".\(sourceExtension)")
                }
            case "u":
                let minLen = scanOptionalCount() ?? 1
                if uniqueSpec == nil {
                    uniqueSpec = UniqueSpec(kind: .lowercaseLetters, minLength: minLen)
                }
            case "U":
                let minLen = scanOptionalCount() ?? 1
                if uniqueSpec == nil {
                    uniqueSpec = UniqueSpec(kind: .uppercaseLetters, minLength: minLen)
                }
            case "n":
                let minLen = scanOptionalCount() ?? 1
                if uniqueSpec == nil {
                    uniqueSpec = UniqueSpec(kind: .digits, minLength: minLen)
                }
            default:
                append("%\(spec)")
            }
        }

        if let u = uniqueSpec {
            for idx in 0..<10_000 {
                let raw = prefix + u.token(forIndex: idx) + suffix
                let candidate = lowercase ? raw.lowercased() : raw
                if !isCollision(candidate) {
                    return candidate
                }
            }
        }

        var base = prefix + suffix
        if base.isEmpty {
            base = mode == .citeKey ? "ref\(yearToken(for: pub, fourDigit: true, mode: mode))" : "Untitled"
        }
        if lowercase { base = base.lowercased() }
        if !isCollision(base) { return base }

        if mode == .citeKey {
            for letter in "abcdefghij" {
                let candidate = "\(base)\(letter)"
                if !isCollision(candidate) { return candidate }
            }
            var n = 2
            while isCollision("\(base)\(n)") { n += 1 }
            return "\(base)\(n)"
        } else {
            let ns = base as NSString
            let ext = ns.pathExtension
            let stem = ext.isEmpty ? base : ns.deletingPathExtension
            var n = 2
            while true {
                let candidate = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
                if !isCollision(candidate) { return candidate }
                n += 1
            }
        }
    }

    // MARK: - Token Builders

    private static func authorToken(for pub: Publication, maxAuthors: Int, mode: Mode) -> String {
        var surnames: [String] = []
        if !pub.authors.isEmpty {
            let slice = maxAuthors == 0 ? Array(pub.authors) : Array(pub.authors.prefix(maxAuthors))
            surnames = slice.map { author in
                let raw = author.last.isEmpty ? author.displayName : author.last
                return mode == .localFile ? sanitizePathComponent(raw) : sanitizeCiteKeyToken(raw)
            }.filter { !$0.isEmpty }
        } else if !pub.authorSummary.isEmpty {
            let firstChunk = pub.authorSummary.split(separator: ",").first.map(String.init)
                ?? pub.authorSummary.split(separator: " ").last.map(String.init)
                ?? ""
            let clean = mode == .localFile ? sanitizePathComponent(firstChunk) : sanitizeCiteKeyToken(firstChunk)
            if !clean.isEmpty { surnames = [clean] }
        }
        if surnames.isEmpty {
            return mode == .localFile ? "Unknown" : "Ref"
        }
        return surnames.joined(separator: mode == .localFile ? "-" : "")
    }

    private static func yearToken(for pub: Publication, fourDigit: Bool, mode: Mode) -> String {
        let digits = String(pub.year.filter(\.isNumber))
        guard !digits.isEmpty else {
            return mode == .localFile ? "Undated" : "nd"
        }
        let full = String(digits.prefix(4))
        if fourDigit || full.count < 4 {
            return full
        }
        return String(full.suffix(2))
    }

    /// Matches BibDesk `BDSKFormatParser` `%T<n>`: includes words in order until `n` words with `length > 3` are collected.
    private static func titleWordsToken(for pub: Publication, maxSignificantWords: Int, mode: Mode) -> String {
        let rawWords = pub.displayTitle
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard !rawWords.isEmpty else { return mode == .localFile ? "Untitled" : "work" }
        var remaining = maxSignificantWords == 0 ? rawWords.count : maxSignificantWords
        var collected: [String] = []
        for rawWord in rawWords where remaining > 0 {
            let clean = mode == .localFile
                ? sanitizePathComponent(rawWord.replacingOccurrences(of: "/", with: "-"))
                : sanitizeCiteKeyToken(rawWord)
            guard !clean.isEmpty else { continue }
            collected.append(clean)
            if clean.count > 3 {
                remaining -= 1
            }
        }
        if collected.isEmpty { return mode == .localFile ? "Untitled" : "work" }
        return collected.joined(separator: mode == .localFile ? " " : "")
    }

    private static func shortTitleToken(for pub: Publication, charLimit: Int?, mode: Mode) -> String {
        if let charLimit, charLimit > 0 {
            let clean = mode == .localFile ? sanitizePathComponent(pub.displayTitle) : sanitizeCiteKeyToken(pub.displayTitle)
            return String(clean.prefix(charLimit))
        }
        if mode == .localFile {
            return sanitizePathComponent(String(pub.displayTitle.prefix(48)))
        }
        let stopWords: Set<String> = ["the", "a", "an", "of", "on", "in", "for", "to", "and", "with", "via"]
        let rawTitleWord = pub.displayTitle
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .first { !stopWords.contains($0.lowercased()) && $0.count >= 3 } ?? "work"
        return sanitizeCiteKeyToken(rawTitleWord)
    }

    public static func sanitizeCiteKeyToken(_ raw: String) -> String {
        let folded = raw.folding(options: [.diacriticInsensitive], locale: .init(identifier: "en_US_POSIX"))
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    public static func sanitizePathComponent(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?*\"<>|")
        let cleaned = raw.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Untitled" : cleaned
    }
}
