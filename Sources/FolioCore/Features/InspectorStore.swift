import Foundation
import Observation

@MainActor
@Observable
public final class InspectorStore {
    public enum Subject: Equatable {
        case empty
        case single(Publication)
        case multiple([Publication])
    }

    public private(set) var subject: Subject = .empty
    public var draftBibTeX: String = ""
    public var draftError: String? = nil
    public var isDraftDirty: Bool = false

    public var onCommitPublication: ((Publication) -> Void)?

    public init() {}

    public func updateSelection(_ publications: [Publication]) {
        if case .single(let current) = subject, publications == [current] { return }
        if publications.count == 1, let single = publications.first {
            subject = .single(single)
            revertDraft()
        } else {
            subject = publications.isEmpty ? .empty : .multiple(publications)
            draftBibTeX = ""
            draftError = nil
            isDraftDirty = false
        }
    }

    public func revertDraft() {
        guard case .single(let pub) = subject else { return }
        draftBibTeX = (try? pub.formattedBibTeX()) ?? ""
        draftError = nil
        isDraftDirty = false
    }

    public func toggleRead() {
        guard case .single(let pub) = subject else { return }
        updateField("Read", value: pub.isRead ? "" : "1")
    }

    public func updateField(_ name: String, value: String) {
        guard case .single(var pub) = subject else { return }
        pub.setField(name, value: value)
        subject = .single(pub)
        draftBibTeX = (try? pub.formattedBibTeX()) ?? draftBibTeX
        onCommitPublication?(pub)
    }

    public func updateCiteKey(_ newKey: String) {
        guard case .single(var pub) = subject else { return }
        let trimmed = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pub.citeKey = trimmed
        subject = .single(pub)
        draftBibTeX = (try? pub.formattedBibTeX()) ?? draftBibTeX
        onCommitPublication?(pub)
    }

    public func updateEntryType(_ newType: String) {
        guard case .single(var pub) = subject else { return }
        pub.entryType = newType.lowercased()
        subject = .single(pub)
        draftBibTeX = (try? pub.formattedBibTeX()) ?? draftBibTeX
        onCommitPublication?(pub)
    }

    public func commitBibTeXDraft() {
        guard case .single(let original) = subject else { return }
        do {
            let parsed = try FolioCoreBridge.parseDocument(draftBibTeX, format: .bibtex)
            guard let first = parsed.entries.first else {
                draftError = "No valid BibTeX entry found."
                return
            }
            var updated = Publication(from: first, id: original.id)
            // Preserve attachments if user edited metadata without touching Bdsk-File-*
            if updated.attachments.isEmpty && !original.attachments.isEmpty {
                updated.attachments = original.attachments
            }
            draftError = nil
            isDraftDirty = false
            subject = .single(updated)
            onCommitPublication?(updated)
        } catch {
            draftError = error.localizedDescription
        }
    }
}
