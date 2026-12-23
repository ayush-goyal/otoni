import Foundation
#if C3_BLOOD
import C3Blood
#endif

@main
enum Benchmark {
    static func measure(_ name: String, count: Int, run: (Int) -> Int) {
        var times = [UInt64]()
        var total = 0
        for batch in 0...21 {
            let start = DispatchTime.now().uptimeNanoseconds
            for i in 0..<count { total &+= run(i) }
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            if batch > 0 { times.append(elapsed / UInt64(count)) }
        }
        times.sort()
        print("\(name)\t\(times[10])\t\(times[19])\t\(total)")
    }

    static func main() throws {
        let words = try String(contentsOfFile: "Apps/iOS/Assets.xcassets/SwipeWords.dataset/words.txt", encoding: .utf8)
        let lexicon = SwipeLexicon(words: words)
        var centers = [Character: CGPoint]()
        for (row, keys) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            for (i, key) in keys.enumerated() {
                centers[key] = CGPoint(x: i * 40 + row * 10, y: row * 40)
            }
        }
        let paths = words.split(whereSeparator: \.isWhitespace).prefix(240).map { $0.compactMap { centers[$0] } }
        let touches = (0..<128).map { CGPoint(x: $0 * 3, y: $0 % 17) }
        measure("trail", count: 4000) { i in
            let trace = SwipeTrail.points(Array(touches.prefix(60 + i % 68)))
            return trace.reduce(0) { $0 + Int(($1.x + $1.y) * 1000) }
        }
        measure("match", count: paths.count) { i in
            let result = lexicon.match(paths[i], centers: centers, unit: 40) ?? "-"
            return result.utf8.reduce(i) { $0 &* 31 &+ Int($1) }
        }
        measure("viewport", count: 100000) { i in
            Int(PointerViewport.offset(pointer: Double(i % 1000) / 1000, content: 3200,
                viewport: 680, current: 510, center: i % 2 == 0) * 1000)
        }
        var audio = (0..<960).map { Float($0 - 480) / 460 }
        measure("encode", count: 500) { i in
            audio[0] = Float(i) / 500
            var packet = Data()
#if C3_BLOOD
            packet = Data(count: audio.count * 2)
            let n = packet.withUnsafeMutableBytes { raw in
                c3_encode(audio, audio.count, raw.bindMemory(to: UInt8.self).baseAddress, raw.count)
            }
            precondition(n == packet.count)
#else
            for sample in audio {
                var value = Int16(clamping: Int(max(-1, min(1, sample.isFinite ? sample : 0)) * 32767)).littleEndian
                withUnsafeBytes(of: &value) { packet.append(contentsOf: $0) }
            }
#endif
            return Int(packet[i]) + Int(packet[1])
        }
    }
}
