import Foundation

public enum AcademicResolverError: Error, LocalizedError, Sendable {
    case invalidIdentifier(String)
    case httpFailure(Int)
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .invalidIdentifier(let s): return "Could not recognize DOI, arXiv ID, PMID, or URL: \(s)"
        case .httpFailure(let code): return "Academic API returned HTTP \(code)."
        case .emptyResponse: return "No bibliographic metadata found."
        }
    }
}

/// Pure Swift async academic metadata resolver using `URLSession`.
/// Network I/O stays in Swift; HTML/BibTeX/PubMedXML extraction delegates to pure Rust `folio_core`.
public actor AcademicResolver {
    public static let shared = AcademicResolver()

    private let session: URLSession
    private let userAgent = "Folio/0.1 (macOS; Academic Reference Manager)"

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: config)
        }
    }

    // MARK: - Pure Identifier Extraction

    public nonisolated static func extractDOI(from input: String) -> String? {
        let pattern = #"(10\.\d{4,9}/[-._;()/:A-Za-z0-9]+)"#
        guard let range = input.range(of: pattern, options: .regularExpression) else { return nil }
        var doi = String(input[range])
        while let last = doi.last, [".", "/", ";", ")", ","].contains(String(last)) {
            doi.removeLast()
        }
        return doi.isEmpty ? nil : doi
    }

    public nonisolated static func extractArXivID(from input: String) -> String? {
        let pattern = #"(?:arXiv:|arxiv\.org/(?:abs|pdf)/)?(\d{4}\.\d{4,5}(?:v\d+)?|[a-z-]+(?:\.[A-Z]{2})?/\d{7})"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = input as NSString
        guard let match = regex.firstMatch(in: input, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        let r = match.range(at: 1)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r)
    }

    // MARK: - Unified Resolution

    public func resolve(input rawInput: String) async throws -> [Publication] {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AcademicResolverError.invalidIdentifier("") }

        // 1. Direct BibTeX / RIS / Refer paste
        if trimmed.contains("@") && trimmed.contains("{") {
            let parsed = try FolioCoreBridge.parseDocument(trimmed, format: .bibtex)
            if !parsed.entries.isEmpty { return parsed.entries.map { Publication(from: $0) } }
        }
        if trimmed.hasPrefix("TY  -") {
            let parsed = try FolioCoreBridge.parseDocument(trimmed, format: .ris)
            if !parsed.entries.isEmpty { return parsed.entries.map { Publication(from: $0) } }
        }

        // 2. DOI Content Negotiation (Crossref / DataCite)
        if let doi = Self.extractDOI(from: trimmed) {
            return try await resolveDOI(doi)
        }

        // 3. arXiv Official Atom API
        if let arxiv = Self.extractArXivID(from: trimmed) {
            return try await resolveArXiv(arxiv)
        }

        // 4. Generic URL -> URLSession download -> Rust HTML metadata extractor
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return try await resolveWebPage(url)
        }

        throw AcademicResolverError.invalidIdentifier(trimmed)
    }

    public func resolveDOI(_ doi: String) async throws -> [Publication] {
        guard let encoded = doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://doi.org/\(encoded)") else {
            throw AcademicResolverError.invalidIdentifier(doi)
        }
        var req = URLRequest(url: url)
        req.setValue("application/x-bibtex; charset=utf-8", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let text = try await fetchString(req)
        let parsed = try FolioCoreBridge.parseDocument(text, format: .bibtex)
        guard !parsed.entries.isEmpty else { throw AcademicResolverError.emptyResponse }
        return parsed.entries.map { Publication(from: $0) }
    }

    public func resolveArXiv(_ arxivID: String) async throws -> [Publication] {
        guard let url = URL(string: "https://export.arxiv.org/api/query?id_list=\(arxivID)") else {
            throw AcademicResolverError.invalidIdentifier(arxivID)
        }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let xml = try await fetchString(req)
        return Self.parseArXivAtomXML(xml, arxivID: arxivID)
    }

    public func resolvePubMed(pmid: String) async throws -> [Publication] {
        let clean = pmid.filter(\.isNumber)
        guard !clean.isEmpty, let url = URL(string: "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=pubmed&id=\(clean)&retmode=xml") else {
            throw AcademicResolverError.invalidIdentifier(pmid)
        }
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let xml = try await fetchString(req)
        let parsed = try FolioCoreBridge.parsePubMedXML(xml)
        guard !parsed.entries.isEmpty else { throw AcademicResolverError.emptyResponse }
        return parsed.entries.map { Publication(from: $0) }
    }

    public func resolveWebPage(_ url: URL) async throws -> [Publication] {
        var req = URLRequest(url: url)
        req.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let html = try await fetchString(req)
        let entries = try FolioCoreBridge.extractHTMLMetadata(html)
        guard !entries.isEmpty else { throw AcademicResolverError.emptyResponse }
        return entries.map { Publication(from: $0) }
    }

    public nonisolated static func parseArXivAtomXML(_ xml: String, arxivID: String) -> [Publication] {
        func firstTag(_ tag: String, in text: String) -> String? {
            let pattern = "<(?:[A-Za-z0-9_]+:)?\(tag)[^>]*>([\\s\\S]*?)</(?:[A-Za-z0-9_]+:)?\(tag)>"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
            let ns = text as NSString
            guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
            return ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let entry = firstTag("entry", in: xml) ?? xml
        let title = firstTag("title", in: entry)?.replacingOccurrences(of: "\n", with: " ") ?? "Untitled"
        let abstract = firstTag("summary", in: entry)?.replacingOccurrences(of: "\n", with: " ") ?? ""
        let year = firstTag("published", in: entry).map { String($0.prefix(4)) } ?? ""

        var authors: [String] = []
        let authorPattern = "<(?:[A-Za-z0-9_]+:)?author[^>]*>[\\s\\S]*?<(?:[A-Za-z0-9_]+:)?name[^>]*>([\\s\\S]*?)</(?:[A-Za-z0-9_]+:)?name>[\\s\\S]*?</(?:[A-Za-z0-9_]+:)?author>"
        if let regex = try? NSRegularExpression(pattern: authorPattern, options: [.dotMatchesLineSeparators]) {
            let ns = entry as NSString
            for m in regex.matches(in: entry, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
                authors.append(ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        var fields: [String: String] = [
            "Title": title,
            "Author": authors.isEmpty ? "Unknown" : authors.joined(separator: " and "),
            "Eprint": arxivID,
            "ArchivePrefix": "arXiv",
            "Url": "https://arxiv.org/abs/\(arxivID)",
        ]
        if !year.isEmpty { fields["Year"] = year }
        if !abstract.isEmpty { fields["Abstract"] = abstract }
        let key = "arxiv:" + arxivID.replacingOccurrences(of: "/", with: ".")
        return [Publication(entryType: "article", citeKey: key, fields: fields)]
    }

    private func fetchString(_ request: URLRequest) async throws -> String {
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AcademicResolverError.httpFailure(http.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AcademicResolverError.emptyResponse
        }
        return text
    }
}
