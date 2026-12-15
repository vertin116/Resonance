#if DEBUG
import UIKit
import SwiftData

@MainActor enum DemoLibrary {
    static let sample = """
    [00:00.000]<00:00.000>日光<00:01.000>沿着<00:02.000>船舷<00:03.000>走远<00:04.000>
    [00:00.000]Sunlight slips along the rail
    [00:04.000]<00:04.000>风<00:05.000>往南<00:06.000>吹<00:07.000>过海面<00:08.000>
    [00:04.000]A southbound breeze
    [00:08.000]穿过夏天最后一场雨，我们在海岸尽头看见了灯塔
    [00:08.000]Beyond the final rain of summer
    [00:14.000]等下一班船
    [00:18.000]等一片蓝
    [00:23.000]在海与天之间
    [00:28.000]只留下一线光
    """
    static func seed(_ library: LibraryRepository, at dir: URL) async throws {
        let songs = [
            ("Studio", "林澈", "日落航线"),
            ("A Letter from the Other Side of the Ocean", "Mira Vale", "Blue Hour"),
            ("穿过夏天最后一场雨", "林澈", "日落航线"),
            ("Night Train", "Luca North", "Midnight Express"),
            ("原野", "岑野", "北纬三十度"),
            ("Tape 07", "", "")
        ]
        // Slow simulator accessibility snapshots can take longer than a short fixture.
        // Keep the first track playing until the test explicitly advances the queue.
        let arguments = ProcessInfo.processInfo.arguments
        let calibration = arguments.contains("--sync-demo")
        let studioSeconds = calibration || arguments.contains("--sound-demo") ? 420 : 240
        for i in songs.indices.reversed() {
            let (title, artist, album) = songs[i]
            let url = dir.appendingPathComponent(title + ".wav")
            let duration = i == 0 ? studioSeconds : 70 + i * 13
            try TestTone.write(url, seconds: duration, frequency: 220 + Double(i) * 32)
            if !artist.isEmpty { try TestTone.tag(url, title: title, artist: artist, album: album) }
            let song = try await library.add(url)
            guard !artist.isEmpty else { continue }
            let data = artwork(i == 2 ? 0 : i)
            try data.write(to: library.files.folder(song.id).appendingPathComponent("cover.jpg"))
            song.hasArt = true
            if i == 0 { song.lyrics = sample }
            if i == 1 { song.lyrics = "[00:00.00]Across the ocean\n[00:05.00]I left a letter on the shore\n[00:10.00]The stars will guide it home" }
            if ProcessInfo.processInfo.arguments.contains("--motion-demo") && i == 1 {
                song.lyrics = "[00:00]Across the ocean into daylight\n[00:05]I left a letter on the shore\n[00:10]The stars will guide it home"
            }
            if ProcessInfo.processInfo.arguments.contains("--motion-demo") && i == 0 {
                song.lyrics = """
                [00:00]<00:00>晨光<00:01>停在<00:02>肩上<00:04>
                [00:00]Morning rests on my shoulders
                [00:04]<00:04>风<00:05>慢慢<00:06>吹过<00:07>海面<00:09>
                [00:04]Wind passes over the sea
                [00:09]<00:09>沿着<00:10>浪花<00:11>回到<00:12>灯塔<00:14>
                [00:09]Back to the lighthouse
                [00:14]<00:14>一起<00:15>看<00:16>云<00:18>飘远<00:20>
                [00:14]Watch the clouds drift away
                [00:20]<00:20>月光<00:21>照亮<00:22>窗台<00:24>
                [00:20]Moonlight on the windowsill
                [00:24]<00:24>和我<00:25>一起<00:26>去<00:27>远方<00:29>
                [00:24]Come away with me
                [00:29]<00:29>海<00:31>与<00:32>天空<00:34>
                [00:29]The sea and sky
                [00:34]<00:34>慢慢<00:35>归来<00:37>
                [00:34]Returning slowly
                [00:37]<00:37>一只<00:38>纸船<00:40>穿过<00:41>水湾<00:43>
                [00:37]A paper boat crosses the bay
                [00:43]<00:43>听<00:44>潮声<00:46>慢慢<00:47>靠近<00:49>
                [00:43]Listen as the tide draws near
                [00:49]<00:49>在<00:50>桥下<00:52>等<00:53>明天<00:55>
                [00:49]Waiting for tomorrow under the bridge
                [00:55]<00:55>一点<00:56>微光<00:58>落在<00:59>指尖<01:01>
                [00:55]A spark settles on my fingertips
                [01:01]<01:01>白帆<01:03>起航<01:05>
                [01:01]White sails set out
                [01:05]<01:05>迎着<01:06>海风<01:08>去<01:10>
                [01:05]Into the sea breeze
                """
            }
            if calibration && i == 0 {
                song.lyrics = (0..<(studioSeconds / 2)).map { i in
                    let t = i * 2
                    func tag(_ s: Int) -> String { String(format:"%02d:%02d",s/60,s%60) }
                    return "[\(tag(t))]<\(tag(t))>第\(i+1)次<\(tag(t+1))>潮汐<\(tag(t+2))>\n[\(tag(t))]Tide \(i+1)"
                }.joined(separator:"\n")
            }
            if ProcessInfo.processInfo.arguments.contains("--bilingual") {
                if i == 0 {
                    song.lyrics = """
                    [00:00]Moonlight rests on our little boat
                    [00:12]I left a letter on the old pier for the wind to carry through the quiet town to you
                    [00:30]The stars will light the way back home
                    """
                }
                if i == 1 {
                    song.lyrics = """
                    [00:00]朝の海に星がひとつ
                    [00:00]清晨的海上还留着一颗星
                    [00:00]Asa no umi ni hoshi ga hitotsu
                    [00:10]波の音を聞きながら
                    [00:10]听着海浪的声音
                    [00:20]君と歩く帰り道
                    [00:20]和你走在回家的路上
                    """
                }
            }
            try library.save()
        }
        let list = try library.create("落日与远行")
        try library.append(Array(library.tracks.prefix(4)), to: list)
        try library.favorite(library.tracks[1])
        try library.favorite(library.tracks[3])
    }

