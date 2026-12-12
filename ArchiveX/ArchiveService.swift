import Foundation
import ZIPFoundation
import LibArchive

enum ArchiveServiceError: LocalizedError {
    case unsupportedFormat(String)
    case encryptedArchive
    case invalidSelection
    case outputExists
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let format):
            return "ArchiveX does not currently have an extraction engine for \(format)."
        case .encryptedArchive:
            return "This archive contains encrypted entries. Password-protected archive extraction is not enabled in this build."
        case .invalidSelection:
            return "Select at least one file or folder."
        case .outputExists:
            return "An item with that name already exists. Choose another name."
        case .operationFailed(let detail):
            return detail
        }
    }
}

struct ArchiveService {
    private let fileManager = FileManager.default

    // These are the formats enabled in the bundled libarchive build. This list is
    // intentionally narrower than the catalog: recognition never implies support.
    private let readableExtensions: Set<String> = [
        "zip", "7z", "tar", "tgz", "tar.gz", "cab", "cpio", "iso",
        "lha", "lzh", "rar", "deb", "rpm", "jar", "xiso", "zar"
    ]

    func extract(from archiveURL: URL, to destinationURL: URL) throws {
        let ext = normalizedExtension(for: archiveURL)
        if ext == "iso" || ext == "xiso", let xboxReader = try? XDVDFSReader(url: archiveURL) {
            do {
                try xboxReader.extract(to: destinationURL)
                return
            } catch {
                try? fileManager.removeItem(at: destinationURL)
                throw error
            }
        }
        if ext == "zar" {
            do {
                try ZarArchiveService.extract(archiveURL, to: destinationURL)
                return
            } catch {
                try? fileManager.removeItem(at: destinationURL)
                throw error
            }
        }
        guard readableExtensions.contains(ext) else {
            throw ArchiveServiceError.unsupportedFormat(".\(ext)")
        }

        do {
            let reader = ArchiveReader()
            let entries = try reader.entries(at: archiveURL)
            if entries.contains(where: { $0.isDataEncrypted || $0.isMetadataEncrypted }) {
                throw ArchiveServiceError.encryptedArchive
            }

            try fileManager.createDirectory(at: destinationURL, withIntermediateDirectories: true)
            try reader.extract(
                archiveURL,
                to: destinationURL,
                options: [.safeWrites],
                permissionMode: .normalized
            )
        } catch let error as ArchiveServiceError {
            try? fileManager.removeItem(at: destinationURL)
            throw error
        } catch {
            try? fileManager.removeItem(at: destinationURL)
            throw ArchiveServiceError.operationFailed(
                "Extraction failed. The file may be damaged, encrypted, incomplete, or use a variant not supported by the bundled engine. Details: \(error.localizedDescription)"
            )
        }
    }


