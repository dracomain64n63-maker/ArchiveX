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
        "lha", "lzh", "rar", "deb", "rpm", "jar"
    ]

    func extract(from archiveURL: URL, to destinationURL: URL) throws {
        let ext = normalizedExtension(for: archiveURL)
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
