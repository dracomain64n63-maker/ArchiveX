import Foundation
import CommonCrypto

struct FileHashResults: Sendable {
    let fileSize: UInt64
    let crc32: String
    let md5: String
    let sha1: String
    let sha256: String
}

enum FileToolsError: LocalizedError {
    case invalidInput(String)
    case malformedPatch(String)
    case checksumMismatch(String)
    case fileTooLarge(String)
    case outputExists

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message), .malformedPatch(let message), .checksumMismatch(let message), .fileTooLarge(let message):
            return message
        case .outputExists:
            return "The output file already exists. Choose a different name."
        }
    }
}

enum FileHashService {
    static func calculate(_ url: URL) throws -> FileHashResults {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var crc = CRC32Accumulator()
        var md5 = CC_MD5_CTX()
        var sha1 = CC_SHA1_CTX()
        var sha256 = CC_SHA256_CTX()
        CC_MD5_Init(&md5)
        CC_SHA1_Init(&sha1)
        CC_SHA256_Init(&sha256)
        var total: UInt64 = 0

        while true {
            let data = try handle.read(upToCount: 1 << 20) ?? Data()
            if data.isEmpty { break }
            total += UInt64(data.count)
            crc.update(data)
            data.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                let length = CC_LONG(data.count)
                CC_MD5_Update(&md5, base, length)
                CC_SHA1_Update(&sha1, base, length)
                CC_SHA256_Update(&sha256, base, length)
            }
        }

        var md5Bytes = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        var sha1Bytes = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        var sha256Bytes = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_MD5_Final(&md5Bytes, &md5)
        CC_SHA1_Final(&sha1Bytes, &sha1)
        CC_SHA256_Final(&sha256Bytes, &sha256)

        return FileHashResults(
            fileSize: total,
            crc32: String(format: "%08X", crc.finalize()),
            md5: hex(md5Bytes),
            sha1: hex(sha1Bytes),
            sha256: hex(sha256Bytes)
        )
    }

    static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
}

struct CRC32Accumulator {
    private static let lookupTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = (value & 1) == 1 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1 }
        return value
    }
    private var value: UInt32 = 0xFFFF_FFFF

    mutating func update(_ data: Data) {
        for byte in data {
            let tableIndex = Int((value ^ UInt32(byte)) & 0xFF)
            value = (value >> 8) ^ Self.lookupTable[tableIndex]
        }
    }

    func finalize() -> UInt32 { value ^ 0xFFFF_FFFF }

    static func checksum(_ data: Data) -> UInt32 {
        var accumulator = CRC32Accumulator()
        accumulator.update(data)
        return accumulator.finalize()
    }
}

enum HexDumpService {
    static func makeDump(for url: URL, maximumBytes: Int = 4_096) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumBytes) ?? Data()
        var lines: [String] = []
        for offset in stride(from: 0, to: data.count, by: 16) {
            let end = min(offset + 16, data.count)
            let bytes = data[offset..<end]
            let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            let padded = hex.padding(toLength: 47, withPad: " ", startingAt: 0)
            let ascii = String(bytes.map { byte in
                (byte >= 0x20 && byte <= 0x7E) ? Character(UnicodeScalar(byte)) : "."
            })
            lines.append(String(format: "%08X  %@  |%@|", offset, padded, ascii))
        }
        return lines.joined(separator: "\n")
    }
}

