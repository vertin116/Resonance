import Foundation
import Network
import Darwin

struct TransferStatus: Sendable {
    var address = ""
    var code = ""
    var peer = ""
    var note = "服务未开启"
    var name = ""
    var progress = 0.0
    var speed = 0.0
    var free: Int64 = 0
    var imported = 0, failed = 0
}

struct UploadHeader {
    let route: String
    let length: Int
    let credential: String
    let name: String

    init(_ bytes: Data, host: String) throws {
        guard bytes.count <= 16384, let raw = String(data:bytes,encoding:.utf8) else { throw TransferError.size }
        let parts = raw.components(separatedBy:"\r\n")
        var headers = [String:String]()
        for line in parts.dropFirst() {
            guard let colon = line.firstIndex(of:":") else { throw TransferError.format }
            let key = line[..<colon].lowercased()
            guard headers[key] == nil else { throw TransferError.format }
            headers[key] = line[line.index(after:colon)...].trimmingCharacters(in:.whitespaces)
        }
        guard headers["host"] == host, headers["transfer-encoding"] == nil else { throw TransferError.format }
        if parts.first == "GET / HTTP/1.1" { route = "/" }
        else {
            guard headers["origin"] == "http://" + host, let first = parts.first,
                  ["POST /pair HTTP/1.1","POST /reset HTTP/1.1","POST /upload HTTP/1.1","POST /commit HTTP/1.1"].contains(first),
                  let path = first.split(separator:" ").dropFirst().first else { throw TransferError.format }
            route = String(path)
        }
        guard let count = Int(headers["content-length"] ?? "0"), count >= 0, count <= PackageFiles.limit,
              route == "/upload" ? count > 0 : count == 0 else { throw TransferError.size }
        length = count
        credential = headers["x-resonance"] ?? ""
        name = headers["x-file"]?.removingPercentEncoding ?? ""
    }
}

// All mutable transport state is confined to io. File data never enters the main actor.
final class LocalTransfer: @unchecked Sendable {
    typealias Submit = @MainActor @Sendable ([URL]) async -> ImportSummary
    private let io = DispatchQueue(label:"resonance.local.upload",qos:.utility)
    private let publish: @MainActor @Sendable (TransferStatus) -> Void
    private let submit: Submit
    private var state = TransferStatus()
    private var listener: NWListener?
    private var connection: NWConnection?
    // Only one request may mutate the staging directory. Completed requests
    // can still be flushing their final response on the serial IO queue.
    private var replies = [ObjectIdentifier:NWConnection]()
    private var timer: DispatchSourceTimer?
    private var root: URL?
    private var files = [URL]()
    private var token = UUID().uuidString
    private var last = ProcessInfo.processInfo.systemUptime
    private var requestStarted = 0.0
    private var startTime = 0.0, updateTime = 0.0, lastEmit = 0.0
    private var requests = [Double]()
    private var failures = 0
    private var pending = Data()
    private var output: FileHandle?
    private var partial: URL?
    private var length = 0, received = 0
    private var importing: Task<Void,Never>?
    private var started = false
    private var localTest = false
    private var host = ""
    private var peer = ""
    private var stagedBytes = 0

    init(publish: @escaping @MainActor @Sendable (TransferStatus) -> Void, submit: @escaping Submit) {
        self.publish = publish
        self.submit = submit
    }

