import Foundation

struct XDVDFSEntry: Identifiable, Sendable {
    let path: String
    let sector: UInt32
    let size: UInt32
    let isDirectory: Bool
    var id: String { path }
}

struct XboxDiscInfo: Sendable {
    let layout: String
    let partitionOffset: UInt64
    let entries: [XDVDFSEntry]
    let titleID: String?
    let mediaID: String?
    let version: String?

    var fileCount: Int { entries.filter { !$0.isDirectory }.count }
    var directoryCount: Int { entries.filter(\.isDirectory).count }
    var totalFileBytes: UInt64 { entries.filter { !$0.isDirectory }.reduce(0) { $0 + UInt64($1.size) } }
}

enum XDVDFSError: LocalizedError {
    case notXboxImage
    case corruptImage(String)
    case unsafePath(String)

    var errorDescription: String? {
        switch self {
        case .notXboxImage:
            return "This image does not contain a recognized Xbox XDVDFS volume descriptor."
        case .corruptImage(let detail):
            return "The Xbox disc directory is damaged or invalid: \(detail)"
        case .unsafePath(let path):
            return "The disc contains an unsafe file path and extraction was stopped: \(path)"
        }
    }
}

/// Read-only XDVDFS/XISO reader for Xbox and Xbox 360 game-disc data partitions.
/// It supports common raw/rebuilt images and the known XGD/GLOBAL partition offsets.
/// File payloads are copied in bounded chunks and all image ranges are checked.
final class XDVDFSReader {
    private static let sectorSize: UInt64 = 2_048
    private static let descriptorSize = 2_048
    private static let signature = Data("MICROSOFT*XBOX*MEDIA".utf8)
    private static let partitionCandidates: [(UInt64, UInt64, String)] = [
        (0, 0x1_0000, "Standard XISO / raw Xbox game partition"),
        (0, 0, "Rebuilt XISO with descriptor at sector zero"),
        (0x0FD9_0000, 0x1_0000, "GLOBAL / XGD2 Xbox 360 game partition"),
        (0x0208_0000, 0x1_0000, "XGD3 Xbox 360 game partition"),
        (0x0209_0000, 0x1_0000, "Alternate XGD3 Xbox 360 game partition"),
        (0x89D8_0000, 0x1_0000, "XGD2 hybrid Xbox 360 game partition"),
        (0x1830_0000, 0x1_0000, "XGD1 dual-layer Xbox game partition")
    ]

    private let handle: FileHandle
    private let fileSize: UInt64
    let partitionOffset: UInt64
    let layout: String
    private let rootSector: UInt32
    private let rootSize: UInt32

    static func recognizes(_ url: URL) -> Bool {
        (try? XDVDFSReader(url: url)) != nil
    }

    init(url: URL) throws {
        let opened = try FileHandle(forReadingFrom: url)
        let length = try opened.seekToEnd()
        self.handle = opened
        self.fileSize = length

        var detected: (UInt64, String, UInt32, UInt32)?
        for (partition, descriptorRelativeOffset, label) in Self.partitionCandidates {
            guard let descriptorOffset = partition.addingReporting(descriptorRelativeOffset),
                  descriptorOffset <= length,
                  UInt64(Self.descriptorSize) <= length - descriptorOffset else { continue }
            guard let descriptor = try? Self.read(from: opened, offset: descriptorOffset, count: Self.descriptorSize),
                  descriptor.count == Self.descriptorSize,
                  descriptor.prefix(20) == Self.signature,
                  descriptor.subdata(in: 0x7EC..<(0x7EC + 20)) == Self.signature else { continue }

            let rootSector = descriptor.readUInt32LE(at: 20)
            let rootSize = descriptor.readUInt32LE(at: 24)
            if rootSector == 0 && rootSize == 0 {
                detected = (partition, label, 0, 0)
                break
            }
            guard rootSector > 0, rootSize > 0, rootSize <= 64 * 1024 * 1024,
                  let rootOffset = partition.addingReporting(rootSector, multipliedBy: Self.sectorSize),
                  rootOffset <= length,
                  UInt64(rootSize) <= length - rootOffset else { continue }
            detected = (partition, label, rootSector, rootSize)
            break
        }

        guard let detected else {
            try? opened.close()
            throw XDVDFSError.notXboxImage
        }
        self.partitionOffset = detected.0
        self.layout = detected.1
        self.rootSector = detected.2
        self.rootSize = detected.3
    }

