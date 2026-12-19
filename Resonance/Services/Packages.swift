import Foundation
import ZIPFoundation
import CryptoKit

enum TransferError: String, LocalizedError {
    case path = "路径不安全、重名或层级过深"
    case size = "超出文件数量、大小或解压比例限制"
    case space = "本机可用空间不足"
    case integrity = "文件损坏或校验失败"
    case format = "文件类型不支持或内容无效"
    case wifi = "没有可用的私有 Wi-Fi 地址，请检查网络与局域网权限"
    case conflict = "文件同名，请改名重试"
    case busy = "正在执行其他导入，请稍后重试"
    var errorDescription: String? { rawValue }
}

enum PackageFiles {
    static let proprietary: Set<String> = ["mgg","mflac","qmc0","qmc3","qmcflac","qmcogg","qmc959","mgg1"]
    static let audio: Set<String> = proprietary.union(["mp3","flac","wav","aac","m4a","alac","aiff","aif","ogg","oga","opus","caf","mp4","wave"])
    static let art: Set<String> = ["jpg","jpeg","png","heic"]
    static let media = audio.union(art).union(["lrc","ttml","txt","elrc","xml"])
    static let limit = 2_147_483_648
    static var fm: FileManager { .default }
    static let staging = URL.temporaryDirectory.appendingPathComponent("ResonanceImports",isDirectory:true)
    static func scratch() throws -> URL {
        let folder = staging.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        return folder
    }

