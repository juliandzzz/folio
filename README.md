# Folio

Native macOS 27 BibTeX reference manager (Swift 6 + Rust) as a modern alternative to BibDesk for plain-.bib libraries.

**Status:** `v0.1.1` (early alpha) · **Platform:** macOS 27.0+ (`arm64` Apple Silicon only, ad-hoc signed) · **License:** [MITNC-1.0](LICENSE) (MIT-style terms excluding Anthropic, PBC)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/folio-main-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/folio-main-light.png">
  <img alt="Folio main window on macOS 27 showing the three-pane sidebar, BibTeX publications list, and metadata inspector" src="docs/assets/folio-main-light.png">
</picture>

*Three-pane macOS 27 workspace: AppKit `NSOutlineView` sidebar (Smart Groups & Keywords), `NSTableView` publications list with TeX-to-Unicode display, and SwiftUI Inspector with LaTeX/Typst/BibTeX copy buttons.*

## Install & Run

### Prebuilt macOS App (Apple Silicon)

Download `Folio-0.1.1-macOS-arm64.zip` and `Folio-0.1.1-macOS-arm64.zip.sha256` from [GitHub Releases](https://github.com/juliandzzz/folio/releases/latest), verify the checksum, and unzip into `/Applications`:

```bash
shasum -a 256 -c Folio-0.1.1-macOS-arm64.zip.sha256
unzip Folio-0.1.1-macOS-arm64.zip -d /Applications
xattr -dr com.apple.quarantine /Applications/Folio.app
open -a /Applications/Folio.app path/to/library.bib
```

Release archives are ad-hoc signed, not Apple-notarized. Clearing `com.apple.quarantine` bypasses macOS Gatekeeper—verify the checksum first, or build from source below.

### Build from Source

Requires macOS 27.0+, Xcode 27.2+ (Swift 6), and a Rust toolchain (`cargo`).

```bash
# Run Rust and Swift test suites
(cd crates/folio-core && cargo test)
swift test

# Build and launch Folio.app
./build.sh --release --run
```

`./build.sh` supports `-R`/`--release`, `-d`/`--debug`, `-r`/`--run`, and an optional `.bib` file argument. To bundle the embedded QuickLook Preview and Thumbnail extensions as well, generate `Folio.xcodeproj` from [`project.yml`](project.yml) via `xcodegen generate` and build the `Folio` scheme with `xcodebuild`.

## How Folio Compares

| Tool | Storage authority | Platform | Better fit when you need |
| --- | --- | --- | --- |
| **Folio** | Plain `.bib` (UI view state in optional `.bibdesk`; rebuildable FTS5 cache) | macOS 27+ (`arm64`) | Native macOS 27 AppKit/SwiftUI UI, local full-text search across entries and PDF notes, BibDesk `.bib`/group/token interop, Verso & Skim notes, Shortcuts (`AppIntents`) |
| **BibDesk** | Plain `.bib` | macOS (broad OS + Intel support) | Older macOS or Intel Macs, AppleScript workflows, Z39.50/Web Groups, custom RTF/HTML export templates, long-established BibDesk feature coverage |
| **Zotero** | SQLite + optional cloud sync | macOS, Windows, Linux, iOS | Cloud sync, shared group libraries, browser capture extensions, Word/Google Docs citation plugins |
| **JabRef** | Plain `.bib` | macOS, Windows, Linux (JVM) | Cross-platform `.bib` editing outside macOS |

## When NOT to Use Folio

- **Older macOS, Intel Macs, Windows, or Linux:** Folio sets `LSMinimumSystemVersion` to `27.0` and builds for `arm64` only.
- **Cloud sync, team libraries, or Word/Google Docs plugins:** Folio operates strictly on local `.bib` files and has no cloud backend, browser extension, or word-processor integration (use Zotero).
- **Classic BibDesk AppleScript, Web Groups, or RTF templates:** Folio has no AppleScript dictionary, Z39.50/Web Group scrapers, or export template engine (it provides two Shortcuts actions via `AppIntents` instead).
- **Notarized binaries or OSI open-source license requirements:** Releases are ad-hoc signed and licensed under source-available [MITNC-1.0](LICENSE) (not an OSI-approved license).

## Architecture & BibDesk Compatibility

Folio edits existing BibDesk `.bib` files in place without migrating them into a database. Because this is `v0.1.1` alpha and writes directly to your `.bib` file on save, keep your bibliography under Git or regular backups.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/architecture-light.svg">
  <img alt="Folio three-layer architecture diagram showing on-disk .bib authority, Rust folio-core engine over C ABI, and Swift 6 macOS 27 AppKit and SwiftUI shell" src="docs/assets/architecture-light.svg">
</picture>

*Bibliographic data lives solely in the plain `.bib` file; the optional `.bibdesk` sidecar stores UI sort/view state, the SQLite FTS5 index is rebuilt automatically if deleted, and [`FolioCoreBridge.swift`](Sources/FolioCore/FolioCoreBridge.swift) is the single C FFI boundary.*

| Area | Implemented behavior |
| --- | --- |
| `.bib` & groups | Preserves entries, `@string` macros, `@preamble`, `crossref` inheritance, BibDesk `@comment` static/smart groups, and stores local PDFs canonically in `File = {:path:type}` (migrating legacy `Local-Url` / `Bdsk-File-*`) |
| Format tokens | Supports BibDesk-style Cite Key tokens (`%a<n>`, `%Y`, `%y`, `%T<n>`, `%t`, `%u<n>`, `%U<n>`, `%n<n>`) and AutoFile path tokens (`%k`, `%e`) with collision handling |
| Metadata & PDFs | Metadata lookup via DOI, arXiv, OpenAlex, DBLP, and PubMed (public endpoints; requires network); reads Verso and Skim extended-attribute PDF notes (`net_sourceforge_skim-app_text_notes`) for Inspector display and search |
| Citation & TeX | Copy as LaTeX (custom command, brackets, `~`, split cites), Typst, Markdown, Plain, or BibTeX; optional local `pdflatex` / `bibtex` preview |

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/folio-settings-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/folio-settings-light.png">
  <img alt="Folio Settings window on macOS 27 showing sidebar preference panes and live Cite Key format preview" src="docs/assets/folio-settings-light.png" width="720">
</picture>

*Split-sidebar Settings with BibDesk-style Cite Key and AutoFile format tokens, live previews, TeX preview configuration, and Verso/Skim PDF reader detection.*

## Further Reading

- [AGENTS.md](AGENTS.md) — module dependency DAG, C FFI boundary rules, and architectural invariants.
- [project.yml](project.yml) & [build.sh](build.sh) — XcodeGen bundle packaging (with QuickLook extensions) vs. standalone SwiftPM build script.
- [GitHub Releases](https://github.com/juliandzzz/folio/releases) — prebuilt Apple Silicon `.zip` archives and SHA-256 checksums.

## License

MIT + NO CLAUDE License (`MITNC-1.0`). See [LICENSE](LICENSE).
