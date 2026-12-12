import Foundation
import CryptoKit
import libzstd

struct ZarEntry: Identifiable, Sendable {
    let path: String
    let size: UInt64
    let isDirectory: Bool
    let logicalOffset: UInt64
    var id: String { path }
}

struct ZarArchiveInfo: Sendable {
    let entries: [ZarEntry]
    let compressedSize: UInt64
    let uncompressedSize: UInt64
    var fileCount: Int { entries.filter { !$0.isDirectory }.count }
    var directoryCount: Int { entries.filter(\.isDirectory).count }
}

enum ZarArchiveError: LocalizedError {
    case invalidArchive(String)
    case unsupportedArchive(String)
    case unsafePath(String)
    case tooLarge
    case outputExists
    case compressionFailure

    var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): return "The ZAR archive is invalid: \(detail)"
        case .unsupportedArchive(let detail): return "This ZAR archive cannot be handled: \(detail)"
        case .unsafePath(let path): return "The archive contains an unsafe path: \(path)"
        case .tooLarge: return "This file or archive exceeds the supported ZAR size limit."
        case .outputExists: return "The output already exists. Choose a different name."
        case .compressionFailure: return "Zstandard could not compress or decompress an archive block."
        }
    }
}

private final class ZarNode {
    let name: String
    let isDirectory: Bool
    var children: [ZarNode] = []
    var logicalOffset: UInt64 = 0
    var size: UInt64 = 0
    var childStart: UInt32 = 0

    init(name: String, isDirectory: Bool) {
        self.name = name
        self.isDirectory = isDirectory
    }
}

private struct ZarSourceFile {
    let url: URL
    let path: String
    let size: UInt64
}

private final class ZarWriter {
    static let blockSize = 65_536
    private let output: FileHandle
    private var hasher = SHA256()
    private var block = [UInt8](repeating: 0, count: blockSize)
    private var scratch = [UInt8](repeating: 0, count: 70_000)
    private var fill = 0
    private var compressedTotal: UInt64 = 0
    private var blockSizes: [UInt16] = []
    private var recordBases: [UInt64] = []
    private(set) var logicalStreamPosition: UInt64 = 0
    private let compressionLevel: Int32

    init(url: URL, compressionLevel: Int) throws {
        guard (1...19).contains(compressionLevel) else {
            throw FileToolsError.invalidInput("Choose a ZAR compression level from 1 to 19.")
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw ZarArchiveError.outputExists
        }
        output = try FileHandle(forWritingTo: url)
        self.compressionLevel = Int32(compressionLevel)
    }

    deinit { try? output.close() }

    func append(_ data: Data) throws {
        var cursor = 0
        while cursor < data.count {
            try Task.checkCancellation()
            let amount = min(Self.blockSize - fill, data.count - cursor)
            data.withUnsafeBytes { source in
                block.withUnsafeMutableBytes { destination in
                    guard let sourceBase = source.baseAddress, let destinationBase = destination.baseAddress else { return }
                    destinationBase.advanced(by: fill).copyMemory(from: sourceBase.advanced(by: cursor), byteCount: amount)
                }
            }
            fill += amount
            cursor += amount
            let (nextPosition, overflow) = logicalStreamPosition.addingReportingOverflow(UInt64(amount))
            guard !overflow, nextPosition < (1 << 48) else { throw ZarArchiveError.tooLarge }
            logicalStreamPosition = nextPosition
            if fill == Self.blockSize { try flushBlock() }
        }
    }

    private func emit(_ data: Data) throws {
        try output.write(contentsOf: data)
        hasher.update(data: data)
    }

    private func flushBlock() throws {
        guard blockSizes.count < Int(UInt32.max) else { throw ZarArchiveError.tooLarge }
        if blockSizes.count % 16 == 0 { recordBases.append(compressedTotal) }

        let compressedCount: Int = block.withUnsafeBytes { source in
            scratch.withUnsafeMutableBytes { destination in
                guard let sourceBase = source.baseAddress, let destinationBase = destination.baseAddress else { return -1 }
                return Int(ZSTD_compress(destinationBase, destination.count, sourceBase, Self.blockSize, compressionLevel))
            }
        }

        if compressedCount > 0,
           compressedCount < Self.blockSize,
           ZSTD_isError(compressedCount) == 0 {
            try emit(Data(scratch[0..<compressedCount]))
            compressedTotal += UInt64(compressedCount)
            blockSizes.append(UInt16(compressedCount - 1))
        } else {
            try emit(Data(block))
            compressedTotal += UInt64(Self.blockSize)
            blockSizes.append(0xFFFF)
        }
        block = [UInt8](repeating: 0, count: Self.blockSize)
        fill = 0
    }

