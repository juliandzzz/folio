import Foundation

public struct TeXPreviewResult: Sendable {
    public let pdfData: Data
    public let log: String
}

public enum TeXPreviewError: Error, LocalizedError, Sendable {
    case binaryNotFound(String)
    case compilationFailed(log: String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound(let bin): return "Could not locate \(bin). Configure TeX bin path in Settings."
        case .compilationFailed(let log): return "TeX compilation failed:\n\(log.suffix(800))"
        }
    }
}

/// Isolated async `pdflatex` + `bibtex` preview renderer running in an ephemeral temp directory.
public actor TeXPreviewService {
    public static let shared = TeXPreviewService()

    public var texBinDirectory: String = "/Library/TeX/texbin"
    public var bibliographyStyle: String = "abbrv"

    public func configure(texBinDirectory: String, bibliographyStyle: String) {
        self.texBinDirectory = texBinDirectory
        self.bibliographyStyle = bibliographyStyle
    }

    public func renderPreview(for publications: [Publication]) async throws -> TeXPreviewResult {
        let pdflatex = URL(fileURLWithPath: texBinDirectory).appendingPathComponent("pdflatex")
        let bibtex = URL(fileURLWithPath: texBinDirectory).appendingPathComponent("bibtex")
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: pdflatex.path) else {
            throw TeXPreviewError.binaryNotFound(pdflatex.path)
        }
        guard fm.isExecutableFile(atPath: bibtex.path) else {
            throw TeXPreviewError.binaryNotFound(bibtex.path)
        }

        let workDir = fm.temporaryDirectory.appendingPathComponent("folio-tex-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let bibContent = publications.compactMap { try? $0.formattedBibTeX() }.joined(separator: "\n")
        try bibContent.write(to: workDir.appendingPathComponent("preview.bib"), atomically: true, encoding: .utf8)

        let texContent = """
        \\documentclass[11pt]{article}
        \\usepackage[utf8]{inputenc}
        \\usepackage[margin=0.8in]{geometry}
        \\pagestyle{empty}
        \\begin{document}
        \\nocite{*}
        \\bibliographystyle{\(bibliographyStyle)}
        \\bibliography{preview}
        \\end{document}
        """
        try texContent.write(to: workDir.appendingPathComponent("preview.tex"), atomically: true, encoding: .utf8)

        var fullLog = ""
        fullLog += try runProcess(executable: pdflatex, args: ["-interaction=nonstopmode", "preview.tex"], cwd: workDir)
        fullLog += try runProcess(executable: bibtex, args: ["preview"], cwd: workDir)
        fullLog += try runProcess(executable: pdflatex, args: ["-interaction=nonstopmode", "preview.tex"], cwd: workDir)
        fullLog += try runProcess(executable: pdflatex, args: ["-interaction=nonstopmode", "preview.tex"], cwd: workDir)

        let pdfURL = workDir.appendingPathComponent("preview.pdf")
        guard let pdfData = try? Data(contentsOf: pdfURL) else {
            throw TeXPreviewError.compilationFailed(log: fullLog)
        }
        return TeXPreviewResult(pdfData: pdfData, log: fullLog)
    }

    private func runProcess(executable: URL, args: [String], cwd: URL) throws -> String {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        process.currentDirectoryURL = cwd
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(texBinDirectory):/usr/local/bin:/usr/bin:/bin"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 {
            throw TeXPreviewError.compilationFailed(log: output)
        }
        return output
    }
}
