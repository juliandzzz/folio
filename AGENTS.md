# Folio Architecture Map

Clean-room Swift 6 + Rust macOS 27 BibTeX reference manager. Zero Objective-C runtime swizzling, zero KVC/KVO, zero `NSObject` domain models, zero `NSViewRepresentable` table sandwiches.

## Module Dependency DAG

- `crates/folio-core/` (Rust `staticlib` + `rlib`): Zero-copy BibTeX/author/RIS/Refer/Medline/PubMedXML/HTML parsers, bulk BibTeX formatter, PHF TeX<->Unicode transcoder, SQLite FTS5 incremental search index, C ABI (`build.rs` generates `Sources/CFolioCore/include/folio_core.h`). Pure compute only — zero network crates.
- `Sources/CFolioCore/`: Thin C modulemap exposing `folio_core.h` to Swift.
- `Sources/FolioCore/`: Pure Foundation Swift 6 domain engine (no AppKit/SwiftUI). Single FFI facade (`FolioCoreBridge`), immutable `Sendable` models (`Publication`, `LibraryDocumentModel`, `BdskFileCodec`, `SidecarCodec`), unidirectional `@Observable @MainActor` stores (`LibraryStore`, `GroupTreeStore`, `InspectorStore`), and async services (`AcademicResolver`, `SkimNotesReader`, `CitationFormatter`, `AutoFiler`, `TeXPreviewService`).
- `Sources/FolioApp/`: Native AppKit document/window shell (`NSDocument`, `NSWindowController`, `NSSplitViewController`, `NSToolbar` + `NSSearchToolbarItem`, `NSOutlineView` sidebar, `NSTableView` main list, TextKit 2 `NSTextView` source editor, `PDFView`) + SwiftUI islands (`InspectorView` with Liquid Glass floating PDF controls, `ImportSheetView`, `SettingsView`) + `AppIntents`.
- `Sources/FolioQuickLookPreview/` & `Sources/FolioQuickLookThumbnails/`: macOS QuickLook extensions (packaged via `project.yml` / XcodeGen).

## Architectural Invariants

- **Plain `.bib` is sole authority**: SQLite FTS5 is a disposable derived index; `.bibdesk` sidecar is an optional companion verified by SHA-256 fingerprint.
- **Single FFI boundary**: Only `FolioCoreBridge.swift` imports `CFolioCore`. Borrowed `CBibSlice` pointers never escape their owning handle scope or cross `await`.
- **AppKit owns chrome & high-density views**: Window, toolbar, three-pane split, `NSOutlineView` sidebar, `NSTableView` publications browser, TextKit 2 editor, and `PDFView` are direct AppKit views. SwiftUI is confined to inspector forms, settings, sheets, and floating Liquid Glass overlays.
- **Canonical attachments & BibDesk interoperability**: Local files serialize canonically to plain-text `File = {:path:type}` (with legacy import from `Local-Url`, `Bdsk-File-*`, and `Pdf`); `Bdsk-Url-*`, `@string` macros, `@preamble`, crossref inheritance, comments, and unknown fields roundtrip without silent data loss.
- **Verification commands**: `(cd crates/folio-core && cargo test)`, `swift test`, `./build.sh`.