    static func destination(_ name: String, under root: URL) throws -> URL {
        let parts = name.split(separator:"/",omittingEmptySubsequences:false)
        guard (1...10).contains(parts.count), name.utf8.count < 900, !name.contains("\\"),
              !name.contains(":"), name.rangeOfCharacter(from:.controlCharacters) == nil,
              parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && $0.utf8.count <= 240 }) else {
            throw TransferError.path
        }
        var path = root
        for part in parts {
            path.appendPathComponent(String(part))
            if (try? path.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) == true { throw TransferError.path }
        }
        guard path.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path+"/") else { throw TransferError.path }
        return path
    }

    static func available(_ path: URL) -> Int64 {
        ((try? fm.attributesOfFileSystem(forPath:path.path)[.systemFreeSize]) as? NSNumber)?.int64Value ?? 0
    }

    static func check(size: UInt64, compressed: UInt64, remaining: Int64, backup: Bool = false) throws {
        guard size <= (backup ? 8_589_934_592 : UInt64(limit)), compressed > 0,
              Double(size) <= Double(compressed) * 150 else { throw TransferError.size }
        guard remaining > Int64(size) + 64*1024*1024 else { throw TransferError.space }
    }

    static func unpack(_ zip: URL, into root: URL, backup: Bool = false) throws -> [URL] {
        let archive = try Archive(url:zip,accessMode:.read)
        var files = [URL](), seen = Set<String>(), total: UInt64 = 0, count = 0
        for entry in archive {
            try Task.checkCancellation()
            count += 1
            guard count <= (backup ? 100000 : 2048) else { throw TransferError.size }
            guard entry.type != .symlink else { throw TransferError.path }
            let name = entry.type == .directory && entry.path.hasSuffix("/") ? String(entry.path.dropLast()) : entry.path
            let components = name.components(separatedBy:"/")
            guard components.count <= 10, !name.contains("\\"), !name.contains(":"),
                  !components.contains(where:{ $0.isEmpty || $0 == "." || $0 == ".." }) else { throw TransferError.path }
            if components.first == "__MACOSX" || components.contains(where:{ $0.hasPrefix(".") }) { continue }
            let file = try destination(name,under:root)
            guard entry.type == .file else { continue }
            guard backup || media.contains(file.pathExtension.lowercased()) else { continue }
            guard seen.insert(file.path.lowercased()).inserted, !fm.fileExists(atPath:file.path) else { throw TransferError.path }
            try check(size:entry.uncompressedSize,compressed:entry.compressedSize,remaining:available(root),backup:backup)
            total += entry.uncompressedSize
            guard total <= (backup ? 1_099_511_627_776 : 4_294_967_296) else { throw TransferError.size }
            try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data().write(to:file,options:.withoutOverwriting)
            let output = try FileHandle(forWritingTo:file)
            defer { try? output.close() }
            var bytes: UInt64 = 0
            let crc = try archive.extract(entry,bufferSize:131072) { data in
                try Task.checkCancellation()
                bytes += UInt64(data.count)
                guard bytes <= entry.uncompressedSize else { throw TransferError.size }
                try output.write(contentsOf:data)
            }
            guard bytes == entry.uncompressedSize, crc == entry.checksum else { throw TransferError.integrity }
            files.append(file)
        }
        guard !files.isEmpty else { throw TransferError.format }
        return files
    }

    static func list(_ source: URL, scratch: URL) async throws -> [URL] {
        let props = try source.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard props.isSymbolicLink != true else { throw TransferError.path }
        if props.isDirectory == true { return try directory(source) }
        if source.pathExtension.lowercased() != "zip" { return [source] }
        let folder = scratch.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        return try unpack(source,into:folder)
    }

    static func directory(_ source: URL) throws -> [URL] {
        guard let it = fm.enumerator(at:source,includingPropertiesForKeys:[.isSymbolicLinkKey,.isRegularFileKey],
                                     options:[.skipsHiddenFiles,.skipsPackageDescendants]) else { throw TransferError.path }
        var files = [URL]()
        for case let file as URL in it {
            try Task.checkCancellation()
            let facts = try file.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey])
            guard facts.isSymbolicLink != true else { throw TransferError.path }
            if it.level > 10 || files.count >= 4096 { throw TransferError.size }
            if facts.isRegularFile == true && media.contains(file.pathExtension.lowercased()) { files.append(file) }
        }
        return files.sorted { $0.path < $1.path }
    }

    static func cover(_ url: URL) async throws -> Data {
        let tmp = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".jpg")
        defer { try? fm.removeItem(at:tmp) }
        guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= 20*1024*1024,
              AudioTags.thumbnail(try Data(contentsOf:url),at:tmp) else { throw TransferError.format }
        return try Data(contentsOf:tmp)
    }

    #if DEBUG
    static func fixture(_ folder: URL, unsafe: Bool = false) throws -> URL {
        let wav = folder.appendingPathComponent("Harbor.wav")
        try TestTone.write(wav,frequency:311)
        let text = folder.appendingPathComponent("Harbor.lrc")
        try "[00:00]纸船停在小小的港湾".write(to:text,atomically:true,encoding:.utf8)
        let zip = folder.appendingPathComponent("Album.zip")
        let archive = try Archive(url:zip,accessMode:.create)
        try archive.addEntry(with:unsafe ? "../outside.wav" : "Album/Harbor.wav",fileURL:wav)
        try archive.addEntry(with:"Album/Harbor.lrc",fileURL:text,compressionMethod:.deflate)
        let cover = folder.appendingPathComponent("cover.jpg")
        if fm.fileExists(atPath:cover.path) { try archive.addEntry(with:"Album/cover.jpg",fileURL:cover) }
        return zip
    }
    #endif

    static func hash(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount:524288), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data:chunk)
        }
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }
}

enum DuplicatePolicy: String, Codable, CaseIterable, Sendable { case skip = "跳过", keep = "保留两份", replace = "更新相同副本" }

struct ImportSummary: Sendable, Codable {
    var songs = 0, covers = 0, lyrics = 0, duplicates = 0
    var errors = [String]()
    var text: String {
        let counts = "导入 \(songs) 首 · 歌词 \(lyrics) · 封面 \(covers) · 重复 \(duplicates) · 失败 \(errors.count)"
        return ([counts] + errors.prefix(8)).joined(separator:"\n")
    }
}