    static func artwork(_ index: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 840, height: 840), format: format)
        let colors: [(Int, Int, Int)] = [(0x71324a,0xff975b,0x172635), (0x144970,0x8fddd4,0x0b233c),
            (0,0,0), (0x15143e,0xcd809d,0x161228), (0x10483d,0xdddf92,0x112e30)]
        let (top, horizon, base) = colors[index]
        func color(_ hex: Int) -> UIColor {
            UIColor(red: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return renderer.jpegData(withCompressionQuality: 0.9) { output in
            let c = output.cgContext
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [color(top).cgColor, color(horizon).cgColor] as CFArray, locations: nil)!
            c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0,y: 580), options: .drawsAfterEndLocation)
            c.setFillColor(color(0xffefbb).cgColor)
            c.fillEllipse(in: CGRect(x: 430 - index * 67, y: 195, width: 235, height: 235))
            for layer in 0..<6 {
                c.beginPath()
                c.move(to: CGPoint(x: 0,y: 840))
                for x in stride(from: 0, through: 840, by: 3) {
                    let angle = Double(x) / 130 + Double(layer * 5 + index)
                    let height = Double(414 + layer * 52) + 64 * sin(angle) + 24 * cos(angle * 1.8)
                    c.addLine(to: CGPoint(x: Double(x), y: height))
                }
                c.addLine(to: CGPoint(x: 840,y: 840))
                c.setFillColor(color(base).withAlphaComponent(0.23 + CGFloat(layer) * 0.14).cgColor)
                c.fillPath()
            }
            let names = ["S U N D O W N", "B L U E   H O U R", "", "M I D N I G H T", "N O R T H"]
            (names[index] as NSString).draw(at: CGPoint(x: 52,y: 730), withAttributes: [
                .font: UIFont.systemFont(ofSize: 32, weight: .medium), .foregroundColor: UIColor.white])
        }
    }
}
#endif
