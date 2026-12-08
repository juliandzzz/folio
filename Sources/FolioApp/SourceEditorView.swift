import Cocoa
import SwiftUI

/// AppKit TextKit 2 `NSTextView` leaf for editing raw BibTeX with lightweight syntax highlighting.
/// Preserves selection, scroll position, IME, and native Find Bar without resetting text storage.
public struct BibTeXSourceEditor: NSViewRepresentable {
    @Binding public var text: String
    public var onEditingChanged: () -> Void

    public init(text: Binding<String>, onEditingChanged: @escaping () -> Void = {}) {
        self._text = text
        self.onEditingChanged = onEditingChanged
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.drawsBackground = false
        tv.delegate = context.coordinator
        tv.string = text
        context.coordinator.applyHighlighting(to: tv)
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.string != text {
            let selected = tv.selectedRanges
            tv.string = text
            context.coordinator.applyHighlighting(to: tv)
            tv.selectedRanges = selected
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: BibTeXSourceEditor
        init(parent: BibTeXSourceEditor) { self.parent = parent }

        public func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
            parent.onEditingChanged()
            applyHighlighting(to: tv)
        }

        func applyHighlighting(to tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            let full = tv.string
            let fullRange = NSRange(location: 0, length: (full as NSString).length)
            storage.beginEditing()
            storage.addAttributes([
                .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular),
                .foregroundColor: NSColor.labelColor,
            ], range: fullRange)

            highlight(pattern: #"@[A-Za-z]+"#, color: .systemPurple, weight: .semibold, in: full, storage: storage)
            highlight(pattern: #"(?m)^\s*[A-Za-z0-9_-]+(?=\s*=)"#, color: .systemBlue, weight: .medium, in: full, storage: storage)
            highlight(pattern: #"(?m)%.*$"#, color: .secondaryLabelColor, weight: .regular, in: full, storage: storage)
            storage.endEditing()
        }

        private func highlight(pattern: String, color: NSColor, weight: NSFont.Weight, in text: String, storage: NSTextStorage) {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            let range = NSRange(location: 0, length: (text as NSString).length)
            for m in regex.matches(in: text, range: range) {
                storage.addAttributes([
                    .foregroundColor: color,
                    .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: weight),
                ], range: m.range)
            }
        }
    }
}