    func finish(root: ZarNode) throws -> UInt64 {
        if fill > 0 {
            for index in fill..<Self.blockSize { block[index] = 0 }
            try flushBlock()
        }

        let dataSectionSize = compressedTotal
        var records = Data()
        let recordCount = (blockSizes.count + 15) / 16
        for recordIndex in 0..<recordCount {
            records.appendBE64(recordBases[recordIndex])
            for slot in 0..<16 {
                let index = recordIndex * 16 + slot
                records.appendBE16(index < blockSizes.count ? blockSizes[index] : 0)
            }
        }
        try emit(records)

        let namesStart = dataSectionSize + UInt64(records.count)
        var nameTable = Data()
        var offsetsByName = [Data: UInt32]()
        func nameOffset(_ name: String) throws -> UInt32 {
            guard let bytes = Self.cp1252(name) else {
                throw FileToolsError.invalidInput("ZAR names must be encodable in Windows-1252 and no longer than 32,767 bytes: \(name)")
            }
            if let existing = offsetsByName[bytes] { return existing }
            guard nameTable.count < Int(UInt32.max), bytes.count <= 0x7FFF else { throw ZarArchiveError.tooLarge }
            let offset = UInt32(nameTable.count)
            if bytes.count < 0x80 {
                nameTable.append(UInt8(bytes.count))
            } else {
                nameTable.append(UInt8(0x80 | (bytes.count & 0x7F)))
                nameTable.append(UInt8(bytes.count >> 7))
            }
            nameTable.append(bytes)
            offsetsByName[bytes] = offset
            return offset
        }

        // The breadth-first layout keeps each directory's direct children adjacent.
        var nodes = [root]
        var cursor = 0
        while cursor < nodes.count {
            let node = nodes[cursor]
            if node.isDirectory {
                node.children.sort { Self.sortKey($0.name).lexicographicallyPrecedes(Self.sortKey($1.name)) }
                guard nodes.count <= Int(UInt32.max) - node.children.count else { throw ZarArchiveError.tooLarge }
                node.childStart = UInt32(nodes.count)
                nodes.append(contentsOf: node.children)
            }
            cursor += 1
        }

        var tree = Data()
        for node in nodes {
            if node === root {
                tree.appendBE32(0x7FFF_FFFF)
                tree.appendBE32(node.childStart)
                tree.appendBE32(UInt32(node.children.count))
                tree.appendBE32(0)
            } else if node.isDirectory {
                tree.appendBE32(try nameOffset(node.name))
                tree.appendBE32(node.childStart)
                tree.appendBE32(UInt32(node.children.count))
                tree.appendBE32(0)
            } else {
                guard node.logicalOffset < (1 << 48), node.size < (1 << 48) else { throw ZarArchiveError.tooLarge }
                let name = try nameOffset(node.name) | 0x8000_0000
                tree.appendBE32(name)
                tree.appendBE32(UInt32(truncatingIfNeeded: node.logicalOffset))
                tree.appendBE32(UInt32(truncatingIfNeeded: node.size))
                let high = UInt32((node.logicalOffset >> 32) & 0xFFFF) |
                    (UInt32((node.size >> 32) & 0xFFFF) << 16)
                tree.appendBE32(high)
            }
        }

        try emit(nameTable)
        try emit(tree)
        let treeStart = namesStart + UInt64(nameTable.count)
        let (footerStart, treeOverflow) = treeStart.addingReportingOverflow(UInt64(tree.count))
        let (totalSize, footerOverflow) = footerStart.addingReportingOverflow(144)
        guard !treeOverflow, !footerOverflow else { throw ZarArchiveError.tooLarge }

        func makeFooter(hash: [UInt8]) -> Data {
            var footer = Data()
            let sections: [(UInt64, UInt64)] = [
                (0, dataSectionSize),
                (dataSectionSize, UInt64(records.count)),
                (namesStart, UInt64(nameTable.count)),
                (treeStart, UInt64(tree.count)),
                (footerStart, 0),
                (footerStart, 0)
            ]
            for section in sections {
                footer.appendBE64(section.0)
                footer.appendBE64(section.1)
            }
            footer.append(contentsOf: hash)
            footer.appendBE64(totalSize)
            footer.appendBE32(0x61BF_3A01)
            footer.appendBE32(0x169F_52D6)
            return footer
        }

        let zeroHashFooter = makeFooter(hash: [UInt8](repeating: 0, count: 32))
        hasher.update(data: zeroHashFooter)
        let digest = Array(hasher.finalize())
        try output.write(contentsOf: makeFooter(hash: digest))
        try output.synchronize()
        try output.close()
        return totalSize
    }

