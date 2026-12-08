import SwiftUI
import FolioCore

@MainActor
public struct ImportSheetView: View {
    public let onImport: ([Publication]) -> Void
    public let onCancel: () -> Void

    @State private var inputText = ""
    @State private var isLoading = false
    @State private var errorText: String? = nil

    public init(onImport: @escaping ([Publication]) -> Void, onCancel: @escaping () -> Void) {
        self.onImport = onImport
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import Publication")
                .font(.title3.weight(.semibold))
            Text("Paste a DOI, arXiv ID, paper URL, BibTeX, or RIS record.")
                .font(.callout)
                .foregroundStyle(.secondary)

            TextEditor(text: $inputText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 130)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))

            if let err = errorText {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Cancel", role: .cancel) { onCancel() }
                Spacer()
                if isLoading {
                    ProgressView().controlSize(.small)
                }
                Button("Import") { runImport() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(isLoading || inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func runImport() {
        isLoading = true
        errorText = nil
        let raw = inputText
        Task {
            do {
                let pubs = try await AcademicResolver.shared.resolve(input: raw)
                onImport(pubs)
            } catch {
                errorText = error.localizedDescription
            }
            isLoading = false
        }
    }
}
