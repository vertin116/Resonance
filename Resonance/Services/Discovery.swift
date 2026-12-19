import Foundation

enum MatchKind: String, Codable, Sendable, CaseIterable {
    case lyrics = "LRCLIB"
    case metadata = "MusicBrainz"
    var key: String { "allow-" + rawValue }
    var enabled: Bool { UserDefaults.standard.bool(forKey: key) }
}

protocol LyricsProvider: Sendable {
    func lyrics(for query: SongFields, duration: Double) async throws -> [MetadataCandidate]
}

enum SearchFailure: LocalizedError {
    case disabled, limited, malformed, status(Int), size, filtered(Int)
    var errorDescription: String? {
        switch self {
        case .disabled: "请先允许此来源联网"
        case .limited: "服务限流，请稍后重试"
        case .malformed: "无法解析服务响应，请稍后重试"
        case .status(let n): "服务暂时不可用（HTTP \(n)）"
        case .filtered(let n): "服务有返回，但 \(n) 条记录缺少标题、没有可读歌词或超出限制。可换歌手或导入本地歌词。"
        case .size: "返回内容过大"
        }
    }
}

actor PublicCatalog {
    static let shared = PublicCatalog()
    private let session: URLSession
    private var deadlines = [String:ContinuousClock.Instant]()
    private var cache = [URL:Data]()
    private var unavailable = [URL:Date]()
    private var generation = UUID()
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 24
        config.httpAdditionalHeaders = ["User-Agent":"Resonance/0.8.0 (https://github.com/vertin116/Resonance)"]
        session = URLSession(configuration: config)
    }

    func storedBytes() -> Int { cache.values.reduce(0) { $0 + $1.count } }

    func clear() async {
        generation = UUID()
        cache.removeAll()
        unavailable.removeAll()
        for task in await session.allTasks { task.cancel() }
    }

    static func retryDelay(_ text:String?,now:Date = Date()) -> Int {
        guard let text else { return 15 }
        if let seconds = Int(text) { return min(86400,max(2,seconds)) }
        let date = DateFormatter()
        date.locale = Locale(identifier:"en_US_POSIX")
        date.timeZone = TimeZone(secondsFromGMT:0)
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        guard let until = date.date(from:text) else { return 15 }
        return min(86400,max(2,Int(ceil(until.timeIntervalSince(now)))))
    }

    static func validate(_ status: Int) throws {
        if status == 429 { throw SearchFailure.limited }
        if status != 200 { throw SearchFailure.status(status) }
    }

    func fetch(_ url: URL, kind: MatchKind) async throws -> Data {
        let token = generation
        guard kind.enabled else { throw SearchFailure.disabled }
        if let bytes = cache[url] { return bytes }
        if let until = unavailable[url],until > Date() { throw SearchFailure.status(404) }
        let host = url.host ?? kind.rawValue
        while let next = deadlines[host], next > .now {
            try await Task.sleep(until: next, clock: .continuous)
        }
        try Task.checkCancellation()
        guard token == generation, kind.enabled else { throw CancellationError() }
        deadlines[host] = ContinuousClock.now.advanced(by: .milliseconds(1150))
        var request = URLRequest(url:url)
        request.allowsCellularAccess = !UserDefaults.standard.bool(forKey:"resourceWifi")
        if !request.allowsCellularAccess {
            guard await ResourceNetwork.wifi() else { throw TransferError.wifi }
            try Task.checkCancellation()
            guard token == generation,kind.enabled else { throw SearchFailure.disabled }
        }
        let (stream,response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw SearchFailure.malformed }
        if [429,503].contains(http.statusCode) {
            let seconds = Self.retryDelay(http.value(forHTTPHeaderField:"Retry-After"))
            deadlines[host] = ContinuousClock.now.advanced(by: .seconds(seconds) + .milliseconds(Int.random(in: 100...750)))
        }
        if http.statusCode == 404, host == "coverartarchive.org",token == generation {
            if unavailable.count >= 256 { unavailable.removeAll() }
            unavailable[url] = Date().addingTimeInterval(3600)
        }
        try Self.validate(http.statusCode)
        let cap = 4 * 1024 * 1024
        guard response.expectedContentLength <= cap else { throw SearchFailure.size }
        var data = Data()
        for try await byte in stream {
            if data.count >= cap { throw SearchFailure.size }
            data.append(byte)
        }
        try Task.checkCancellation()
        guard token == generation, kind.enabled else { throw CancellationError() }
        if cache.values.reduce(0, { $0 + $1.count }) + data.count > 12 * 1024 * 1024 || cache.count > 48 {
            cache.removeAll()
        }
        if kind != .lyrics { cache[url] = data }
        return data
    }
}

