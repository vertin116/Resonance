import Foundation
import CryptoKit

enum MusicError: String, LocalizedError {
    case duplicate = "已在音乐库中"
    case protectedFile = "文件受 DRM 保护，无法播放"
    case invalid = "文件损坏或系统不支持此编码"
    case missing = "找不到应用内副本，请重新导入"
    case unsafe = "副本路径无效，已停止操作"
    var errorDescription: String? { rawValue }
}

struct ImportedFile: Sendable {
    let id: UUID
    let audio: URL
    let digest: String
    let bytes: Int64
    let tags: AudioTags
}

struct MusicFiles: Sendable {
    let root: URL
    var writeChunk: @Sendable (FileHandle, Data) throws -> Void = { try $0.write(contentsOf: $1) }
    private var manager: FileManager { .default }

    func folder(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func remove(_ id: UUID) throws {
        let path = folder(id)
        guard manager.fileExists(atPath: path.path) else { return }
        guard path.resolvingSymlinksInPath().standardizedFileURL.path == path.standardizedFileURL.path
        else { throw MusicError.unsafe }
        try manager.removeItem(at: path)
    }

    // Only UUID directories with our marker are eligible for crash recovery.
    func recover(live: Set<UUID>) throws {
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        for url in try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            guard let id = UUID(uuidString: url.lastPathComponent), !live.contains(id),
                  manager.fileExists(atPath: url.appendingPathComponent(".resonance").path)
            else { continue }
            try remove(id)
        }
    }

    func prepare(_ source: URL, progress: @Sendable (Double) async -> Void) async throws -> ImportedFile {
        try Task.checkCancellation()
        let id = UUID()
        let dir = folder(id)
        let ext = source.pathExtension.lowercased()
        guard ext.count <= 12, ext.allSatisfy({ $0.isLetter || $0.isNumber })
        else { throw MusicError.invalid }
        let audio = dir.appendingPathComponent(ext.isEmpty ? "audio" : "audio." + ext)
        try manager.createDirectory(at: dir, withIntermediateDirectories: false)
        do {
            try Data().write(to: dir.appendingPathComponent(".resonance"))
            let (digest, bytes) = try await copy(source, to: audio, progress: progress)
            try Task.checkCancellation()
            let tags = try await AudioTags.read(audio, fallback: source.deletingPathExtension().lastPathComponent)
            try Task.checkCancellation()
            return ImportedFile(id: id, audio: audio, digest: digest, bytes: bytes, tags: tags)
        } catch {
            try remove(id)
            throw error
        }
    }

    private func copy(_ source: URL, to url: URL,
                      progress: @Sendable (Double) async -> Void) async throws -> (String, Int64) {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let total = try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize
        try Data().write(to: url)
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        var count: Int64 = 0
        var hash = SHA256()
        var last = -1.0
        while let data = try input.read(upToCount: 512 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            try writeChunk(output, data)
            hash.update(data: data)
            count += Int64(data.count)
            if let total, total > 0 {
                let fraction = min(1, Double(count) / Double(total))
                if fraction - last >= 0.01 {
                    await progress(fraction)
                    last = fraction
                }
            }
        }
        guard count > 0 else { throw MusicError.invalid }
        try output.synchronize()
        return (hash.finalize().map { String(format: "%02x", $0) }.joined(), count)
    }
}