    deinit { try? handle.close() }

    func inspect() throws -> XboxDiscInfo {
        let entries = try listEntries()
        let executable = entries.first {
            !$0.isDirectory && URL(fileURLWithPath: $0.path).lastPathComponent.caseInsensitiveCompare("default.xex") == .orderedSame
        }
        let execution = try executable.flatMap { try readXEXExecutionInfo($0) }
        return XboxDiscInfo(
            layout: layout,
            partitionOffset: partitionOffset,
            entries: entries,
            titleID: execution?.titleID,
            mediaID: execution?.mediaID,
            version: execution?.version
        )
    }

    func listEntries() throws -> [XDVDFSEntry] {
        guard rootSize > 0 else { return [] }
        var output: [XDVDFSEntry] = []
        var visitedDirectoryKeys = Set<String>()
        try walkDirectory(sector: rootSector, size: rootSize, prefix: "", depth: 0,
                          visitedDirectoryKeys: &visitedDirectoryKeys, output: &output)
        guard output.count <= 500_000 else {
            throw XDVDFSError.corruptImage("the directory contains too many entries")
        }
        var uniquePaths = Set<String>()
        for entry in output {
            guard uniquePaths.insert(entry.path.lowercased()).inserted else {
                throw XDVDFSError.corruptImage("duplicate case-insensitive path: \(entry.path)")
            }
        }
        return output.sorted {
            let lhs = $0.path.lowercased()
            let rhs = $1.path.lowercased()
            return lhs == rhs ? $0.path < $1.path : lhs < rhs
        }
    }

    func extract(to destination: URL, skipSystemUpdate: Bool = false,
                 progress: ((Int, Int, String) -> Void)? = nil) throws {
        let entries = try listEntries()
        let manager = FileManager.default
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)

        let filtered = entries.filter { entry in
            guard skipSystemUpdate else { return true }
            return !entry.path.split(separator: "/").contains {
                String($0).caseInsensitiveCompare("$SystemUpdate") == .orderedSame
            }
        }

        for entry in filtered where entry.isDirectory {
            let path = try safeRelativePath(entry.path)
            try manager.createDirectory(at: destination.appendingPathComponent(path, isDirectory: true), withIntermediateDirectories: true)
        }