    private static func cp1252(_ string: String) -> Data? {
        guard let data = string.data(using: .windowsCP1252, allowLossyConversion: false), data.count <= 0x7FFF else {
            return nil
        }
        return Data(data)
    }

    private static func sortKey(_ string: String) -> [UInt8] {
        let bytes = cp1252(string) ?? Data(string.utf8)
        return bytes.map { ($0 >= 65 && $0 <= 90) ? $0 + 32 : $0 }
    }
}

final class ZarArchiveReader {
    static let blockSize: UInt64 = 65_536

    static func recognizes(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size >= 144,
              let footer = try? read(handle, offset: size - 144, count: 144) else { return false }
        return footer.count == 144 && footer.readBE32(at: 140) == 0x169F_52D6 && footer.readBE32(at: 136) == 0x61BF_3A01
    }
    private let handle: FileHandle
    private let fileSize: UInt64
    private let dataSection: (offset: UInt64, size: UInt64)
    private let recordsSection: (offset: UInt64, size: UInt64)
    private let namesSection: (offset: UInt64, size: UInt64)
    private let treeSection: (offset: UInt64, size: UInt64)
    private let entries: [ZarEntry]
    private let logicalBlockCount: UInt64

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        fileSize = try handle.seekToEnd()
        guard fileSize >= 144 else {
            try? handle.close()
            throw ZarArchiveError.invalidArchive("the footer is missing")
        }
        let footer = try Self.read(handle, offset: fileSize - 144, count: 144)
        guard footer.count == 144,
              footer.readBE32(at: 140) == 0x169F_52D6,
              footer.readBE32(at: 136) == 0x61BF_3A01,
              footer.readBE64(at: 128) == fileSize else {
            try? handle.close()
            throw ZarArchiveError.unsupportedArchive("the signature, version, or total size is not recognized")
        }

        let footerOffset = fileSize - 144
        let sections = (0..<6).map { index -> (UInt64, UInt64) in
            (footer.readBE64(at: index * 16), footer.readBE64(at: index * 16 + 8))
        }
        guard sections[0].0 == 0,
              sections[1].0 == sections[0].0 + sections[0].1,
              sections[2].0 == sections[1].0 + sections[1].1,
              sections[3].0 == sections[2].0 + sections[2].1,
              sections[4].1 == 0, sections[5].1 == 0,
              sections[4].0 == footerOffset, sections[5].0 == footerOffset,
              sections[3].0 + sections[3].1 == footerOffset,
              sections[1].1 % 40 == 0 else {
            try? handle.close()
            throw ZarArchiveError.invalidArchive("section offsets or sizes are inconsistent")
        }
        for section in sections.prefix(4) {
            guard section.0 <= footerOffset, section.1 <= footerOffset - section.0 else {
                try? handle.close()
                throw ZarArchiveError.invalidArchive("a section points outside the archive")
            }
        }

        let expectedHash = footer.subdata(in: 96..<128)
        var hasher = SHA256()
        try handle.seek(toOffset: 0)
        var remaining = footerOffset
        while remaining > 0 {
            let count = Int(min(remaining, 1 << 20))
            let chunk = try handle.read(upToCount: count) ?? Data()
            guard !chunk.isEmpty else {
                try? handle.close()
                throw ZarArchiveError.invalidArchive("the file ended during integrity verification")
            }
            hasher.update(data: chunk)
            remaining -= UInt64(chunk.count)
        }
        var zeroHashFooter = footer
        zeroHashFooter.replaceSubrange(96..<128, with: Data(repeating: 0, count: 32))
        hasher.update(data: zeroHashFooter)
        guard Data(hasher.finalize()) == expectedHash else {
            try? handle.close()
            throw FileToolsError.checksumMismatch("The ZAR archive's SHA-256 integrity check failed.")
        }