    /// Extract one or more Xbox XISO images. ZIP files are opened in a temporary
    /// staging folder and their contained .iso/.xiso files are processed without
    /// changing the imported source archive.
    func extractXboxImages(from sources: [URL], to outputDirectory: URL,
                           skipSystemUpdate: Bool = false,
                           progress: ((String, Int, Int) -> Void)? = nil) throws -> [URL] {
        guard !sources.isEmpty else { throw ArchiveServiceError.invalidSelection }
        try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        var outputs: [URL] = []

        do {
            for source in sources {
                let ext = normalizedExtension(for: source)
                var candidates: [URL] = []
                var staging: URL?
                if ext == "zip" {
                    let temporary = fileManager.temporaryDirectory.appendingPathComponent("ArchiveX-XISO-\(UUID().uuidString)", isDirectory: true)
                    staging = temporary
                    do {
                        try fileManager.createDirectory(at: temporary, withIntermediateDirectories: true)
                        try ArchiveReader().extract(source, to: temporary, options: [.safeWrites], permissionMode: .normalized)
                    } catch {
                        try? fileManager.removeItem(at: temporary)
                        throw ArchiveServiceError.operationFailed("Could not open the ZIP containing the disc image: \(error.localizedDescription)")
                    }
                    candidates = try regularFiles(under: temporary).filter {
                        ["iso", "xiso"].contains($0.pathExtension.lowercased())
                    }
                } else if ext == "iso" || ext == "xiso" {
                    candidates = [source]
                } else {
                    throw ArchiveServiceError.unsupportedFormat(".\(ext)")
                }
                defer { if let staging { try? fileManager.removeItem(at: staging) } }

                let recognized = candidates.filter { XDVDFSReader.recognizes($0) }
                guard !recognized.isEmpty else {
                    throw ArchiveServiceError.operationFailed("No Xbox XDVDFS/XISO image was found in \(source.lastPathComponent). Standard ISO9660 images are not Xbox game-disc images.")
                }

                for (index, image) in recognized.enumerated() {
                    let base = image.deletingPathExtension().lastPathComponent
                    let safeBase = base.replacingOccurrences(of: "/", with: "_")
                        .replacingOccurrences(of: "\\", with: "_")
                        .replacingOccurrences(of: ":", with: "_")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let safeName = ["", ".", ".."].contains(safeBase) ? "Xbox Disc" : safeBase
                    let folderName = recognized.count == 1 ? safeName : "\(safeName)-\(index + 1)"
                    let destination = uniqueDirectory(outputDirectory.appendingPathComponent(folderName, isDirectory: true))
                    do {
                        let reader = try XDVDFSReader(url: image)
                        try reader.extract(to: destination, skipSystemUpdate: skipSystemUpdate) { current, total, path in
                            progress?(image.lastPathComponent + " — " + path, current, total)
                        }
                        outputs.append(destination)
                    } catch {
                        try? fileManager.removeItem(at: destination)
                        throw error
                    }
                }
            }
        } catch {
            for output in outputs { try? fileManager.removeItem(at: output) }
            throw error
        }
        return outputs
    }

    private func regularFiles(under root: URL) throws -> [URL] {
        guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: []) else {
            return []
        }
        var urls: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true { urls.append(url) }
        }
        return urls
    }

    private func uniqueDirectory(_ proposed: URL) -> URL {
        guard fileManager.fileExists(atPath: proposed.path) else { return proposed }
        var index = 2
        while true {
            let candidate = proposed.deletingLastPathComponent().appendingPathComponent("\(proposed.lastPathComponent)-\(index)", isDirectory: true)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
    }

    func createZIP(from inputURLs: [URL], named name: String, in outputDirectory: URL) throws -> URL {
        guard !inputURLs.isEmpty else { throw ArchiveServiceError.invalidSelection }
        let safeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeName.isEmpty else { throw ArchiveServiceError.operationFailed("Enter an archive name.") }
        guard !safeName.contains("/") && !safeName.contains("\\") else {
            throw ArchiveServiceError.operationFailed("The archive name cannot contain path separators.")
        }

        let staging = fileManager.temporaryDirectory.appendingPathComponent("ArchiveX-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        for source in inputURLs {
            let destination = staging.appendingPathComponent(source.lastPathComponent)
            guard !fileManager.fileExists(atPath: destination.path) else {
                throw ArchiveServiceError.operationFailed("Two selected items have the same name. Rename one and try again.")
            }
            try fileManager.copyItem(at: source, to: destination)
        }

        try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let outputName = safeName.lowercased().hasSuffix(".zip") ? safeName : safeName + ".zip"
        let output = outputDirectory.appendingPathComponent(outputName)
        guard !fileManager.fileExists(atPath: output.path) else { throw ArchiveServiceError.outputExists }
        do {
            try fileManager.zipItem(at: staging, to: output, shouldKeepParent: false, compressionMethod: .deflate)
            // Verify that the produced archive metadata can be reopened before exposing it.
            _ = try ArchiveReader().entries(at: output)
        } catch {
            try? fileManager.removeItem(at: output)
            throw ArchiveServiceError.operationFailed("ZIP creation failed validation: \(error.localizedDescription)")
        }
        return output
    }

    private func normalizedExtension(for url: URL) -> String {
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".tar.gz") { return "tar.gz" }
        return url.pathExtension.lowercased()
    }
}
