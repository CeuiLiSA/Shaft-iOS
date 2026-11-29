import Foundation

/// Android's .shaftsnap is a ZIP with a manifest, metadata and relative asset paths.
enum SnapshotArchive {
    static let byteLimit = 512 * 1024 * 1024

    static func extract(_ source: URL, into directory: URL) throws {
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= byteLimit else { throw ZipReader.ZipError.tooLarge }
        let archive = try Data(contentsOf: source, options: .mappedIfSafe)
        var paths = Set<String>()
        try ZipReader.forEachFile(in: archive, totalLimit: byteLimit) { name, bytes in
            let key = name.precomposedStringWithCanonicalMapping.lowercased()
            guard paths.insert(key).inserted else { throw SnapshotError.invalidArchive }
            let file = try resolve(name, in: directory)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file, options: .atomic)
        }
    }

    static func resolve(_ path: String, in directory: URL) throws -> URL {
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.utf8.count < 1024, !path.contains("\\"), !path.contains(":"),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !segments.isEmpty,
              segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 })
        else { throw SnapshotError.invalidArchive }
        return segments.reduce(directory) { $0.appending(path: String($1)) }
    }

    static func write(from directory: URL, files: [URL], to destination: URL) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let file = try FileHandle(forWritingTo: destination)
        defer { try? file.close() }
        var offset: UInt32 = 0
        var central = Data()
        let prefix = directory.path + "/"
        for url in files {
            try Task.checkCancellation()
            let name = Data(url.path.dropFirst(prefix.count).utf8)
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard !name.isEmpty, name.count < 1024, data.count <= 128 * 1024 * 1024,
                  Int(offset) + data.count < byteLimit else { throw ZipReader.ZipError.tooLarge }
            let size = UInt32(data.count)
            let crc = ZipReader.checksum(data)
            var common = Data()
            common.zip16(20) // version needed
            common.zip16(0x0800) // Unicode names
            common.zip16(0) // stored
            common.zip16(0) // time
            common.zip16(0x21) // January 1, 1980
            common.zip32(crc)
            common.zip32(size)
            common.zip32(size)
            common.zip16(UInt16(name.count))
            common.zip16(0)
            var header = Data()
            header.zip32(0x04034b50)
            header.append(common)
            header.append(name)
            try file.write(contentsOf: header)
            try file.write(contentsOf: data)
            central.zip32(0x02014b50)
            central.zip16(20) // version made by
            central.append(common)
            central.zip16(0) // comment
            central.zip16(0) // disk
            central.zip16(0) // internal attributes
            central.zip32(0) // external attributes
            central.zip32(offset)
            central.append(name)
            offset += UInt32(header.count) + size
        }
        guard files.count < 16_384, Int(offset) + central.count + 22 <= byteLimit else { throw ZipReader.ZipError.tooLarge }
        let count = UInt16(files.count)
        var end = Data()
        end.zip32(0x06054b50)
        end.zip16(0)
        end.zip16(0)
        end.zip16(count)
        end.zip16(count)
        end.zip32(UInt32(central.count))
        end.zip32(offset)
        end.zip16(0)
        try file.write(contentsOf: central)
        try file.write(contentsOf: end)
        try file.synchronize()
    }
}

private extension Data {
    mutating func zip16(_ value: UInt16) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
    mutating func zip32(_ value: UInt32) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}