        dataSection = (sections[0].0, sections[0].1)
        recordsSection = (sections[1].0, sections[1].1)
        namesSection = (sections[2].0, sections[2].1)
        treeSection = (sections[3].0, sections[3].1)
        guard treeSection.size >= 16, treeSection.size % 16 == 0,
              treeSection.size / 16 <= 1_000_000,
              namesSection.size <= 64 * 1024 * 1024 else {
            try? handle.close()
            throw ZarArchiveError.invalidArchive("the tree or name table exceeds safety limits")
        }

        let names = try Self.read(handle, offset: namesSection.offset, count: Int(namesSection.size))
        let tree = try Self.read(handle, offset: treeSection.offset, count: Int(treeSection.size))
        guard names.count == Int(namesSection.size), tree.count == Int(treeSection.size) else {
            try? handle.close()
            throw ZarArchiveError.invalidArchive("the name or tree section is truncated")
        }
        let nodeCount = tree.count / 16
        var parsed: [ZarEntry] = []
        var visited = Set<Int>()
        try Self.walkTree(tree: tree, names: names, nodeIndex: 0, prefix: "", nodeCount: nodeCount,
                          visited: &visited, output: &parsed, depth: 0)
        var uniquePaths = Set<String>()
        for entry in parsed {
            guard uniquePaths.insert(entry.path.lowercased()).inserted else {
                try? handle.close()
                throw ZarArchiveError.invalidArchive("the file tree contains duplicate paths")
            }
        }
        entries = parsed.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        let maximumLogicalEnd = entries.filter { !$0.isDirectory }.reduce(UInt64(0)) { current, entry in
            max(current, entry.logicalOffset + entry.size)
        }
        logicalBlockCount = maximumLogicalEnd == 0 ? 0 : (maximumLogicalEnd + Self.blockSize - 1) / Self.blockSize
        let requiredRecordCount = (logicalBlockCount + 15) / 16
        guard requiredRecordCount <= recordsSection.size / 40 else {
            try? handle.close()
            throw ZarArchiveError.invalidArchive("the block index is incomplete")
        }
        let maximumCapacity = recordsSection.size / 40 * 16 * Self.blockSize
        guard maximumLogicalEnd <= maximumCapacity else {
            try? handle.close()
            throw ZarArchiveError.invalidArchive("file entries extend beyond the indexed data blocks")
        }
    }

    deinit { try? handle.close() }

    func info() -> ZarArchiveInfo {
        let uncompressed = entries.filter { !$0.isDirectory }.reduce(UInt64(0)) { $0 + $1.size }
        return ZarArchiveInfo(entries: entries, compressedSize: fileSize, uncompressedSize: uncompressed)
    }

    func verify(progress: ((Int, Int) -> Void)? = nil) throws {
        guard logicalBlockCount <= UInt64(Int.max) else { throw ZarArchiveError.tooLarge }
        let total = Int(logicalBlockCount)
        for index in 0..<total {
            try Task.checkCancellation()
            _ = try readBlock(at: UInt64(index))
            progress?(index + 1, total)
        }
    }

    func extract(to destination: URL, progress: ((Int, Int, String) -> Void)? = nil) throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let directories = entries.filter(\.isDirectory)
        for entry in directories {
            let relative = try Self.safeRelativePath(entry.path)
            try FileManager.default.createDirectory(at: destination.appendingPathComponent(relative, isDirectory: true), withIntermediateDirectories: true)
        }
        let files = entries.filter { !$0.isDirectory }
        for (index, entry) in files.enumerated() {
            try Task.checkCancellation()
            let relative = try Self.safeRelativePath(entry.path)
            let target = destination.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw FileToolsError.outputExists }
            let output = try FileHandle(forWritingTo: target)
            do {
                try stream(entry, to: output)
                try output.close()
            } catch {
                try? output.close()
                try? FileManager.default.removeItem(at: target)
                throw error
            }
            progress?(index + 1, files.count, entry.path)
        }
    }

    private func stream(_ entry: ZarEntry, to output: FileHandle) throws {
        var cursor: UInt64 = 0
        while cursor < entry.size {
            try Task.checkCancellation()
            let absolute = entry.logicalOffset + cursor
            let blockIndex = absolute / Self.blockSize
            let inBlock = Int(absolute % Self.blockSize)
            let block = try readBlock(at: blockIndex)
            let amount = Int(min(UInt64(Self.blockSize - UInt64(inBlock)), entry.size - cursor))
            try output.write(contentsOf: block.subdata(in: inBlock..<(inBlock + amount)))
            cursor += UInt64(amount)
        }
    }

    private func readBlock(at index: UInt64) throws -> Data {
        let recordIndex = index / 16
        let slot = Int(index % 16)
        let recordPosition = recordsSection.offset + recordIndex * 40
        guard recordPosition <= fileSize, fileSize - recordPosition >= 40 else {
            throw ZarArchiveError.invalidArchive("a block index record is outside the archive")
        }
        let record = try Self.read(handle, offset: recordPosition, count: 40)
        guard record.count == 40 else { throw ZarArchiveError.invalidArchive("a block index record is truncated") }
        let baseOffset = record.readBE64(at: 0)
        var relativeOffset: UInt64 = 0
        if slot > 0 {
            for previous in 0..<slot {
                let stored = record.readBE16(at: 8 + previous * 2)
                relativeOffset += UInt64(stored == 0xFFFF ? 65_536 : Int(stored) + 1)
            }
        }
        let storedSize = record.readBE16(at: 8 + slot * 2)
        let payloadSize = storedSize == 0xFFFF ? 65_536 : Int(storedSize) + 1
        let (blockRelativeOffset, overflow) = baseOffset.addingReportingOverflow(relativeOffset)
        guard !overflow, blockRelativeOffset <= dataSection.size,
              UInt64(payloadSize) <= dataSection.size - blockRelativeOffset else {
            throw ZarArchiveError.invalidArchive("a compressed block points outside the data section")
        }
        let payload = try Self.read(handle, offset: dataSection.offset + blockRelativeOffset, count: payloadSize)
        guard payload.count == payloadSize else { throw ZarArchiveError.invalidArchive("a compressed block is truncated") }
        if storedSize == 0xFFFF { return payload }

        var decoded = Data(count: Int(Self.blockSize))
        let decodedSize: Int = payload.withUnsafeBytes { source in
            decoded.withUnsafeMutableBytes { destination in
                guard let sourceBase = source.baseAddress, let destinationBase = destination.baseAddress else { return -1 }
                return Int(ZSTD_decompress(destinationBase, destination.count, sourceBase, source.count))
            }
        }
        guard decodedSize == Int(Self.blockSize), ZSTD_isError(decodedSize) == 0 else {
            throw FileToolsError.checksumMismatch("A ZAR Zstandard block failed its decompression check.")
        }
        return decoded
    }

    private static func walkTree(tree: Data, names: Data, nodeIndex: Int, prefix: String,
                                 nodeCount: Int, visited: inout Set<Int>, output: inout [ZarEntry], depth: Int) throws {
        guard depth <= 128, nodeIndex >= 0, nodeIndex < nodeCount,
              visited.insert(nodeIndex).inserted else {
            throw ZarArchiveError.invalidArchive("the file tree contains an invalid or repeated node")
        }
        let offset = nodeIndex * 16
        let tag = tree.readBE32(at: offset)
        let first = tree.readBE32(at: offset + 4)
        let second = tree.readBE32(at: offset + 8)
        let fourth = tree.readBE32(at: offset + 12)
        let isRoot = nodeIndex == 0 && tag == 0x7FFF_FFFF
        let isFile = !isRoot && (tag & 0x8000_0000) != 0
        let name: String
        if isRoot {
            name = ""
        } else {
            let nameOffset = Int(tag & 0x7FFF_FFFF)
            name = try decodeName(names, at: nameOffset)
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"),
                  !name.contains(":"), !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw ZarArchiveError.unsafePath(name)
            }
        }
        let path = isRoot ? "" : (prefix.isEmpty ? name : prefix + "/" + name)
        guard path.utf8.count <= 4_096 else { throw ZarArchiveError.unsafePath(path) }

        if isFile {
            let highOffset = UInt64(fourth & 0xFFFF)
            let highSize = UInt64((fourth >> 16) & 0xFFFF)
            let logicalOffset = UInt64(first) | (highOffset << 32)
            let size = UInt64(second) | (highSize << 32)
            let (end, overflow) = logicalOffset.addingReportingOverflow(size)
            guard !overflow, end < (1 << 48) else { throw ZarArchiveError.tooLarge }
            output.append(ZarEntry(path: path, size: size, isDirectory: false, logicalOffset: logicalOffset))
            return
        }

        let childStart = Int(first)
        let childCount = Int(second)
        guard childCount <= nodeCount, childStart >= 1 || childCount == 0,
              childStart <= nodeCount, childCount <= nodeCount - childStart else {
            throw ZarArchiveError.invalidArchive("a directory's child range is invalid")
        }
        if !isRoot {
            output.append(ZarEntry(path: path, size: 0, isDirectory: true, logicalOffset: 0))
        }
        if childCount > 0 {
            for child in childStart..<(childStart + childCount) {
                try walkTree(tree: tree, names: names, nodeIndex: child, prefix: path,
                              nodeCount: nodeCount, visited: &visited, output: &output, depth: depth + 1)
            }
        }
    }

    private static func decodeName(_ table: Data, at start: Int) throws -> String {
        guard start >= 0, start < table.count else { throw ZarArchiveError.invalidArchive("a name-table offset is invalid") }
        let first = Int(table[start])
        let length: Int
        let headerSize: Int
        if first & 0x80 == 0 {
            length = first
            headerSize = 1
        } else {
            guard start + 1 < table.count else { throw ZarArchiveError.invalidArchive("a long name length is truncated") }
            length = (first & 0x7F) | (Int(table[start + 1]) << 7)
            headerSize = 2
        }
        guard length > 0, length <= 0x7FFF, start + headerSize <= table.count,
              length <= table.count - start - headerSize else {
            throw ZarArchiveError.invalidArchive("a name-table entry is truncated")
        }
        let bytes = table.subdata(in: (start + headerSize)..<(start + headerSize + length))
        return String(data: bytes, encoding: .windowsCP1252) ?? String(decoding: bytes, as: UTF8.self)
    }

    private static func safeRelativePath(_ path: String) throws -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") && !$0.contains(":") }) else {
            throw ZarArchiveError.unsafePath(path)
        }
        return parts.map(String.init).joined(separator: "/")
    }

    private static func read(_ handle: FileHandle, offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: count) ?? Data()
    }
}

