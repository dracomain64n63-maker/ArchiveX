import Foundation
import SwiftUI
import UIKit

/// Outcome of a background archive operation. A plain `Result<URL, String>` does not
/// compile because `String` does not conform to `Error`.
private enum OperationOutcome: Sendable {
    case success(URL)
    case failure(String)
}

@MainActor
final class FileLibrary: ObservableObject {
    @Published var selectedFiles: [URL] = []
    @Published var analyzedFiles: [AnalyzedFile] = []
    @Published var recentItems: [ProcessedItem] = []
    @Published var statusMessage: String?
    @Published var isBusy = false

    func addImportedFiles(_ urls: [URL]) {
        selectedFiles = urls
        analyzedFiles = urls.map { FileAnalyzer.analyze($0) }
    }

    func extract(_ file: AnalyzedFile, hapticsEnabled: Bool = true) {
        guard file.extraction == .available || file.extraction == .conditional else {
            statusMessage = file.notes.joined(separator: "\n")
            return
        }
        guard !isBusy else { return }
        isBusy = true

        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> OperationOutcome in
                do {
                    let manager = FileManager.default
                    let documents = try manager.url(
                        for: .documentDirectory,
                        in: .userDomainMask,
                        appropriateFor: nil,
                        create: true
                    )
                    let root = documents.appendingPathComponent("ArchiveX", isDirectory: true)
                        .appendingPathComponent("Extracted", isDirectory: true)
                    try manager.createDirectory(at: root, withIntermediateDirectories: true)
                    let safeBase = file.url.deletingPathExtension().lastPathComponent
                    let output = root.appendingPathComponent("\(safeBase)-\(UUID().uuidString.prefix(8))", isDirectory: true)
                    try ArchiveService().extract(from: file.url, to: output)
                    return .success(output)
                } catch {
                    return .failure(error.localizedDescription)
                }
            }.value

            isBusy = false
            switch result {
            case .success(let output):
                recentItems.insert(.init(name: file.url.lastPathComponent, action: "Extracted \(file.detectedFormat)", date: .now, location: output), at: 0)
                statusMessage = "Extraction completed. The extracted folder is saved in ArchiveX and can be shared from Recent activity."
                if hapticsEnabled { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            case .failure(let message):
                statusMessage = message
                if hapticsEnabled { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            }
        }
    }

    func compress(_ urls: [URL], name: String, hapticsEnabled: Bool = true) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> OperationOutcome in
                do {
                    let manager = FileManager.default
                    let documents = try manager.url(
                        for: .documentDirectory,
                        in: .userDomainMask,
                        appropriateFor: nil,
                        create: true
                    )
                    let outputDirectory = documents.appendingPathComponent("ArchiveX", isDirectory: true)
                        .appendingPathComponent("Created", isDirectory: true)
                    let output = try ArchiveService().createZIP(from: urls, named: name, in: outputDirectory)
                    return .success(output)
                } catch {
                    return .failure(error.localizedDescription)
                }
            }.value

            isBusy = false
            switch result {
            case .success(let output):
                recentItems.insert(.init(name: output.lastPathComponent, action: "Created ZIP", date: .now, location: output), at: 0)
                statusMessage = "ZIP archive created and saved in ArchiveX. Share it from Recent activity."
                if hapticsEnabled { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            case .failure(let message):
                statusMessage = message
                if hapticsEnabled { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            }
        }
    }
}