        let files = filtered.filter { !$0.isDirectory }
        for (index, entry) in files.enumerated() {
            try Task.checkCancellation()
            let relative = try safeRelativePath(entry.path)
            let target = destination.appendingPathComponent(relative)
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writeFile(entry, to: target)
            progress?(index + 1, files.count, entry.path)
        }
    }

    private func walkDirectory(sector: UInt32, size: UInt32, prefix: String, depth: Int,
                               visitedDirectoryKeys: inout Set<String>, output: inout [XDVDFSEntry]) throws {
        guard depth <= 64 else { throw XDVDFSError.corruptImage("directory nesting is too deep") }
        guard size > 0, size <= 64 * 1024 * 1024 else { throw XDVDFSError.corruptImage("invalid directory table size") }

        let key = "\(sector):\(size)"
        guard visitedDirectoryKeys.insert(key).inserted else { throw XDVDFSError.corruptImage("directory loop detected") }

        guard let tableOffset = partitionOffset.addingReporting(sector, multipliedBy: Self.sectorSize),
              tableOffset <= fileSize,
              UInt64(size) <= fileSize - tableOffset else {
            throw XDVDFSError.corruptImage("directory table points outside the image")
        }
        let table = try Self.read(from: handle, offset: tableOffset, count: Int(size))
        guard table.count == Int(size) else { throw XDVDFSError.corruptImage("truncated directory table") }

        var visitedNodes = Set<Int>()
        var pending = [0]
        var children: [(String, UInt32, UInt32, Bool)] = []
        while let offset = pending.popLast() {
            guard offset >= 0, offset + 14 <= table.count else {
                throw XDVDFSError.corruptImage("directory entry offset is out of range")
            }
            guard visitedNodes.insert(offset).inserted else {
                throw XDVDFSError.corruptImage("directory tree contains a circular pointer")
            }

            let left = table.readUInt16LE(at: offset)
            if offset == 0 && left == 0xFFFF { return } // all-0xFF empty-directory sentinel
            let right = table.readUInt16LE(at: offset + 2)
            let fileSector = table.readUInt32LE(at: offset + 4)
            let fileLength = table.readUInt32LE(at: offset + 8)
            let attributes = table[offset + 12]
            let nameLength = Int(table[offset + 13])
            guard nameLength > 0, offset + 14 + nameLength <= table.count else {
                throw XDVDFSError.corruptImage("invalid directory entry name length")
            }
            let nameData = table.subdata(in: (offset + 14)..<(offset + 14 + nameLength))
            let rawName = String(data: nameData, encoding: .isoLatin1) ?? String(decoding: nameData, as: UTF8.self)
            let isDotEntry = rawName == "." || rawName == ".."
            if !isDotEntry {
                guard let name = sanitizedDiscName(rawName) else {
                    throw XDVDFSError.unsafePath(rawName)
                }
                children.append((name, fileSector, fileLength, attributes & 0x10 != 0))
            }

            // XDVDFS subtree indexes are stored in four-byte units. Zero means absent;
            // 0xFFFF is only the all-0xFF empty-table sentinel at offset zero.
            if left != 0 && left != 0xFFFF { pending.append(Int(left) * 4) }
            if right != 0 && right != 0xFFFF { pending.append(Int(right) * 4) }
            guard output.count + children.count <= 500_000 else {
                throw XDVDFSError.corruptImage("entry count limit exceeded")
            }
        }

        for child in children.sorted(by: { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }) {
            let fullPath = prefix.isEmpty ? child.0 : prefix + "/" + child.0
            guard fullPath.utf8.count <= 4_096 else { throw XDVDFSError.unsafePath(fullPath) }
            if child.3 {
                output.append(XDVDFSEntry(path: fullPath, sector: child.1, size: child.2, isDirectory: true))
                try walkDirectory(sector: child.1, size: child.2, prefix: fullPath, depth: depth + 1,
                                  visitedDirectoryKeys: &visitedDirectoryKeys, output: &output)
            } else {
                guard let dataOffset = partitionOffset.addingReporting(child.1, multipliedBy: Self.sectorSize),
                      dataOffset <= fileSize,
                      UInt64(child.2) <= fileSize - dataOffset else {
                    throw XDVDFSError.corruptImage("file \(fullPath) points outside the image")
                }
                output.append(XDVDFSEntry(path: fullPath, sector: child.1, size: child.2, isDirectory: false))
            }
        }
    }

    func forEachChunk(_ entry: XDVDFSEntry, chunkSize: Int = 1 << 20,
                      handler: (Data) throws -> Void) throws {
        guard !entry.isDirectory, chunkSize > 0,
              let offset = partitionOffset.addingReporting(entry.sector, multipliedBy: Self.sectorSize),
              offset <= fileSize, UInt64(entry.size) <= fileSize - offset else {
            throw XDVDFSError.corruptImage("invalid file range for \(entry.path)")
        }
        try handle.seek(toOffset: offset)
        var remaining = UInt64(entry.size)
        while remaining > 0 {
            try Task.checkCancellation()
            let amount = Int(min(remaining, UInt64(chunkSize)))
            guard let data = try handle.read(upToCount: amount), !data.isEmpty else {
                throw XDVDFSError.corruptImage("unexpected end of file while reading \(entry.path)")
            }
            try handler(data)
            remaining -= UInt64(data.count)
        }
    }

    private func writeFile(_ entry: XDVDFSEntry, to destination: URL) throws {
        guard !entry.isDirectory,
              let offset = partitionOffset.addingReporting(entry.sector, multipliedBy: Self.sectorSize),
              offset <= fileSize,
              UInt64(entry.size) <= fileSize - offset else {
            throw XDVDFSError.corruptImage("invalid file range for \(entry.path)")
        }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw XDVDFSError.corruptImage("could not create output file \(entry.path)")
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try handle.seek(toOffset: offset)
        var remaining = UInt64(entry.size)
        while remaining > 0 {
            try Task.checkCancellation()
            let amount = Int(min(remaining, 1 << 20))
            guard let data = try handle.read(upToCount: amount), !data.isEmpty else {
                throw XDVDFSError.corruptImage("unexpected end of file while reading \(entry.path)")
            }
            try output.write(contentsOf: data)
            remaining -= UInt64(data.count)
        }
    }

    private func readXEXExecutionInfo(_ entry: XDVDFSEntry) throws -> (titleID: String, mediaID: String, version: String)? {
        guard entry.size >= 0x18,
              let xexOffset = partitionOffset.addingReporting(entry.sector, multipliedBy: Self.sectorSize) else { return nil }
        let header = try Self.read(from: handle, offset: xexOffset, count: min(Int(entry.size), 0x1000))
        guard header.count >= 0x18, header.prefix(4) == Data("XEX2".utf8) else { return nil }
        let count = Int(header.readUInt32BE(at: 0x14))
        guard count <= 256, 0x18 + count * 8 <= header.count else { return nil }

        for index in 0..<count {
            let base = 0x18 + index * 8
            let key = header.readUInt32BE(at: base)
            guard key == 0x0004_0006 else { continue }
            let dataOffset = UInt64(header.readUInt32BE(at: base + 4))
            guard dataOffset + 20 <= UInt64(entry.size),
                  let executionOffset = xexOffset.addingReporting(dataOffset) else { return nil }
            let execution = try Self.read(from: handle, offset: executionOffset, count: 20)
            guard execution.count == 20 else { return nil }
            let media = execution.readUInt32BE(at: 0)
            let version = execution.readUInt32BE(at: 4)
            let title = execution.readUInt32BE(at: 12)
            return (
                String(format: "%08X", title),
                String(format: "%08X", media),
                String(format: "%08X", version)
            )
        }
        return nil
    }

    private func safeRelativePath(_ path: String) throws -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") }) else {
            throw XDVDFSError.unsafePath(path)
        }
        return parts.map(String.init).joined(separator: "/")
    }

    private func sanitizedDiscName(_ name: String) -> String? {
        let clean = name.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != ".", clean != "..",
              !clean.contains("/"), !clean.contains("\\"), !clean.contains(":"),
              !clean.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return clean
    }

    private static func read(from handle: FileHandle, offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: count) ?? Data()
    }
}

private extension Data {
    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset]) | (UInt32(self[offset + 1]) << 8) |
        (UInt32(self[offset + 2]) << 16) | (UInt32(self[offset + 3]) << 24)
    }

    func readUInt32BE(at offset: Int) -> UInt32 {
        (UInt32(self[offset]) << 24) | (UInt32(self[offset + 1]) << 16) |
        (UInt32(self[offset + 2]) << 8) | UInt32(self[offset + 3])
    }
}

private extension UInt64 {
    func addingReporting(_ sector: UInt32, multipliedBy multiplier: UInt64) -> UInt64? {
        let (delta, firstOverflow) = UInt64(sector).multipliedReportingOverflow(by: multiplier)
        let (result, secondOverflow) = addingReportingOverflow(delta)
        return firstOverflow || secondOverflow ? nil : result
    }

    func addingReporting(_ other: UInt64) -> UInt64? {
        let (result, overflow) = addingReportingOverflow(other)
        return overflow ? nil : result
    }
}
