import Cocoa
import QuickLookThumbnailing

final class FolioThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let snippet = ((try? String(contentsOf: request.fileURL, encoding: .utf8)) ?? "").prefix(1200)
        let size = request.maximumSize
        let reply = QLThumbnailReply(contextSize: size, currentContextDrawing: {
            NSColor.textBackgroundColor.setFill()
            NSRect(origin: .zero, size: size).fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: max(7, size.width / 36), weight: .regular),
                .foregroundColor: NSColor.labelColor,
            ]
            NSString(string: String(snippet)).draw(in: NSRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8), withAttributes: attrs)
            return true
        })
        handler(reply, nil)
    }
}
