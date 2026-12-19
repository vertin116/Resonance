import Foundation
import ImageIO
@preconcurrency import Network
import SwiftData

enum ResourceMatch {
    static func clean(_ stem:String) -> String {
        let result = stem.replacingOccurrences(of:#"(?i)(?:_(?:H|HQ|SQ|320K(?:bps)?|FLAC|无损|Hi-Res|Lossless))+$"#,
                                                with:"",options:.regularExpression)
        return result.isEmpty ? stem : result
    }

    static func singers(_ name:String) -> Set<String> {
        Set(LyricQuery.singers(name.replacingOccurrences(of:"_",with:"/")).map(Discovery.normalize).filter { !$0.isEmpty })
    }

    static func query(_ raw:SongFields, stem:String) -> SongFields {
        var fields = raw
        let title = Discovery.normalize(clean(raw.title))
        if let (name,artist) = FilenameHints.options(stem).first,
           title == Discovery.normalize(name) || raw.title == stem {
            fields.title = name
            let credits = artist.replacingOccurrences(of:"_",with:" / ")
            if !artist.isEmpty && singers(raw.artist).isSubset(of:singers(credits)) {
                fields.artist = credits
            }
        } else if raw.title == stem { fields.title = clean(stem) }
        return fields
    }

    static func version(_ text:String) -> Set<String> {
        let key = Discovery.normalize(text)
        return Set(["live","现场","翻唱","cover","remix","acoustic","instrumental","伴奏","重制","remaster","dj","混音","纯音乐"].filter { key.contains($0) })
    }

    static func same(_ a:SongFields,_ b:SongFields) -> Bool {
        !Discovery.normalize(a.title).isEmpty && Discovery.normalize(a.title) == Discovery.normalize(b.title)
            && !singers(a.artist).isEmpty && singers(a.artist) == singers(b.artist)
            && version(a.title + " " + a.album) == version(b.title + " " + b.album)
            && (a.album.isEmpty || Discovery.normalize(a.album) == Discovery.normalize(b.album))
            && (a.year.isEmpty || b.year.isEmpty || a.year == b.year)
    }

    static func cover(_ hits:[MetadataCandidate],query:SongFields,duration:Double) -> Bool {
        guard let first = hits.first, let release = first.release, first.source == "MusicBrainz",
              !query.album.isEmpty, same(query,first.fields), first.score >= 95,
              query.year.isEmpty || query.year == first.fields.year,
              let time = first.duration, duration > 0, abs(time-duration) < 2 else { return false }
        return hits.dropFirst().allSatisfy { $0.release == release || first.score - $0.score >= 6 }
    }

    static func explain(_ hit:MetadataCandidate,_ q:SongFields,_ duration:Double) -> String {
        let fields = hit.fields
        var reasons = [Discovery.normalize(fields.title) == Discovery.normalize(q.title) ? "同名" : "歌名有差异",
                       !singers(q.artist).isEmpty && singers(q.artist) == singers(fields.artist) ? "歌手一致" : "歌手待核对"]
        if !q.album.isEmpty { reasons.append(Discovery.normalize(q.album) == Discovery.normalize(fields.album) ? "同专辑" : "专辑有差异") }
        if version(fields.title + fields.album) != version(q.title + q.album) { reasons.append("版本有差异") }
        if let time = hit.duration { reasons.append(String(format:"时长差 %.1f 秒",abs(duration-time))) }
        if let release = hit.release { reasons.append("发行 " + release.uuidString.prefix(8)) }
        return reasons.joined(separator:" · ")
    }

    static func sharedAlbum(_ fields:[SongFields]) -> Bool {
        guard fields.count > 1 else { return fields.count == 1 }
        guard let first = fields.first, !first.album.isEmpty else { return false }
        let artist = first.albumArtist.isEmpty ? first.artist : first.albumArtist
        return !artist.isEmpty && fields.allSatisfy {
            $0.album == first.album && ($0.albumArtist.isEmpty ? $0.artist : $0.albumArtist) == artist && $0.year == first.year
        }
    }
}

struct ResourceInventory: Sendable {
    struct Item: Sendable {
        let id: UUID
        let art: URL?
        let embedded: String?
        let book: URL
    }
    var covers = Set<UUID>(), lyrics = Set<UUID>(), words = Set<UUID>(), broken = Set<UUID>()
    static func read(_ items:[Item]) async -> Self {
        var result = Self()
        for item in items {
            if Task.isCancelled { break }
            autoreleasepool {
                if let url = item.art {
                    if let source = CGImageSourceCreateWithURL(url as CFURL,nil),
                       CGImageSourceGetStatus(source) == .statusComplete,
                       CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
                                                                   kCGImageSourceThumbnailMaxPixelSize:8] as CFDictionary) != nil {
                        result.covers.insert(item.id)
                    } else { result.broken.insert(item.id) }
                }
                var book = LyricsBook()
                if FileManager.default.fileExists(atPath:item.book.path) {
                    guard let decoded = try? JSONDecoder().decode(LyricsBook.self,from:Data(contentsOf:item.book)),decoded.schema == 1
                    else { result.broken.insert(item.id); return }
                    book = decoded
                }
                if let raw = item.embedded, !raw.isEmpty, !book.hideEmbedded {
                    book.versions.insert(LyricVersion(id:item.id,name:"内嵌",source:.embedded,raw:raw),at:0)
                }
                if let active = book.active {
                    guard let doc = try? active.document() else { result.broken.insert(item.id); return }
                    result.lyrics.insert(item.id)
                    if doc.lines.contains(where:{ !$0.words.isEmpty && $0.words.map(\.text).joined() == $0.text }) {
                        result.words.insert(item.id)
                    }
                }
            }
        }
        return result
    }
}

@MainActor extension LibraryRepository {
    func inventory() async -> ResourceInventory {
        var items = [ResourceInventory.Item]()
        for (i,song) in tracks.enumerated() {
            if i.isMultiple(of:128) { await Task.yield() }
            guard song.modelContext === context else { continue }
            items.append(.init(id:song.id,art:artKey(song).url,embedded:song.lyrics,
                               book:files.folder(song.id).appendingPathComponent("lyrics.json")))
        }
        return await ResourceInventory.read(items)
    }
}

enum ResourceNetwork {
    static func wifi() async -> Bool {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                monitor.pathUpdateHandler = nil
                monitor.cancel()
                continuation.resume(returning:path.status == .satisfied && path.usesInterfaceType(.wifi))
            }
            monitor.start(queue:DispatchQueue(label:"Resonance.WiFi"))
        }
    }
}
