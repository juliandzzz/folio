import Cocoa
import Quartz
import UniformTypeIdentifiers

final class FolioPreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let raw = (try? String(contentsOf: request.fileURL, encoding: .utf8))
            ?? (try? String(contentsOf: request.fileURL, encoding: .isoLatin1))
            ?? ""
        let previewText = String(raw.prefix(64_000))
        return QLPreviewReply(dataOfContentType: .plainText, contentSize: CGSize(width: 720, height: 900)) { _ in
            Data(previewText.utf8)
        }
    }
}