enum SplitJoinService {
    static func split(_ source: URL, chunkSizeMiB: Int, into directory: URL) throws -> [URL] {
        guard (1...2_048).contains(chunkSizeMiB) else {
            throw FileToolsError.invalidInput("Choose a split size between 1 MiB and 2,048 MiB.")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let chunkSize = chunkSizeMiB * 1_048_576
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var outputs: [URL] = []
        var index = 1
        var pending = Data()
        var reachedEOF = false

        do {
            repeat {
                guard index <= 9_999 else {
                    throw FileToolsError.fileTooLarge("This split would require more than 9,999 parts.")
                }
                let target = directory.appendingPathComponent(String(format: "%@.part%04d", source.lastPathComponent, index))
                guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
                    throw FileToolsError.outputExists
                }
                outputs.append(target)
                let output = try FileHandle(forWritingTo: target)
                var partBytes = 0
                do {
                    if !pending.isEmpty {
                        try output.write(contentsOf: pending)
                        partBytes += pending.count
                        pending.removeAll(keepingCapacity: true)
                    }
                    while partBytes < chunkSize {
                        let amount = min(1 << 20, chunkSize - partBytes)
                        let data = try input.read(upToCount: amount) ?? Data()
                        if data.isEmpty {
                            reachedEOF = true
                            break
                        }
                        try output.write(contentsOf: data)
                        partBytes += data.count
                    }
                    if !reachedEOF && partBytes == chunkSize {
                        pending = try input.read(upToCount: 1) ?? Data()
                        reachedEOF = pending.isEmpty
                    }
                    try output.close()
                } catch {
                    try? output.close()
                    throw error
                }
                index += 1
                if reachedEOF { break }
            } while true
            return outputs
        } catch {
            for url in outputs { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    static func join(_ parts: [URL], to output: URL) throws -> URL {
        guard !parts.isEmpty else { throw FileToolsError.invalidInput("Select the split parts to join.") }
        let indexed = try parts.map { url -> (Int, String, URL) in
            let name = url.lastPathComponent
            guard let range = name.range(of: #"\.part([0-9]{4})$"#, options: .regularExpression),
                  let number = Int(name[range].dropFirst(5)) else {
                throw FileToolsError.invalidInput("Every part must end in .part0001, .part0002, and so on.")
            }
            return (number, String(name[..<range.lowerBound]), url)
        }.sorted { $0.0 < $1.0 }
        guard indexed.map(\.0) == Array(1...indexed.count) else {
            throw FileToolsError.invalidInput("The part set has a missing, duplicate, or out-of-order segment.")
        }
        guard Set(indexed.map(\.1)).count == 1 else {
            throw FileToolsError.invalidInput("All selected parts must share the same original filename.")
        }
        guard !FileManager.default.fileExists(atPath: output.path) else { throw FileToolsError.outputExists }
        guard FileManager.default.createFile(atPath: output.path, contents: nil) else {
            throw FileToolsError.invalidInput("Could not create the joined output file.")
        }
        let destination = try FileHandle(forWritingTo: output)
        do {
            for (_, _, part) in indexed {
                try Task.checkCancellation()
                let input = try FileHandle(forReadingFrom: part)
                do {
                    while true {
                        let data = try input.read(upToCount: 1 << 20) ?? Data()
                        if data.isEmpty { break }
                        try destination.write(contentsOf: data)
                    }
                    try input.close()
                } catch {
                    try? input.close()
                    throw error
                }
            }
            try destination.close()
            return output
        } catch {
            try? destination.close()
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }
}

enum FilePatchService {
    private static let maximumPatchableBytes = 512 * 1_048_576

    static func apply(patchURL: URL, sourceURL: URL, outputURL: URL) throws -> URL {
        let patch = try Data(contentsOf: patchURL, options: .mappedIfSafe)
        let source = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        guard patch.count <= maximumPatchableBytes, source.count <= maximumPatchableBytes else {
            throw FileToolsError.fileTooLarge("Patch application is limited to 512 MiB per input/output in this build.")
        }
        guard !FileManager.default.fileExists(atPath: outputURL.path) else { throw FileToolsError.outputExists }

        let result: Data
        if patch.starts(with: Data("PATCH".utf8)) {
            result = try applyIPS(patch, to: source)
        } else if patch.starts(with: Data("BPS1".utf8)) {
            result = try applyBPS(patch, to: source)
        } else if patch.starts(with: Data("UPS1".utf8)) {
            result = try applyUPS(patch, to: source)
        } else {
            throw FileToolsError.invalidInput("The selected patch is not a recognized IPS, BPS, or UPS file.")
        }
        try result.write(to: outputURL, options: .atomic)
        return outputURL
    }

    private static func applyIPS(_ patch: Data, to source: Data) throws -> Data {
        guard patch.count >= 8 else { throw FileToolsError.malformedPatch("The IPS patch is incomplete.") }
        var output = source
        var cursor = 5
        let endMarker = [UInt8]([0x45, 0x4F, 0x46])
        var sawEnd = false
        while cursor + 3 <= patch.count {
            let recordStart = cursor
            let offset = Int(patch.readUInt24BE(at: cursor)); cursor += 3
            if patch[cursor - 3..<cursor].elementsEqual(endMarker) {
                sawEnd = true
                break
            }
            guard cursor + 2 <= patch.count else { throw FileToolsError.malformedPatch("IPS record is truncated.") }
            let count = Int(patch.readUInt16BE(at: cursor)); cursor += 2
            var bytes = Data()
            if count == 0 {
                guard cursor + 3 <= patch.count else { throw FileToolsError.malformedPatch("IPS RLE record is truncated.") }
                let runLength = Int(patch.readUInt16BE(at: cursor)); cursor += 2
                let value = patch[cursor]; cursor += 1
                guard runLength > 0 else { throw FileToolsError.malformedPatch("IPS RLE record has a zero length.") }
                bytes = Data(repeating: value, count: runLength)
            } else {
                guard cursor + count <= patch.count else { throw FileToolsError.malformedPatch("IPS data record is truncated.") }
                bytes = patch.subdata(in: cursor..<(cursor + count)); cursor += count
            }
            let (required, overflow) = offset.addingReportingOverflow(bytes.count)
            guard !overflow, required <= maximumPatchableBytes else { throw FileToolsError.fileTooLarge("The IPS patch expands the output beyond 512 MiB.") }
            if output.count < required { output.append(Data(repeating: 0, count: required - output.count)) }
            output.replaceSubrange(offset..<required, with: bytes)
            if cursor <= recordStart { throw FileToolsError.malformedPatch("IPS parser did not advance.") }
        }
        guard sawEnd else { throw FileToolsError.malformedPatch("IPS end marker is missing.") }
        // Optional 3-byte truncation/extension field after EOF.
        if patch.count - cursor == 3 {
            let finalSize = Int(patch.readUInt24BE(at: cursor))
            guard finalSize <= maximumPatchableBytes else { throw FileToolsError.fileTooLarge("IPS output exceeds 512 MiB.") }
            if finalSize < output.count { output = output.prefix(finalSize) }
            else if finalSize > output.count { output.append(Data(repeating: 0, count: finalSize - output.count)) }
        } else if cursor != patch.count {
            throw FileToolsError.malformedPatch("IPS patch has unexpected trailing bytes.")
        }
        return output
    }

    private static func applyBPS(_ patch: Data, to source: Data) throws -> Data {
        guard patch.count >= 16 else { throw FileToolsError.malformedPatch("The BPS patch is incomplete.") }
        let patchEnd = patch.count - 12
        let storedPatchCRC = patch.readUInt32LE(at: patch.count - 4)
        guard CRC32Accumulator.checksum(patch.prefix(patch.count - 4)) == storedPatchCRC else {
            throw FileToolsError.checksumMismatch("The BPS patch checksum is invalid.")
        }
        var cursor = 4
        let sourceSize = try decodeBPSNumber(patch, cursor: &cursor, limit: patchEnd)
        let targetSize = try decodeBPSNumber(patch, cursor: &cursor, limit: patchEnd)
        let metadataSize = try decodeBPSNumber(patch, cursor: &cursor, limit: patchEnd)
        guard sourceSize == UInt64(source.count) else { throw FileToolsError.checksumMismatch("The selected source file has the wrong size for this BPS patch.") }
        guard targetSize <= UInt64(maximumPatchableBytes), metadataSize <= UInt64(patchEnd - cursor) else {
            throw FileToolsError.fileTooLarge("The BPS output is too large, or its metadata length is invalid.")
        }
        cursor += Int(metadataSize)
        let storedSourceCRC = patch.readUInt32LE(at: patch.count - 12)
        let storedTargetCRC = patch.readUInt32LE(at: patch.count - 8)
        guard CRC32Accumulator.checksum(source) == storedSourceCRC else {
            throw FileToolsError.checksumMismatch("The source file CRC32 does not match this BPS patch.")
        }

        var output = Data(count: Int(targetSize))
        var out = 0
        var sourceRelative: Int64 = 0
        var targetRelative: Int64 = 0
        while cursor < patchEnd {
            let command = try decodeBPSNumber(patch, cursor: &cursor, limit: patchEnd)
            let action = Int(command & 3)
            let length64 = (command >> 2) + 1
            guard length64 <= UInt64(output.count - out) else { throw FileToolsError.malformedPatch("A BPS command writes beyond the declared output size.") }
            let length = Int(length64)
            switch action {
            case 0: // SourceRead copies bytes at the same output offset.
                guard out <= source.count, length <= source.count - out else {
                    throw FileToolsError.malformedPatch("BPS SourceRead points beyond the source file.")
                }
                output.replaceSubrange(out..<(out + length), with: source[out..<(out + length)])
                out += length
            case 1: // TargetRead
                guard cursor + length <= patchEnd else { throw FileToolsError.malformedPatch("BPS literal data is truncated.") }
                output.replaceSubrange(out..<(out + length), with: patch.subdata(in: cursor..<(cursor + length)))
                cursor += length
                out += length
            case 2: // SourceCopy
                let relative = try decodeBPSSigned(patch, cursor: &cursor, limit: patchEnd)
                let (next, overflow) = sourceRelative.addingReportingOverflow(relative)
                guard !overflow, next >= 0 else {
                    throw FileToolsError.malformedPatch("BPS SourceCopy points outside the source file.")
                }
                let (end, endOverflow) = next.addingReportingOverflow(Int64(length))
                guard !endOverflow, end <= Int64(source.count) else {
                    throw FileToolsError.malformedPatch("BPS SourceCopy points outside the source file.")
                }
                sourceRelative = next
                output.replaceSubrange(out..<(out + length), with: source[Int(next)..<Int(end)])
                sourceRelative = end
                out += length
            case 3: // TargetCopy; byte-wise to support overlapping references
                let relative = try decodeBPSSigned(patch, cursor: &cursor, limit: patchEnd)
                let (next, overflow) = targetRelative.addingReportingOverflow(relative)
                guard !overflow, next >= 0, next < Int64(out) else {
                    throw FileToolsError.malformedPatch("BPS TargetCopy points outside data already written.")
                }
                targetRelative = next
                for _ in 0..<length {
                    guard targetRelative >= 0, targetRelative < Int64(out) else {
                        throw FileToolsError.malformedPatch("BPS TargetCopy references unwritten data.")
                    }
                    output[out] = output[Int(targetRelative)]
                    out += 1
                    targetRelative += 1
                }
            default:
                throw FileToolsError.malformedPatch("Unknown BPS command.")
            }
        }
        guard out == output.count else { throw FileToolsError.malformedPatch("The BPS patch did not produce its declared output size.") }
        guard CRC32Accumulator.checksum(output) == storedTargetCRC else {
            throw FileToolsError.checksumMismatch("The patched output CRC32 does not match the BPS target checksum.")
        }
        return output
    }

    private static func applyUPS(_ patch: Data, to source: Data) throws -> Data {
        guard patch.count >= 18 else { throw FileToolsError.malformedPatch("The UPS patch is incomplete.") }
        let patchEnd = patch.count - 12
        let patchCRC = patch.readUInt32LE(at: patch.count - 4)
        guard CRC32Accumulator.checksum(patch.prefix(patch.count - 4)) == patchCRC else {
            throw FileToolsError.checksumMismatch("The UPS patch checksum is invalid.")
        }
        let firstCRC = patch.readUInt32LE(at: patch.count - 12)
        let secondCRC = patch.readUInt32LE(at: patch.count - 8)
        var cursor = 4
        let firstSize = try decodeBPSNumber(patch, cursor: &cursor, limit: patchEnd)
        let secondSize = try decodeBPSNumber(patch, cursor: &cursor, limit: patchEnd)
        let actualCRC = CRC32Accumulator.checksum(source)
        let outputSize: UInt64
        let expectedOutputCRC: UInt32
        if firstSize == UInt64(source.count) && firstCRC == actualCRC {
            outputSize = secondSize
            expectedOutputCRC = secondCRC
        } else if secondSize == UInt64(source.count) && secondCRC == actualCRC {
            outputSize = firstSize
            expectedOutputCRC = firstCRC
        } else {
            throw FileToolsError.checksumMismatch("The source file does not match either side of this UPS patch.")
        }
        guard outputSize <= UInt64(maximumPatchableBytes) else { throw FileToolsError.fileTooLarge("The UPS output is larger than 512 MiB.") }
        var output = Data(count: Int(outputSize))
        output.replaceSubrange(0..<min(source.count, output.count), with: source.prefix(min(source.count, output.count)))

        var absoluteOffset: UInt64 = 0
        while cursor < patchEnd {
            let delta = try decodeBPSNumber(patch, cursor: &cursor, limit: patchEnd)
            let (start, overflow) = absoluteOffset.addingReportingOverflow(delta)
            guard !overflow else { throw FileToolsError.malformedPatch("UPS offset overflow.") }
            absoluteOffset = start
            var recordEnded = false
            while cursor < patchEnd {
                let value = patch[cursor]
                cursor += 1
                if value == 0 {
                    recordEnded = true
                    let (nextOffset, offsetOverflow) = absoluteOffset.addingReportingOverflow(1)
                    guard !offsetOverflow, nextOffset <= UInt64(max(source.count, output.count)) + 1 else {
                        throw FileToolsError.malformedPatch("UPS delta offset is outside the source and target files.")
                    }
                    absoluteOffset = nextOffset
                    break
                }
                guard absoluteOffset < UInt64(max(source.count, output.count)) else {
                    throw FileToolsError.malformedPatch("UPS delta offset is outside the source and target files.")
                }
                if absoluteOffset < UInt64(output.count) {
                    output[Int(absoluteOffset)] ^= value
                }
                let (nextOffset, offsetOverflow) = absoluteOffset.addingReportingOverflow(1)
                guard !offsetOverflow else { throw FileToolsError.malformedPatch("UPS offset overflow.") }
                absoluteOffset = nextOffset
            }
            guard recordEnded else { throw FileToolsError.malformedPatch("UPS delta record has no terminator.") }
        }
        guard CRC32Accumulator.checksum(output) == expectedOutputCRC else {
            throw FileToolsError.checksumMismatch("The patched output CRC32 does not match the UPS checksum.")
        }
        return output
    }

    private static func decodeBPSNumber(_ data: Data, cursor: inout Int, limit: Int) throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 1
        while true {
            guard cursor < limit else { throw FileToolsError.malformedPatch("Patch variable-length integer is truncated.") }
            let byte = data[cursor]
            cursor += 1
            let addend = UInt64(byte & 0x7F).multipliedReportingOverflow(by: shift)
            guard !addend.overflow else { throw FileToolsError.malformedPatch("Patch integer overflow.") }
            let (newResult, sumOverflow) = result.addingReportingOverflow(addend.partialValue)
            guard !sumOverflow else { throw FileToolsError.malformedPatch("Patch integer overflow.") }
            result = newResult
            if byte & 0x80 != 0 { return result }
            let (newShift, shiftOverflow) = shift.multipliedReportingOverflow(by: 128)
            guard !shiftOverflow else { throw FileToolsError.malformedPatch("Patch integer overflow.") }
            shift = newShift
            let (withBias, biasOverflow) = result.addingReportingOverflow(shift)
            guard !biasOverflow else { throw FileToolsError.malformedPatch("Patch integer overflow.") }
            result = withBias
        }
    }

    private static func decodeBPSSigned(_ data: Data, cursor: inout Int, limit: Int) throws -> Int64 {
        let value = try decodeBPSNumber(data, cursor: &cursor, limit: limit)
        guard value >> 1 <= UInt64(Int64.max - 1) else {
            throw FileToolsError.malformedPatch("Patch relative offset is out of range.")
        }
        let magnitude = Int64(value >> 1)
        return (value & 1) == 1 ? -(magnitude + 1) : magnitude
    }
}

private extension Data {
    func readUInt16BE(at offset: Int) -> UInt16 {
        (UInt16(self[offset]) << 8) | UInt16(self[offset + 1])
    }

    func readUInt24BE(at offset: Int) -> UInt32 {
        (UInt32(self[offset]) << 16) | (UInt32(self[offset + 1]) << 8) | UInt32(self[offset + 2])
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset]) | (UInt32(self[offset + 1]) << 8) |
        (UInt32(self[offset + 2]) << 16) | (UInt32(self[offset + 3]) << 24)
    }
}
