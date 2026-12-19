import Foundation
import CryptoKit
import SwiftData

struct ResourceJournal: Codable, Sendable {
    struct Entry: Identifiable, Codable, Sendable {
        var id = UUID()
        let song: UUID
        let kind: MatchKind
        let query: SongFields
        let duration: Double
        var hits = [MetadataCandidate]()
        var status = "等待搜索"
        var updated = Date()
        var queued = false
        var review = false
        var local = false
        var automatic = false
        var coverOnly = false
    }
    struct Receipt: Identifiable, Codable, Sendable {
        var id = UUID()
        var song: UUID
        var kind: MatchKind
        var title: String
        var source: String
        var score: Int
        var version: String
        var confirmed: Bool
        var date = Date()
        var undo: String?
    }
    var jobs: [Entry]
    var failed: Set<UUID>
    var receipts: [Receipt]

    static func path(_ files:MusicFiles) -> URL {
        files.root.deletingLastPathComponent().appendingPathComponent("ResourceTask.json")
    }
    func write(_ files:MusicFiles) throws {
        var copy = self
        // Search responses live in memory. Recovery never silently submits another query.
        for i in jobs.indices where !jobs[i].hits.isEmpty {
            copy.jobs[i].hits = []
            if jobs[i].review { copy.jobs[i].status = jobs[i].local ? "请重新选择本地文件" : "待确认 · 请重新查询" }
        }
        try JSONEncoder().encode(copy).write(to:Self.path(files),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
}

@MainActor extension BatchSearch {
    func restore(_ db:LibraryRepository) {
        let path = ResourceJournal.path(db.files)
        guard FileManager.default.fileExists(atPath:path.path) else { return }
        do {
            let saved = try JSONDecoder().decode(ResourceJournal.self,from:Data(contentsOf:path))
            let ids = Set(db.tracks.map(\.id))
            jobs = saved.jobs.filter { ids.contains($0.song) }
            receipts = saved.receipts.filter { ids.contains($0.song) }
            failed = saved.failed.intersection(jobs.map(\.id))
            for i in jobs.indices where jobs[i].queued { jobs[i].status = "等待恢复" }
            summary = "已恢复 \(jobs.count) 项记录"
        } catch { summary = "补全记录读取失败 · " + error.localizedDescription }
    }
    func save(_ db:LibraryRepository) {
        do { try ResourceJournal(jobs:jobs,failed:failed,receipts:receipts).write(db.files) }
        catch { summary = "补全记录保存失败 · " + error.localizedDescription }
    }

    func record(_ song:Track,_ hit:MetadataCandidate,undo:String? = nil,db:LibraryRepository) {
        let kind: MatchKind = hit.lyrics == nil ? .metadata : .lyrics
        let version = hit.release?.uuidString ?? hit.fields.title + " · " + hit.fields.artist + " · " + hit.fields.album
        if task == nil { refresh = UUID() }
        receipts.append(.init(song:song.id,kind:kind,title:song.title,source:hit.source,score:hit.score,
                              version:version,confirmed:undo == nil,undo:undo))
        for i in jobs.indices where jobs[i].song == song.id && jobs[i].kind == kind {
            jobs[i].review = false
            jobs[i].hits = []
            jobs[i].queued = false
            jobs[i].status = "已保存 · " + hit.source
            failed.remove(jobs[i].id)
        }
        save(db)
    }

    func undo(_ receipt:ResourceJournal.Receipt,in db:LibraryRepository) {
        guard let index = receipts.firstIndex(where:{ $0.id == receipt.id }),let key = receipts[index].undo,
              let song = db.tracks.first(where:{ $0.id == receipt.song }) else { return }
        do {
            if receipt.kind == .lyrics {
                let book = try db.lyrics.book(song)
                guard let id = UUID(uuidString:key),book.active?.id == id,book.active?.source == .online,
                      book.active?.adjustment == 0,book.calibrations?.isEmpty != false else { throw MusicError.invalid }
                try db.lyrics.remove(id,from:song)
            } else {
                guard db.profiles[song.id]?.cover == key else { throw MusicError.invalid }
                try db.edit(song,fields:db.values(song),restore:true)
            }
            receipts.remove(at:index)
            jobs.removeAll { $0.song == song.id && $0.kind == receipt.kind && !$0.queued }
            summary = "已撤销 · " + song.title
            save(db)
        } catch { summary = "无法撤销，资源可能已更改 · " + error.localizedDescription }
    }

    func localReview(_ song:Track,hit:MetadataCandidate,db:LibraryRepository) {
        let kind:MatchKind = hit.lyrics == nil ? .metadata : .lyrics
        if let i = jobs.firstIndex(where:{ $0.local && $0.song == song.id && $0.kind == kind }) {
            if jobs[i].hits.count < 3 { jobs[i].hits.append(hit) }
            jobs[i].review = true
        } else {
            jobs.append(Job(song:song.id,kind:kind,query:db.query(song),duration:song.duration,hits:[hit],
                            status:"本地资源待确认",review:true,local:true))
        }
    }
}

@MainActor extension LibraryRepository {
    // Keep per-track names for the existing backup and deletion code. Only immutable JPEGs share storage.
    func assignCover(_ data:Data,to song:Track) throws -> String {
        guard song.modelContext === context, artKey(song).url == nil else { throw MusicError.invalid }
        let digest = Data(SHA256.hash(data:data))
        let name = UUID().uuidString + ".jpg"
        let url = files.folder(song.id).appendingPathComponent(name)
        let profile = profiles[song.id] ?? TagProfile(song,stem:song.title)
        do {
            if let existing = sharedImages[digest], (try? FileManager.default.linkItem(at:existing,to:url)) != nil {
                // Removing either song unlinks only its own directory entry.
            } else {
                try data.write(to:url,options:.atomic)
                sharedImages[digest] = url
            }
            profile.cover = name
            if profile.modelContext == nil { context.insert(profile) }
            try save()
            profiles[song.id] = profile
            revisions[song.id] = UUID()
            return name
        } catch {
            context.rollback()
            try? FileManager.default.removeItem(at:url)
            throw error
        }
    }
}
