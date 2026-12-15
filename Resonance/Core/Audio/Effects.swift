import Foundation

enum FilterKind: String,Codable,CaseIterable {
    case peak = "Peak", low = "Low Shelf", high = "High Shelf", lp = "Low Pass", hp = "High Pass"
}
struct Band: Codable,Equatable,Identifiable {
    var id = UUID()
    var enabled = true
    var kind = FilterKind.peak
    var frequency = 1000.0
    var gain = 0.0
    var q = 1.4
    var valid: Bool { (20...20000).contains(frequency) && (-12...12).contains(gain) && (0.2...10).contains(q) }
}
struct Equalizer: Codable,Equatable {
    static let centers = [31,62,125,250,500,1000,2000,4000,8000,16000]
    var parametric = false
    var gains = Array(repeating:0.0,count:10)
    var bands = [Band()]
    var preamp = 0.0
    var valid: Bool {
        gains.count == 10 && gains.allSatisfy { abs($0)<=12 } && bands.count<=10 &&
        Set(bands.map(\.id)).count == bands.count && bands.allSatisfy(\.valid) && (-24...6).contains(preamp)
    }
    var parameters: [Float] {
        var p = Array(repeating:Float(0),count:40)
        if parametric {
            for (i,b) in bands.prefix(10).enumerated() where b.enabled {
                p[i*4] = Float((FilterKind.allCases.firstIndex(of:b.kind) ?? 0)+1)
                p[i*4+1] = Float(b.frequency)
                p[i*4+2] = Float(b.gain)
                p[i*4+3] = Float(b.q)
            }
        } else {
            for i in Self.centers.indices {
                p[i*4] = 1
                p[i*4+1] = Float(Self.centers[i])
                p[i*4+2] = Float(gains[i])
                p[i*4+3] = 1.414
            }
        }
        return p
    }
    func response(_ rate: Double,_ frequency: Double) -> Double { rs_response(parameters,rate,frequency) }
    func curve(_ rate: Double,count: Int = 180) -> [Double] {
        let p = parameters
        return (0...count).map { i in
            rs_response(p,rate,20*pow(min(1000,rate*0.02499),Double(i)/Double(count)))
        }
    }
    func headroom(_ rate: Double) -> Double {
        let p = parameters
        let centers = stride(from:1,to:40,by:4).map { Double(p[$0]) }.filter { $0 > 0 && $0 < rate/2 }
        return max(0,(curve(rate,count:768)+centers.map { rs_response(p,rate,$0) }).max() ?? 0)
    }
}

struct SoundPreset: Codable,Identifiable {
    var id = UUID()
    var name: String
    var eq: Equalizer
    static let stock: [SoundPreset] = {
        let table: [(String,[Double])] = [
            ("Flat",[0,0,0,0,0,0,0,0,0,0]),("Pop",[-1,1,2,0,-1,1,3,2,1,0]),
            ("Rock",[3,3,2,0,-2,-1,1,3,3,2]),("Classical",[2,1,0,-1,-1,0,1,1,2,2]),
            ("Jazz",[2,2,1,0,1,1,0,1,2,2]),("Electronic",[4,3,1,0,-2,0,1,2,3,3]),
            ("Acoustic",[0,1,1,-1,1,2,2,1,2,1]),("Vocal",[-3,-2,-1,0,2,3,3,1,0,-1]),
            ("Bass Boost",[5,5,4,2,0,0,0,0,0,0]),("Treble Boost",[0,0,0,0,0,0,1,3,4,4]),
            ("ACG",[2,2,0,-1,0,2,3,2,2,1]),("Game Soundtrack",[3,2,1,-1,0,1,1,2,2,3]),
            ("Night Listening",[-4,-3,-2,0,1,2,2,0,-2,-3])]
        return table.map { SoundPreset(name:$0.0,eq:Equalizer(gains:$0.1,preamp:-($0.1.max() ?? 0))) }
    }()
}

struct Effects: Codable,Equatable {
    var active = false
    var equalize = false
    var eq = Equalizer()
    var mode = GainMode.off
    var trim = 0.0
    var prevent = true
    var soft = false
    var mono = false
    var balance = 0.0
    var fadeIn = false
    var fadeOut = false
    static let key = "audio.effects.1"
    static func read(_ defaults: UserDefaults = .standard) -> Effects {
        guard let s = try? JSONDecoder().decode(Self.self,from:defaults.data(forKey:key) ?? Data()),
              s.eq.valid,abs(s.trim)<=12,abs(s.balance)<=1 else { return Effects() }
        return s
    }
    func save(_ defaults: UserDefaults = .standard) { defaults.set(try? JSONEncoder().encode(self),forKey:Self.key) }
    func gain(_ tags: GainTags) -> Double {
        active ? eq.preamp + tags.correction(mode,trim:trim,protect:prevent) : 0
    }
}
