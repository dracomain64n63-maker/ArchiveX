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
            ".self", ".sprx", ".xex", ".god", ".nsp", ".xci", ".xvd", ".xvc", ".zar"
        ]
        XCTAssertEqual(Set(FormatCatalog.all.map(\.ext)), required)
    }

    func testZIPAndZARCreationAreAdvertisedAsAvailable() {
        let available = Set(FormatCatalog.all.filter { $0.compression == .available }.map(\.ext))
        XCTAssertEqual(available, Set([".zip", ".zar"]))
        XCTAssertEqual(FormatCatalog.capability(for: ".rar")?.compression, .unavailable)
    }

    func testIntegratedExtractionFormatsAreNotMarkedPlanned() {
        for ext in [".zip", ".7z", ".rar", ".tar", ".cab", ".cpio", ".lha", ".lzh", ".jar", ".tgz", ".zar"] {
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
    func testXboxXDVDFSDescriptorRecognition() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveX-empty-xiso-\(UUID().uuidString).iso")
        defer { try? FileManager.default.removeItem(at: file) }
        let signature = Data("MICROSOFT*XBOX*MEDIA".utf8)
        var image = Data(repeating: 0, count: 0x10800)
        image.replaceSubrange(0x10000..<(0x10000 + signature.count), with: signature)
        image.replaceSubrange((0x10000 + 0x7EC)..<(0x10000 + 0x7EC + signature.count), with: signature)
        try image.write(to: file)
        XCTAssertTrue(XDVDFSReader.recognizes(file))
        XCTAssertEqual(FileAnalyzer.analyze(file).detectedFormat, ".iso")
        XCTAssertEqual(try XDVDFSReader(url: file).inspect().entries.count, 0)
    }

    func testXboxXISOExtractAndZARConversionRoundTrip() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("ArchiveX-xiso-zar-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: root, withIntermediateDirectories: true)

        let iso = root.appendingPathComponent("xbox-game.iso")
        var image = Data(repeating: 0, count: 0x110_000)
        let descriptorOffset = 0x10_000
        let signature = Data("MICROSOFT*XBOX*MEDIA".utf8)
        image.replaceSubrange(descriptorOffset..<(descriptorOffset + signature.count), with: signature)
        image.replaceSubrange((descriptorOffset + 0x7EC)..<(descriptorOffset + 0x7EC + signature.count), with: signature)

        let payload = Data("Xbox XISO test payload".utf8)
        let rootSector: UInt32 = 0x108
        let fileSector: UInt32 = 0x200
        writeLE32(rootSector, at: descriptorOffset + 20, in: &image)
        writeLE32(24, at: descriptorOffset + 24, in: &image)

        let tableOffset = Int(rootSector) * 2_048
        writeLE32(fileSector, at: tableOffset + 4, in: &image)
        writeLE32(UInt32(payload.count), at: tableOffset + 8, in: &image)
        image[tableOffset + 12] = 0x80
        let filename = Data("game.bin".utf8)
        image[tableOffset + 13] = UInt8(filename.count)
        image.replaceSubrange((tableOffset + 14)..<(tableOffset + 14 + filename.count), with: filename)
        let payloadOffset = Int(fileSector) * 2_048
        image.replaceSubrange(payloadOffset..<(payloadOffset + payload.count), with: payload)
        try image.write(to: iso)

        let reader = try XDVDFSReader(url: iso)
        let discInfo = try reader.inspect()
        XCTAssertEqual(discInfo.fileCount, 1)
        XCTAssertTrue(discInfo.entries.contains { $0.path == "game.bin" && $0.size == UInt32(payload.count) })
        let extracted = root.appendingPathComponent("extracted", isDirectory: true)
        try reader.extract(to: extracted)
        XCTAssertEqual(try Data(contentsOf: extracted.appendingPathComponent("game.bin")), payload)

        let zar = try ZarArchiveService.create(fromXboxImage: iso, named: "xbox-game", compressionLevel: 3,
                                               skipSystemUpdate: false, in: root)
        let zarInfo = try ZarArchiveService.verify(zar)
        XCTAssertEqual(zarInfo.fileCount, 1)
        let zarOutput = root.appendingPathComponent("zar-output", isDirectory: true)
        _ = try ZarArchiveService.extract(zar, to: zarOutput)
        XCTAssertEqual(try Data(contentsOf: zarOutput.appendingPathComponent("game.bin")), payload)
    }

    func testCRC32KnownVector() {
        XCTAssertEqual(String(format: "%08X", CRC32Accumulator.checksum(Data("123456789".utf8))), "CBF43926")
    }

    func testIPSFilePatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveX-ips-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.bin")
        let patch = root.appendingPathComponent("update.ips")
        let output = root.appendingPathComponent("patched.bin")
        try Data("hello".utf8).write(to: source)
        var patchBytes = Data("PATCH".utf8)
        patchBytes.append(contentsOf: [0x00, 0x00, 0x01, 0x00, 0x01, 0x61])
        patchBytes.append(Data("EOF".utf8))
        try patchBytes.write(to: patch)
        _ = try FilePatchService.apply(patchURL: patch, sourceURL: source, outputURL: output)
        XCTAssertEqual(try Data(contentsOf: output), Data("hallo".utf8))
        XCTAssertEqual(try Data(contentsOf: source), Data("hello".utf8))
    }

    func testBPSFilePatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveX-bps-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.bin")
        let patch = root.appendingPathComponent("update.bps")
        let output = root.appendingPathComponent("patched.bin")
        let original = Data("hello".utf8)
        let target = Data("hallo".utf8)
        try original.write(to: source)

        var bytes = Data("BPS1".utf8)
        bytes.append(contentsOf: encodePatchNumber(5))
        bytes.append(contentsOf: encodePatchNumber(5))
        bytes.append(contentsOf: encodePatchNumber(0))
        bytes.append(contentsOf: encodePatchNumber(0)) // SourceRead: "h"
        bytes.append(contentsOf: encodePatchNumber(1)) // TargetRead: "a"
        bytes.append(0x61)
        bytes.append(contentsOf: encodePatchNumber(8)) // SourceRead: "llo"
        appendLE32(CRC32Accumulator.checksum(original), to: &bytes)
        appendLE32(CRC32Accumulator.checksum(target), to: &bytes)
        appendLE32(CRC32Accumulator.checksum(bytes), to: &bytes)
        try bytes.write(to: patch)

        _ = try FilePatchService.apply(patchURL: patch, sourceURL: source, outputURL: output)
        XCTAssertEqual(try Data(contentsOf: output), target)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testUPSFilePatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveX-ups-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.bin")
        let patch = root.appendingPathComponent("update.ups")
        let output = root.appendingPathComponent("patched.bin")
        let original = Data("hello".utf8)
        let target = Data("hallo".utf8)
        try original.write(to: source)

        var bytes = Data("UPS1".utf8)
        bytes.append(contentsOf: encodePatchNumber(5))
        bytes.append(contentsOf: encodePatchNumber(5))
        bytes.append(contentsOf: encodePatchNumber(1)) // first changed byte is at source offset 1
        bytes.append(contentsOf: [0x04, 0x00]) // XOR e -> a, then end this delta record
        appendLE32(CRC32Accumulator.checksum(original), to: &bytes)
        appendLE32(CRC32Accumulator.checksum(target), to: &bytes)
        appendLE32(CRC32Accumulator.checksum(bytes), to: &bytes)
        try bytes.write(to: patch)

        _ = try FilePatchService.apply(patchURL: patch, sourceURL: source, outputURL: output)
        XCTAssertEqual(try Data(contentsOf: output), target)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testSplitJoinRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveX-split-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("large.bin")
        let original = Data((0..<2_500_000).map { UInt8(($0 * 17 + 31) & 0xFF) })
        try original.write(to: source)

        let parts = try SplitJoinService.split(source, chunkSizeMiB: 1, into: root.appendingPathComponent("parts"))
        XCTAssertEqual(parts.count, 3)
        let output = root.appendingPathComponent("joined.bin")
        _ = try SplitJoinService.join(parts, to: output)
        XCTAssertEqual(try Data(contentsOf: output), original)
    }

    func testZARCreateVerifyAndExtractRoundTrip() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("ArchiveX-zar-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        let input = root.appendingPathComponent("payload", isDirectory: true)
        let nested = input.appendingPathComponent("nested", isDirectory: true)
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)

        let textFile = input.appendingPathComponent("sample.txt")
        try Data("ZAR local round-trip".utf8).write(to: textFile)
        let large = Data(repeating: 0x41, count: 1_100_000)
        try large.write(to: nested.appendingPathComponent("large.bin"))
        try Data().write(to: nested.appendingPathComponent("empty.txt"))
        try Data("hidden".utf8).write(to: input.appendingPathComponent(".hidden"))

        let archive = try ZarArchiveService.create(from: [input], named: "roundtrip", compressionLevel: 3, in: root)
        let verified = try ZarArchiveService.verify(archive)
        XCTAssertEqual(verified.fileCount, 4)
        let destination = root.appendingPathComponent("out", isDirectory: true)
        _ = try ZarArchiveService.extract(archive, to: destination)
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("payload/sample.txt"), encoding: .utf8), "ZAR local round-trip")
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("payload/nested/large.bin")), large)
        XCTAssertTrue(try Data(contentsOf: destination.appendingPathComponent("payload/nested/empty.txt")).isEmpty)
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("payload/.hidden"), encoding: .utf8), "hidden")
    }

    private func encodePatchNumber(_ input: UInt64) -> [UInt8] {
        var value = input
        var bytes: [UInt8] = []
        while true {
            var byte = UInt8(value & 0x7F)
            value >>= 7
            if value == 0 {
                byte |= 0x80
                bytes.append(byte)
                return bytes
            }
            bytes.append(byte)
            value -= 1
        }
    }

    private func appendLE32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    private func writeLE32(_ value: UInt32, at offset: Int, in data: inout Data) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

}
