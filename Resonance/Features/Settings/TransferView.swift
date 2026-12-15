import SwiftUI
import CoreImage.CIFilterBuiltins
#if DEBUG
import WebKit
private struct TestBrowser: UIViewRepresentable {
    let url: URL
    let code: String
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // Exercise the same form, JS upload queue and HTTP endpoints with a short generated test tone.
        if ProcessInfo.processInfo.arguments.contains("--motion-demo") {
            let source = """
            (async function(){
              const delay = ms=>new Promise(r=>setTimeout(r,ms));
              await delay(900);
              document.querySelector('input').value='\(code)';
              document.querySelector('form').requestSubmit();
              for(let i=0;i<200 && document.querySelector('#files').hidden;i++) await delay(100);
              if(document.querySelector('#files').hidden) return;
              const wav = new ArrayBuffer(44+16000*4), v = new DataView(wav);
              function tag(k,t){ for(let i=0;i<t.length;i++)v.setUint8(k+i,t.charCodeAt(i)); }
              tag(0,'RIFF');v.setUint32(4,wav.byteLength-8,true);tag(8,'WAVEfmt ');
              v.setUint32(16,16,true);v.setUint16(20,1,true);v.setUint16(22,1,true);
              v.setUint32(24,8000,true);v.setUint32(28,16000,true);v.setUint16(32,2,true);v.setUint16(34,16,true);
              tag(36,'data');v.setUint32(40,wav.byteLength-44,true);
              for(let i=44;i<wav.byteLength;i+=2)v.setInt16(i,Math.sin(i*0.14)*1300,true);
              select([new File([wav],'Moon.wav'),new File(['[00:00]月亮升起'],'Moon.lrc')]);
              await delay(1900);
              document.querySelector('#send').click();
            })()
            """
            config.userContentController.addUserScript(WKUserScript(source:source,injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        }
        let web = WKWebView(frame:.zero,configuration:config)
        web.load(URLRequest(url:url))
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#endif

struct TransferView: View {
    @Environment(ImportModel.self) private var imports
    @Environment(PlaybackCoordinator.self) private var player
    @Environment(\.scenePhase) private var phase
    @State private var status = TransferStatus()
    @State private var service: LocalTransfer?
    @State private var token = UUID()
    @State private var browser = false
    @State private var qr: UIImage?
    var body: some View {
        Form {
            Section {
                Label(status.note,systemImage:status.address.isEmpty ? "wifi" : "wifi.circle.fill")
                    .accessibilityIdentifier("transfer-status")
                if service == nil {
                    Button("开启 Wi-Fi 传歌") { start() }.accessibilityIdentifier("transfer-start")
                } else {
                    Button("停止服务",role:.destructive) { stop() }.accessibilityIdentifier("transfer-stop")
                }
            } footer: {
                Text("仅在可信的私人 Wi-Fi 开启。HTTP 不加密，同网设备可能监听内容。配对后可上传并导入音乐、歌词和封面。离开本页、进入后台或闲置 10 分钟会关闭，最长 1 小时。")
            }
            if !status.address.isEmpty {
                Section("在同一 Wi-Fi 的浏览器打开") {
                    Text(status.address).font(.headline.monospaced()).textSelection(.enabled)
                        .accessibilityIdentifier("transfer-address")
                    if let qr {
                        Image(uiImage:qr).interpolation(.none).resizable().scaledToFit()
                            .frame(height:132).padding(10).background(.white).frame(maxWidth:.infinity)
                    }
                    LabeledContent("临时验证码") { Text(status.code).font(.title2.bold().monospacedDigit()) }
                    LabeledContent("配对设备",value:status.peer.isEmpty ? "等待连接" : status.peer)
                    #if DEBUG
                    if status.address.contains("127.0.0.1") {
                        Button("查看本机浏览器") { browser = true }.accessibilityIdentifier("transfer-browser")
                    }
                    #endif
                }
                Section("本次传输") {
                    if !status.name.isEmpty {
                        Text(status.name).lineLimit(1)
                        ProgressView(value:status.progress)
                        Text("\(status.speed/1048576,specifier:"%.2f") MB/s")
                    }
                    if imports.running { ProgressView(imports.label,value:imports.fraction) }
                    Text("已导入 \(status.imported) 首 · 失败 \(status.failed)").accessibilityIdentifier("wifi-count")
                    LabeledContent("可用空间",value:ByteCountFormatter.string(fromByteCount:status.free,countStyle:.file))
                }
            }
            Text("请保持本页在前台。若连不上，请检查系统局域网权限、路由器设备隔离和防火墙。部分校园网、热点及纯 IPv6 网络不支持。单文件上限 2 GiB。")
                .font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("Wi-Fi 传歌")
        .onDisappear { if !browser { stop() } }
        .onChange(of:phase) { _,value in if value == .background { stop() } }
        #if DEBUG
        .sheet(isPresented:$browser) {
            if let url = URL(string:status.address) {
                VStack {
                    Button("完成") { browser = false }.accessibilityIdentifier("browser-done")
                    if status.imported > 0 {
                        Text(status.note).accessibilityIdentifier("browser-import-completed")
                    }
                    TestBrowser(url:url,code:status.code)
                }
            }
        }
        #endif
    }

    private func start() {
        let id = UUID()
        token = id
        let server = LocalTransfer { result in
            guard token == id else { return }
            if result.address != status.address { qr = Self.image(result.address) }
            status = result
            if result.code.isEmpty { service = nil }
        } submit: { urls in
            let result = await imports.run(urls,into:player.library)
            // Browser-owned inputs expire when the session directory is cleared.
            imports.retry.removeAll { urls.contains($0) }
            return result
        }
        service = server
        #if DEBUG
        server.start(loopback:ProcessInfo.processInfo.arguments.contains("--test-library"))
        #else
        server.start()
        #endif
    }
    private func stop() {
        token = UUID()
        service?.stop()
        service = nil
        status = TransferStatus()
        qr = nil
    }
    private static func image(_ address: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(address.utf8)
        guard let output = filter.outputImage,
              let cg = CIContext().createCGImage(output,from:output.extent) else { return nil }
        return UIImage(cgImage:cg)
    }
}
