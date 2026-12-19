import XCTest
import Darwin
@testable import Resonance

final class ScaleTests: XCTestCase {
    static func resident() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / 4)
        let code = withUnsafeMutablePointer(to:&info) { ptr in
            ptr.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
                task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&count)
            }
        }
        return code == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }

    @MainActor func testScale() async throws {
        let base = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at:base,withIntermediateDirectories:true)
        defer {
            // Only remove fixtures and media. SQLite files belong to the test process.
            for url in (try? fm.contentsOfDirectory(at:base,includingPropertiesForKeys:nil)) ?? [] {
                if url.pathExtension == "wav" { try? fm.removeItem(at:url) }
                else { try? fm.removeItem(at:url.appendingPathComponent("Media")) }
            }
        }
        let seed = base.appendingPathComponent("base.wav")
        try TestTone.write(seed,seconds:1)
        for count in [100,500,1000] {
            let dir = base.appendingPathComponent("lib\(count)")
            let db = try LibraryRepository(directory:dir)
            var urls = [URL]()
            for i in 0..<count {
                let out = base.appendingPathComponent("fixture-\(i).wav")
                if !fm.fileExists(atPath:out.path) {
                    try fm.copyItem(at:seed,to:out)
                    try TestTone.tag(out,title:"Track \(i)",artist:"Singer \(i%25)",album:"Record \(i%100)")
                }
                urls.append(out)
            }
            let before = Self.resident()
            var peak = before
            let monitor = Task { @MainActor in
                while !Task.isCancelled {
                    peak = max(peak,Self.resident())
                    try? await Task.sleep(for:.milliseconds(25))
                }
            }
            let model = ImportModel()
            let start = Date()
            let result = await model.run(urls,into:db)
            let elapsed = Date().timeIntervalSince(start)
            monitor.cancel()
            XCTAssertEqual(result.songs,count,result.errors.prefix(2).joined(separator:","))
            try await Task.sleep(for:.seconds(1))
            let after = Self.resident()
            let scanStart = Date()
            let inventory = await db.inventory()
            XCTAssertTrue(inventory.lyrics.isEmpty)
            XCTAssertTrue(inventory.covers.isEmpty)
            print("RESOURCE_SCAN n=\(count) seconds=\(Date().timeIntervalSince(scanStart)) rss=\(Self.resident())")
            let stats = await StorageStats.scan(db.files)
            let dbSize = stats.sizes[.database] ?? 0
            let audio = stats.sizes[.audio] ?? 0
            print("SCALE_SAVE seconds=\(db.commitSeconds)")
            print("SCALE_WAV n=\(count) seconds=\(elapsed) rate=\(Double(count)/elapsed) before=\(before) peakSample=\(peak) after1s=\(after) db=\(dbSize) audio=\(audio) temp=\(stats.sizes[.temporary] ?? 0)")
        }
        for count in [5000,10000] {
            let data = (0..<count).map { ("合成歌曲 \($0)",UUID()) }
            let start = Date()
            let matches = data.filter { $0.0.localizedStandardContains("99") }
            let search = Date().timeIntervalSince(start)
            let stamp = Date()
            var queue = MusicQueue(data.map(\.1),mode:.shuffle)
            queue.moveUpcoming([3],to:10)
            let decoded = try JSONDecoder().decode(MusicQueue.self,from:JSONEncoder().encode(queue))
            XCTAssertEqual(queue.order,decoded.order)
            print("SCALE_META n=\(count) matches=\(matches.count) search=\(search) queueRoundtrip=\(Date().timeIntervalSince(stamp))")
        }
    }
}