    static func privateIP(_ address: String) -> Bool {
        let p = address.split(separator:".").compactMap { UInt8($0) }
        return p.count == 4 && (p[0] == 10 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1])))
    }

    static func wifi() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let list else { return nil }
        defer { freeifaddrs(list) }
        var node: UnsafeMutablePointer<ifaddrs>? = list
        while let value = node?.pointee {
            node = value.ifa_next
            guard String(cString:value.ifa_name) == "en0", let addr = value.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buf = [CChar](repeating:0,count:Int(NI_MAXHOST))
            if getnameinfo(addr,socklen_t(addr.pointee.sa_len),&buf,socklen_t(buf.count),nil,0,NI_NUMERICHOST) == 0 {
                let ip = String(decoding:buf.prefix { $0 != 0 }.map { UInt8(bitPattern:$0) },as:UTF8.self)
                if privateIP(ip) { return ip }
            }
        }
        return nil
    }

    func start(loopback: Bool = false) {
        io.async { [self] in
            guard !started else { return }
            started = true
            #if DEBUG
            localTest = loopback
            #endif
            do {
                guard let ip = localTest ? "127.0.0.1" : Self.wifi() else { throw TransferError.wifi }
                let parameters = NWParameters.tcp
                if !localTest { parameters.requiredInterfaceType = .wifi }
                parameters.requiredLocalEndpoint = .hostPort(host:NWEndpoint.Host(ip),port:.any)
                let server = try NWListener(using:parameters)
                listener = server
                state.code = String(Int.random(in:10000000...99999999))
                state.note = "正在启动"
                root = try PackageFiles.scratch()
                server.stateUpdateHandler = { [weak self] status in
                    guard let self, self.listener != nil else { return }
                    switch status {
                    case .ready:
                        guard let port = self.listener?.port else { return }
                        self.host = "\(ip):\(port.rawValue)"
                        self.state.address = "http://" + self.host
                        self.state.note = "等待浏览器配对"
                        self.emit()
                    case .failed(let error): self.finish(error.localizedDescription)
                    case .waiting(let error):
                        self.state.note = "请检查网络权限 · " + error.localizedDescription
                        self.emit()
                    default: break
                    }
                }
                server.newConnectionHandler = { [weak self] client in self?.accept(client) }
                server.start(queue:io)
                let timer = DispatchSource.makeTimerSource(queue:io)
                timer.schedule(deadline:.now()+2,repeating:2)
                timer.setEventHandler { [weak self] in self?.tick() }
                timer.resume()
                self.timer = timer
                startTime = ProcessInfo.processInfo.systemUptime
                last = startTime
                emit()
            } catch { finish(error.localizedDescription) }
        }
    }

    func stop() { io.async { [self] in finish("服务已停止") } }

    #if DEBUG
    func advanceForTesting(_ seconds: Double) {
        io.async { [self] in tick(now:ProcessInfo.processInfo.systemUptime + seconds) }
    }
    #endif

    private func tick(now: Double = ProcessInfo.processInfo.systemUptime) {
        if now - startTime > 3600 || now - last > 600 { finish("会话已过期，请重新开启"); return }
        if !localTest && Self.wifi() != host.split(separator:":").first.map(String.init) && !host.isEmpty {
            finish("Wi-Fi 地址改变，请重新开启")
        } else if importing == nil && connection != nil && now - max(last,requestStarted) > 30 { disconnect() }
    }

    private func finish(_ message: String) {
        listener?.cancel()
        listener = nil
        timer?.cancel()
        timer = nil
        disconnect()
        for reply in replies.values { reply.cancel() }
        replies.removeAll()
        if let root, importing == nil { try? FileManager.default.removeItem(at:root) }
        // A submitted batch belongs to the local importer after the listener closes.
        root = nil
        state = TransferStatus()
        state.note = message
        emit()
    }

    private func emit() {
        state.free = PackageFiles.available(.temporaryDirectory)
        let snapshot = state
        Task { @MainActor [publish] in publish(snapshot) }
    }

    private func disconnect() {
        connection?.cancel()
        clearRequest()
    }

    private func clearRequest() {
        connection = nil
        try? output?.close()
        output = nil
        if let partial { try? FileManager.default.removeItem(at:partial) }
        partial = nil
        pending = Data()
        received = 0
        length = 0
    }

    private func accept(_ client: NWConnection) {
        guard listener != nil, case let .hostPort(.ipv4(address),_) = client.endpoint else { client.cancel(); return }
        let remote = address.debugDescription.split(separator:"%").first.map(String.init) ?? ""
        guard localTest ? remote == "127.0.0.1" : Self.privateIP(remote) else { client.cancel(); return }
        let now = ProcessInfo.processInfo.systemUptime
        requests.removeAll { now-$0 >= 60 }
        guard requests.count < 240, replies.count < 4, connection == nil, importing == nil else { client.cancel(); return }
        requests.append(now)
        requestStarted = now
        peer = remote
        connection = client
        client.stateUpdateHandler = { [weak self,weak client] status in
            guard let self, let client, self.connection === client else { return }
            if case .failed = status { self.importing?.cancel(); self.disconnect() }
        }
        client.start(queue:io)
        receive(client)
    }

    private func receive(_ client: NWConnection) {
        client.receive(minimumIncompleteLength:1,maximumLength:128*1024) { [weak self] bytes,_,ended,error in
            guard let self, self.connection === client else { return }
            if error != nil { self.disconnect(); return }
            do {
                if let bytes, !bytes.isEmpty {
                    if self.output == nil {
                        self.pending.append(bytes)
                        if let split = self.pending.range(of:Data("\r\n\r\n".utf8)) {
                            let h = try UploadHeader(Data(self.pending[..<split.lowerBound]),host:self.host)
                            let rest = Data(self.pending[split.upperBound...])
                            self.pending = Data()
                            if try self.route(h) { return }
                            if try self.write(rest) { return }
                        } else if self.pending.count > 16384 { throw TransferError.size }
                    } else if try self.write(bytes) { return }
                }
                if ended { self.disconnect() } else { self.receive(client) }
            } catch { self.respond(400,(error as? TransferError)?.rawValue ?? "写入失败，请检查存储空间") }
        }
    }

    private func route(_ h: UploadHeader) throws -> Bool {
        guard let root else { throw TransferError.busy }
        if h.route == "/" {
            guard let url = Bundle.main.url(forResource:"Transfer",withExtension:"html") else { throw TransferError.format }
            respond(200,try String(contentsOf:url,encoding:.utf8),html:true)
            return true
        }
        if h.route == "/pair" {
            guard h.credential == "pair", h.name == state.code, failures < 6 else {
                failures += 1
                respond(403,"验证码错误或已锁定，请在手机重新开启服务")
                if failures >= 6 { state.note = "验证码已锁定，请停止后重新开启"; emit() }
                return true
            }
            if state.peer != peer { try reset(root); token = UUID().uuidString }
            state.peer = peer
            state.note = "已配对"
            last = ProcessInfo.processInfo.systemUptime
            emit()
            respond(200,token)
            return true
        }
        guard h.credential == token, state.peer == peer else { respond(403,"会话无效，请刷新配对"); return true }
        last = ProcessInfo.processInfo.systemUptime
        if h.route == "/reset" { try reset(root); respond(200,"完成"); return true }
        if h.route == "/commit" {
            guard !files.isEmpty else { throw TransferError.format }
            let batch = files
            // A cancelled XHR closes the socket. Stop the remaining import work.
            connection?.receive(minimumIncompleteLength:1,maximumLength:1) { [weak self, weak client = connection] _,_,ended,error in
                guard let self, let client, self.connection === client, ended || error != nil else { return }
                self.importing?.cancel()
                self.disconnect()
            }
            state.note = "正在导入 \(batch.count) 个文件"
            emit()
            importing = Task { [self] in
                let result = await submit(batch)
                try? FileManager.default.removeItem(at:root)
                io.async { [self] in
                    importing = nil
                    guard listener != nil else { return }
                    files = []; stagedBytes = 0
                    self.root = try? PackageFiles.scratch()
                    state.imported += result.songs
                    state.failed += result.errors.count
                    state.note = result.text
                    emit()
                    respond(200,result.text)
                }
            }
            return true
        }
        let file = try PackageFiles.destination(h.name,under:root)
        let ext = file.pathExtension.lowercased()
        guard PackageFiles.media.contains(ext) || ext == "zip" else { throw TransferError.format }
        guard files.count < 2048, stagedBytes+h.length <= 4_294_967_296 else { throw TransferError.size }
        try PackageFiles.check(size:UInt64(h.length),compressed:UInt64(h.length),remaining:PackageFiles.available(root))
        guard !FileManager.default.fileExists(atPath:file.path) else { throw TransferError.conflict }
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data().write(to:file,options:.withoutOverwriting)
        partial = file
        output = try FileHandle(forWritingTo:file)
        length = h.length
        state.note = "正在接收"
        state.name = file.lastPathComponent
        state.progress = 0
        updateTime = last
        emit()
        return false
    }

    private func write(_ bytes: Data) throws -> Bool {
        guard received + bytes.count <= length, let output, let partial else { throw TransferError.size }
        try output.write(contentsOf:bytes)
        received += bytes.count
        last = ProcessInfo.processInfo.systemUptime
        if last-lastEmit > 0.25 || received == length {
            lastEmit = last
            state.progress = Double(received)/Double(length)
            state.speed = Double(received)/max(0.05,last-updateTime)
            emit()
        }
        guard received == length else { return false }
        try output.close()
        self.output = nil
        self.partial = nil
        files.append(partial)
        stagedBytes += received
        state.note = "已接收 \(files.count) 个文件"
        emit()
        respond(200,"已接收")
        return true
    }

    private func reset(_ root: URL) throws {
        try FileManager.default.removeItem(at:root)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        files = []; stagedBytes = 0
    }

    private func respond(_ code: Int, _ text: String, html: Bool = false) {
        guard let client = connection else { return }
        let type = html ? "text/html" : "text/plain"
        let body = Data(text.utf8)
        let header = "HTTP/1.1 \(code) \(code == 200 ? "OK" : "Error")\r\nConnection: close\r\nCache-Control: no-store\r\nX-Frame-Options: DENY\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; form-action 'none'; frame-ancestors 'none'\r\nContent-Type: \(type); charset=utf-8\r\nContent-Length: \(body.count)\r\n\r\n"
        // A loopback client may open the next connection before the send
        // completion runs. Retire this request first, without cancelling its reply.
        let key = ObjectIdentifier(client)
        replies[key] = client
        clearRequest()
        client.send(content:Data(header.utf8)+body,contentContext:.finalMessage,isComplete:true,
                    completion:.contentProcessed { [weak self, weak client] _ in
            client?.cancel()
            self?.replies.removeValue(forKey:key)
        })
        io.asyncAfter(deadline:.now()+30) { [weak self, weak client] in
            guard let self, let client, self.replies[key] === client else { return }
            self.replies.removeValue(forKey:key)
            client.cancel()
        }
    }
}
