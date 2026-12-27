import Compression
import Foundation

nonisolated enum ZIPArchiveError: LocalizedError, Sendable {
    case invalidArchive
    case entryNotFound(String)
    case unsupportedCompression(UInt16)
    case corruptedEntry(String)
    case decompressionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive:
            return "Arquivo EPUB inválido ou corrompido."
        case .entryNotFound(let path):
            return "Entrada não encontrada no EPUB: \(path)"
        case .unsupportedCompression(let method):
            return "Método de compressão ZIP não suportado (\(method))."
        case .corruptedEntry(let path):
            return "Entrada corrompida no EPUB: \(path)"
        case .decompressionFailed(let path):
            return "Falha ao descompactar: \(path)"
        }
    }
}

nonisolated struct ZIPArchive: Sendable {
    nonisolated struct Entry: Sendable {
        let name: String
        let compressionMethod: UInt16
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let localHeaderOffset: UInt32
    }

    private let data: Data
    private let entries: [String: Entry]
    private let normalizedEntries: [String: Entry]

    init(url: URL) throws {
        let rawData = try Data(contentsOf: url, options: .mappedIfSafe)
        try self.init(data: rawData)
    }

    init(data: Data) throws {
        self.data = data
        guard data.count >= 22 else {
            throw ZIPArchiveError.invalidArchive
        }

        let eocdOffset = try Self.findEndOfCentralDirectory(in: data)
        let entryCount = Int(Self.readUInt16(in: data, at: eocdOffset + 10))
        let cdOffset = Int(Self.readUInt32(in: data, at: eocdOffset + 16))
        let cdSize = Int(Self.readUInt32(in: data, at: eocdOffset + 12))

        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= data.count else {
            throw ZIPArchiveError.invalidArchive
        }

        var map: [String: Entry] = [:]
        var normalizedMap: [String: Entry] = [:]
        var cursor = cdOffset
        let cdEnd = cdOffset + cdSize

        for _ in 0..<entryCount {
            guard cursor + 46 <= cdEnd else { break }
            let signature = Self.readUInt32(in: data, at: cursor)
            guard signature == 0x02014B50 else {
                throw ZIPArchiveError.invalidArchive
            }

            let compressionMethod = Self.readUInt16(in: data, at: cursor + 10)
            let compressedSize = Self.readUInt32(in: data, at: cursor + 20)
            let uncompressedSize = Self.readUInt32(in: data, at: cursor + 24)
            let fileNameLength = Int(Self.readUInt16(in: data, at: cursor + 28))
            let extraFieldLength = Int(Self.readUInt16(in: data, at: cursor + 30))
            let commentLength = Int(Self.readUInt16(in: data, at: cursor + 32))
            let localHeaderOffset = Self.readUInt32(in: data, at: cursor + 42)

            let nameStart = cursor + 46
            let nameEnd = nameStart + fileNameLength
            let nextCursor = nameEnd + extraFieldLength + commentLength
            guard nextCursor <= data.count else {
                throw ZIPArchiveError.invalidArchive
            }

            let nameData = data[nameStart..<nameEnd]
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? ""

            let entry = Entry(
                name: name,
                compressionMethod: compressionMethod,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset
            )
            map[name] = entry
            normalizedMap[Self.normalizeKey(name)] = entry

            cursor = nextCursor
        }

        self.entries = map
        self.normalizedEntries = normalizedMap
    }

    func extractData(for path: String) throws -> Data {
        let entry: Entry
        if let exact = entries[path] {
            entry = exact
        } else if let normalized = normalizedEntries[Self.normalizeKey(path)] {
            entry = normalized
        } else {
            throw ZIPArchiveError.entryNotFound(path)
        }

        let localOffset = Int(entry.localHeaderOffset)
        guard localOffset + 30 <= data.count,
              Self.readUInt32(in: data, at: localOffset) == 0x04034B50 else {
            throw ZIPArchiveError.corruptedEntry(entry.name)
        }

        let localNameLength = Int(Self.readUInt16(in: data, at: localOffset + 26))
        let localExtraLength = Int(Self.readUInt16(in: data, at: localOffset + 28))
        let dataStart = localOffset + 30 + localNameLength + localExtraLength
        let compressedSize = Int(entry.compressedSize)
        let dataEnd = dataStart + compressedSize

        guard dataStart >= 0, dataEnd <= data.count else {
            throw ZIPArchiveError.corruptedEntry(entry.name)
        }

        let payload = data[dataStart..<dataEnd]

        switch entry.compressionMethod {
        case 0:
            return Data(payload)
        case 8:
            if entry.uncompressedSize == 0 && payload.isEmpty {
                return Data()
            }
            return try Self.inflateRawDeflate(
                payload,
                expectedSize: Int(entry.uncompressedSize),
                entryName: entry.name
            )
        default:
            throw ZIPArchiveError.unsupportedCompression(entry.compressionMethod)
        }
    }

    private static func findEndOfCentralDirectory(in data: Data) throws -> Int {
        let maxSearchLength = min(data.count, 65_557)
        let startIndex = data.count - 22
        let minIndex = data.count - maxSearchLength

        var index = startIndex
        while index >= minIndex {
            if readUInt32(in: data, at: index) == 0x06054B50 {
                return index
            }
            index -= 1
        }

        throw ZIPArchiveError.invalidArchive
    }

    private static func normalizeKey(_ path: String) -> String {
        let cleaned = path.replacingOccurrences(of: "\\", with: "/")
        let trimmed = cleaned.hasPrefix("/") ? String(cleaned.dropFirst()) : cleaned
        return trimmed.lowercased()
    }

    private static func readUInt16(in data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        let b0 = UInt16(data[base])
        let b1 = UInt16(data[base + 1]) << 8
        return b0 | b1
    }

    private static func readUInt32(in data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        let b0 = UInt32(data[base])
        let b1 = UInt32(data[base + 1]) << 8
        let b2 = UInt32(data[base + 2]) << 16
        let b3 = UInt32(data[base + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    private static func inflateRawDeflate(
        _ input: Data.SubSequence,
        expectedSize: Int,
        entryName: String
    ) throws -> Data {
        let chunkSize = 65_536
        var output = Data()
        if expectedSize > 0 && expectedSize < 64 * 1024 * 1024 {
            output.reserveCapacity(expectedSize)
        }

        let destinationBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { destinationBuffer.deallocate() }

        let dummyPointer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummyPointer.deallocate() }

        var stream = compression_stream(
            dst_ptr: destinationBuffer,
            dst_size: chunkSize,
            src_ptr: dummyPointer,
            src_size: 0,
            state: nil
        )

        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZIPArchiveError.decompressionFailed(entryName)
        }
        defer { compression_stream_destroy(&stream) }

        let result: Result<Data, ZIPArchiveError> = input.withUnsafeBytes { rawBuffer in
            let sourceBase = rawBuffer.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(dummyPointer)
            stream.src_ptr = sourceBase
            stream.src_size = rawBuffer.count

            while true {
                stream.dst_ptr = destinationBuffer
                stream.dst_size = chunkSize

                let flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                let status = compression_stream_process(&stream, flags)
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    output.append(destinationBuffer, count: produced)
                }

                switch status {
                case COMPRESSION_STATUS_OK:
                    if produced == 0 && stream.src_size == 0 {
                        return .success(output)
                    }
                    continue
                case COMPRESSION_STATUS_END:
                    return .success(output)
                default:
                    return .failure(.decompressionFailed(entryName))
                }
            }
        }

        return try result.get()
    }
}
