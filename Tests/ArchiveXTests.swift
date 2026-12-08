import XCTest
import Foundation
@testable import ArchiveX

final class ArchiveXTests: XCTestCase {
    func testRequestedFormatCatalogIsComplete() {
        let required: Set<String> = [
            ".zip", ".7z", ".tar", ".gz", ".bz2", ".xz", ".zst", ".lz4", ".br",
            ".cab", ".wim", ".squashfs", ".deb", ".rpm", ".dmg", ".iso", ".vhdx",
            ".qcow2", ".vmdk", ".cpio", ".arj", ".lzh", ".lha", ".uue", ".jar",
            ".z", ".crx", ".tgz", ".tbz2", ".rar", ".bin", ".cue", ".chd", ".pkg",
            ".self", ".sprx", ".xex", ".god", ".nsp", ".xci", ".xvd", ".xvc"
        ]
        XCTAssertEqual(Set(FormatCatalog.all.map(\.ext)), required)
    }

    func testOnlyZIPCreationIsAdvertisedAsAvailable() {
        let available = FormatCatalog.all.filter { $0.compression == .available }.map(\.ext)
        XCTAssertEqual(available, [".zip"])
        XCTAssertEqual(FormatCatalog.capability(for: ".rar")?.compression, .unavailable)
    }

    func testIntegratedExtractionFormatsAreNotMarkedPlanned() {
        for ext in [".zip", ".7z", ".tar", ".cab", ".cpio", ".lha", ".lzh", ".jar", ".tgz"] {
            XCTAssertNotEqual(FormatCatalog.capability(for: ext)?.extraction, .planned, "\(ext) should reflect the integrated reader")
        }
    }

    func testProtectedConsoleFormatsAreNotAdvertisedAsAvailable() {
        for ext in [".nsp", ".xci", ".xvd", ".xvc", ".pkg"] {
            XCTAssertNotEqual(FormatCatalog.capability(for: ext)?.extraction, .available)
        }
    }

    func testAnalyzerPrefersRecognizedSignatureOverExtension() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveX-signature-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data([0x50, 0x4B, 0x03, 0x04] + Array(repeating: 0, count: 20)).write(to: file)
        let result = FileAnalyzer.analyze(file)
        XCTAssertEqual(result.detectedFormat, ".zip")
        XCTAssertEqual(result.extraction, .available)
        XCTAssertTrue(result.notes.contains { $0.contains("signature indicates .zip") })
    }

    func testCueAnalyzerReportsMissingCompanionTrack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveX-cue-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cue = folder.appendingPathComponent("disc.cue")
        try Data("FILE \"track 01.bin\" BINARY\n  TRACK 01 MODE1/2352\n".utf8).write(to: cue)
        let result = FileAnalyzer.analyze(cue)
        XCTAssertTrue(result.notes.contains { $0.contains("Missing companion track file: track 01.bin") })
    }

    func testZIPCreateAndExtractRoundTrip() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("ArchiveXTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        let input = root.appendingPathComponent("input", isDirectory: true)
        let output = root.appendingPathComponent("output", isDirectory: true)
        try manager.createDirectory(at: input, withIntermediateDirectories: true)
        let source = input.appendingPathComponent("hello.txt")
        try Data("ArchiveX local test".utf8).write(to: source)

        let service = ArchiveService()
        let archive = try service.createZIP(from: [source], named: "roundtrip", in: root)
        try service.extract(from: archive, to: output)
        let extracted = output.appendingPathComponent("hello.txt")
        XCTAssertEqual(try String(contentsOf: extracted, encoding: .utf8), "ArchiveX local test")
    }

    func testNoOptionalOnlineFeaturesExist() {
        XCTAssertTrue(OfflinePolicy.optionalOnlineFeatures.isEmpty)
        XCTAssertFalse(OfflinePolicy.offlineFeatures.isEmpty)
    }

    func testAppDeclaresNoNetworkExceptionsOrTracking() throws {
        let bundle = Bundle(for: FileLibrary.self)
        XCTAssertNil(bundle.object(forInfoDictionaryKey: "NSAppTransportSecurity"))
        let url = try XCTUnwrap(bundle.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((plist["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
        XCTAssertEqual((plist["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
    }
}