enum ZarArchiveService {
    static func create(from sources: [URL], named name: String, compressionLevel: Int, in outputDirectory: URL) throws -> URL {
        guard !sources.isEmpty else { throw ArchiveServiceError.invalidSelection }
        let safeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeName.isEmpty, !safeName.contains("/"), !safeName.contains("\\") else {
            throw FileToolsError.invalidInput("Enter a valid archive name without path separators.")
        }
        let root = ZarNode(name: "", isDirectory: true)
        var files: [ZarSourceFile] = []
        var nodeByPath: [String: ZarNode] = ["": root]

        func validateArchivePath(_ path: String) throws -> [String] {
            let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard !path.isEmpty, path.utf8.count <= 4_096,
                  !components.isEmpty,
                  components.allSatisfy({ component in
                      !component.isEmpty && component != "." && component != ".." &&
                      !component.contains("\\") && !component.contains(":") &&
                      !component.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
                  }) else {
                throw FileToolsError.invalidInput("A selected source contains an unsafe or unsupported relative path: \(path)")
            }
            return components
        }

        func addDirectory(_ path: String) throws -> ZarNode {
            _ = try validateArchivePath(path)
            if let existing = nodeByPath[path] {
                guard existing.isDirectory else { throw FileToolsError.invalidInput("A selected file conflicts with a folder named \(path).") }
                return existing
            }
            let parentPath: String
            let component: String
            if let slash = path.lastIndex(of: "/") {
                parentPath = String(path[..<slash])
                component = String(path[path.index(after: slash)...])
            } else {
                parentPath = ""
                component = path
            }
            let parent = parentPath.isEmpty ? root : try addDirectory(parentPath)
            let node = ZarNode(name: component, isDirectory: true)
            parent.children.append(node)
            nodeByPath[path] = node
            return node
        }

        func addFile(_ source: ZarSourceFile) throws {
            let parts = try validateArchivePath(source.path)
            guard let last = parts.last else { throw FileToolsError.invalidInput("Invalid file name.") }
            let parentPath = parts.dropLast().joined(separator: "/")
            let parent = parentPath.isEmpty ? root : try addDirectory(parentPath)
            let path = source.path
            guard nodeByPath[path] == nil else { throw FileToolsError.invalidInput("Duplicate path in selection: \(path)") }
            let node = ZarNode(name: last, isDirectory: false)
            parent.children.append(node)
            nodeByPath[path] = node
            files.append(source)
            // The actual tree node is assigned while streaming files below.
            node.logicalOffset = 0
            node.size = source.size
        }

        let manager = FileManager.default
        for source in sources {
            let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isSymbolicLink != true else { throw FileToolsError.invalidInput("Symbolic links are not added to ZAR archives: \(source.lastPathComponent)") }
            if values.isDirectory == true {
                let folderName = source.lastPathComponent
                _ = try addDirectory(folderName)
                guard let enumerator = manager.enumerator(at: source, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey], options: []) else { continue }
                for case let child as URL in enumerator {
                    let childValues = try child.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                    guard childValues.isSymbolicLink != true else { continue }
                    let relative = String(child.path.dropFirst(source.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let path = folderName + (relative.isEmpty ? "" : "/" + relative)
                    if childValues.isDirectory == true {
                        _ = try addDirectory(path)
                    } else if childValues.isRegularFile == true {
                        let size = UInt64(childValues.fileSize ?? 0)
                        try addFile(ZarSourceFile(url: child, path: path, size: size))
                    }
                }
            } else if values.isRegularFile == true {
                let size = UInt64(values.fileSize ?? 0)
                try addFile(ZarSourceFile(url: source, path: source.lastPathComponent, size: size))
            } else {
                throw FileToolsError.invalidInput("Only regular files and folders can be added to a ZAR archive.")
            }
        }

        // Files are streamed in path order; update each node with its corresponding stream range.
        files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let outputName = safeName.lowercased().hasSuffix(".zar") ? safeName : safeName + ".zar"
        try manager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let destination = outputDirectory.appendingPathComponent(outputName)
        guard !manager.fileExists(atPath: destination.path) else { throw ZarArchiveError.outputExists }
        let writer = try ZarWriter(url: destination, compressionLevel: compressionLevel)
        do {
            for file in files {
                try Task.checkCancellation()
                guard let node = nodeByPath[file.path] else { throw FileToolsError.invalidInput("Internal archive tree mismatch.") }
                node.logicalOffset = writer.logicalStreamPosition
                node.size = file.size
                let input = try FileHandle(forReadingFrom: file.url)
                defer { try? input.close() }
                var remaining = file.size
                while remaining > 0 {
                    let data = try input.read(upToCount: Int(min(remaining, 1 << 20))) ?? Data()
                    guard !data.isEmpty else { throw FileToolsError.invalidInput("A source file changed or was truncated while being archived: \(file.path)") }
                    try writer.append(data)
                    remaining -= UInt64(data.count)
                }
            }
            _ = try writer.finish(root: root)
            _ = try ZarArchiveReader(url: destination).info()
            return destination
        } catch {
            try? manager.removeItem(at: destination)
            throw error
        }
    }

    static func create(fromXboxImage imageURL: URL, named name: String, compressionLevel: Int,
                       skipSystemUpdate: Bool, in outputDirectory: URL,
                       progress: ((String, UInt64, UInt64) -> Void)? = nil) throws -> URL {
        let reader = try XDVDFSReader(url: imageURL)
        let info = try reader.inspect()
        let entries = info.entries.filter { entry in
            guard skipSystemUpdate else { return true }
            return !entry.path.split(separator: "/").contains { String($0).caseInsensitiveCompare("$SystemUpdate") == .orderedSame }
        }
        let root = ZarNode(name: "", isDirectory: true)
        var nodesByPath: [String: ZarNode] = ["": root]
        var files: [(ZarNode, XDVDFSEntry)] = []
        for entry in entries {
            let components = entry.path.split(separator: "/").map(String.init)
            guard let namePart = components.last else { continue }
            var parentPath = ""
            for component in components.dropLast() {
                let nextPath = parentPath.isEmpty ? component : parentPath + "/" + component
                if nodesByPath[nextPath] == nil {
                    let parent = nodesByPath[parentPath] ?? root
                    let node = ZarNode(name: component, isDirectory: true)
                    parent.children.append(node)
                    nodesByPath[nextPath] = node
                }
                parentPath = nextPath
            }
            let node = ZarNode(name: namePart, isDirectory: entry.isDirectory)
            let parent = nodesByPath[parentPath] ?? root
            parent.children.append(node)
            nodesByPath[entry.path] = node
            if entry.isDirectory {
                // The following entries are separately walked by the source reader.
            } else {
                node.size = UInt64(entry.size)
                files.append((node, entry))
            }
        }

        let manager = FileManager.default
        try manager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let safeName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeName.isEmpty, safeName != ".", safeName != "..",
              !safeName.contains("/"), !safeName.contains("\\"), !safeName.contains(":") else {
            throw FileToolsError.invalidInput("Enter a valid ZAR archive name without path separators.")
        }
        let outputName = safeName.lowercased().hasSuffix(".zar") ? safeName : safeName + ".zar"
        let destination = outputDirectory.appendingPathComponent(outputName)
        guard !manager.fileExists(atPath: destination.path) else { throw ZarArchiveError.outputExists }
        let writer = try ZarWriter(url: destination, compressionLevel: compressionLevel)
        do {
            let total = max(files.reduce(UInt64(0)) { $0 + UInt64($1.1.size) }, 1)
            var completed: UInt64 = 0
            for (node, entry) in files.sorted(by: { $0.1.path.localizedStandardCompare($1.1.path) == .orderedAscending }) {
                try Task.checkCancellation()
                node.logicalOffset = writer.logicalStreamPosition
                try reader.forEachChunk(entry) { chunk in
                    try writer.append(chunk)
                    completed += UInt64(chunk.count)
                    progress?(entry.path, completed, total)
                }
            }
            _ = try writer.finish(root: root)
            _ = try ZarArchiveReader(url: destination).info()
            return destination
        } catch {
            try? manager.removeItem(at: destination)
            throw error
        }
    }

    static func verify(_ url: URL, progress: ((Int, Int) -> Void)? = nil) throws -> ZarArchiveInfo {
        let reader = try ZarArchiveReader(url: url)
        try reader.verify(progress: progress)
        return reader.info()
    }

    static func extract(_ url: URL, to destination: URL,
                        progress: ((Int, Int, String) -> Void)? = nil) throws -> ZarArchiveInfo {
        let reader = try ZarArchiveReader(url: url)
        do {
            try reader.verify()
            try reader.extract(to: destination, progress: progress)
            return reader.info()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

private extension Data {
    mutating func appendBE16(_ value: UInt16) {
        append(UInt8(value >> 8)); append(UInt8(value & 0xFF))
    }
    mutating func appendBE32(_ value: UInt32) {
        append(UInt8(value >> 24)); append(UInt8((value >> 16) & 0xFF)); append(UInt8((value >> 8) & 0xFF)); append(UInt8(value & 0xFF))
    }
    mutating func appendBE64(_ value: UInt64) {
        appendBE32(UInt32(value >> 32)); appendBE32(UInt32(value & 0xFFFF_FFFF))
    }
    func readBE16(at offset: Int) -> UInt16 {
        (UInt16(self[offset]) << 8) | UInt16(self[offset + 1])
    }
    func readBE32(at offset: Int) -> UInt32 {
        (UInt32(self[offset]) << 24) | (UInt32(self[offset + 1]) << 16) | (UInt32(self[offset + 2]) << 8) | UInt32(self[offset + 3])
    }
    func readBE64(at offset: Int) -> UInt64 {
        (UInt64(readBE32(at: offset)) << 32) | UInt64(readBE32(at: offset + 4))
    }
}