struct Discovery: MetadataProvider, LyricsProvider {
    typealias Fetch = @Sendable (URL,MatchKind) async throws -> Data
    var fetch: Fetch
    init(fetch: @escaping Fetch = { try await PublicCatalog.shared.fetch($0, kind: $1) }) {
        self.fetch = fetch
    }

    static func normalize(_ value: String) -> String {
        let folded = value.folding(options: [.caseInsensitive,.widthInsensitive,.diacriticInsensitive],
                                   locale: Locale(identifier: "zh_CN"))
        let simple = folded.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? folded
        return simple.components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    static func rank(_ result: MetadataCandidate, query: SongFields, duration: Double) -> Int {
        let a = normalize(query.title), b = normalize(result.fields.title)
        var score = a == b ? 40 : (b.contains(a) || a.contains(b) ? 22 : 0)
        if !query.artist.isEmpty && ResourceMatch.singers(query.artist) == ResourceMatch.singers(result.fields.artist) { score += 25 }
        if !query.album.isEmpty && normalize(query.album) == normalize(result.fields.album) { score += 10 }
        if !query.year.isEmpty && query.year == result.fields.year { score += 5 }
        if let seconds = result.duration {
            let delta = abs(seconds-duration)
            score += delta < 2 ? 20 : delta < 6 ? 8 : delta > 12 ? -30 : 0
        }
        for token in ["live","现场","翻唱","cover","remix","dj","加速","慢速","伴奏","instrumental","acoustic","radioedit"]
            where a.contains(token) != b.contains(token) { score -= 30; break }
        return min(100,max(0,score))
    }

    private struct Response: Decodable {
        struct Recording: Decodable {
            struct Credit: Decodable {
                struct Artist: Decodable { let name: String? }
                let name: String?
                let artist: Artist?
                let joinphrase: String?
            }
            struct Release: Decodable { let title, date: String?; let id: UUID? }
            let title: String
            let length: Int?
            let releases: [Release]?
            let credits: [Credit]?
            enum CodingKeys: String, CodingKey {
                case title, length, releases
                case credits = "artist-credit"
            }
        }
        let recordings: [Recording]
    }

    var progress: (@MainActor @Sendable (String) -> Void)?

    func url(_ base: String, _ params: [String:String]) throws -> URL {
        var parts = URLComponents(string: base)
        parts?.queryItems = params.filter { !$0.value.isEmpty }.map { URLQueryItem(name: $0.key, value: $0.value) }
            .sorted { $0.name < $1.name }
        let escaped = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = escaped
        guard let url = parts?.url else { throw SearchFailure.malformed }
        return url
    }

    func candidates(for query: SongFields, duration: Double) async throws -> [MetadataCandidate] {
        let terms = [("recording",query.title),("artist",query.artist),("release",query.album)]
            .filter { !$0.1.isEmpty }.map { key,value in
                key + ":\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"") + "\""
            }.joined(separator: " AND ")
        let target = try url("https://musicbrainz.org/ws/2/recording/",["query":terms,"fmt":"json","limit":"10"])
        let bytes = try await fetch(target,.metadata)
        guard let response = try? JSONDecoder().decode(Response.self, from: bytes) else { throw SearchFailure.malformed }
        var results = [MetadataCandidate]()
        for record in response.recordings.prefix(10) {
            let artist = (record.credits ?? []).map { ($0.name ?? $0.artist?.name ?? "") + ($0.joinphrase ?? "") }.joined()
            let releases = record.releases ?? []
            for i in 0..<max(1,min(3,releases.count)) {
                let release = releases.isEmpty ? nil : releases[i]
                var fields = SongFields(AudioTags(title: record.title, artist: artist, album: release?.title ?? "", duration: 0))
                if let year = release?.date?.prefix(4), Int(year) != nil { fields.year = String(year) }
                var item = MetadataCandidate(fields: fields, source: "MusicBrainz", duration: record.length.map { Double($0)/1000 },
                                             release: release?.id, date: release?.date)
                item.score = Self.rank(item, query: query, duration: duration)
                item.reason = ResourceMatch.explain(item,query,duration)
                results.append(item)
            }
        }
        return results.sorted { $0.score > $1.score }
    }

    func artwork(_ release: UUID) async throws -> Data {
        guard let url = URL(string: "https://coverartarchive.org/release/\(release.uuidString.lowercased())/front-500")
        else { throw SearchFailure.malformed }
        let bytes = try await fetch(url,.metadata)
        let tmp = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard AudioTags.thumbnail(bytes, at: tmp) else { throw SearchFailure.malformed }
        return try Data(contentsOf: tmp)
    }
}
