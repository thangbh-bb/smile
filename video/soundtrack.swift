// Nhạc nền tự sáng tác + ghép vào video cho demo "Smile".
// Nhạc do chính code này tạo ra (không lấy từ nguồn nào), nên được dùng tự do.
//
// Dùng (xem make-demo.sh):
//   soundtrack <video-không-tiếng.mp4> <file-cues.txt> <video-ra.mp4>
import AVFoundation

let SR = 44100.0
let args = CommandLine.arguments
guard args.count == 4 else { print("Cách dùng: soundtrack video.mp4 cues.txt out.mp4"); exit(1) }
let videoIn = URL(fileURLWithPath: args[1])
let cuesFile = args[2], videoOut = URL(fileURLWithPath: args[3])

// MARK: - đọc mốc thời gian
var duration = 0.0
var cues: [(String, Double)] = []
for line in try! String(contentsOfFile: cuesFile, encoding: .utf8).split(separator: "\n") {
    let p = line.split(separator: " ")
    guard p.count == 2, let v = Double(p[1]) else { continue }
    if p[0] == "duration" { duration = v } else { cues.append((String(p[0]), v)) }
}
let N = Int(duration * SR)

// MARK: - nhạc nền
func freq(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

var musicL = [Float](repeating: 0, count: N), musicR = [Float](repeating: 0, count: N)

// Vòng hợp âm êm: Cmaj7 – Am7 – Fmaj7 – G6, mỗi hợp âm 4 giây; kết bằng Cmaj7.
let chords: [[Double]] = [
    [48, 55, 59, 64], [45, 52, 55, 60], [41, 48, 52, 57], [43, 50, 52, 59],
]
let bar = 4.0
let bars = Int(ceil(duration / bar))

func addTone(_ f: Double, start: Double, length: Double, amp: Double, attack: Double, release: Double,
             detune: Double = 0, pan: Double = 0.5, harmonics: [(Double, Double)] = [(1, 1)]) {
    let s0 = max(0, Int(start * SR)), s1 = min(N, Int((start + length + release) * SR))
    guard s0 < s1 else { return }
    let gl = Float(amp * sqrt(1 - pan)), gr = Float(amp * sqrt(pan))
    for i in s0..<s1 {
        let t = Double(i) / SR - start
        var env = min(1, t / attack)
        if t > length { env *= max(0, 1 - (t - length) / release) }
        env = env * env * (3 - 2 * env) // làm mượt
        var v = 0.0
        for (h, a) in harmonics {
            v += a * sin(2 * .pi * f * h * (1 + detune) * t)
        }
        let x = Float(v * env)
        musicL[i] += x * gl; musicR[i] += x * gr
    }
}

for b in 0..<bars {
    let start = Double(b) * bar
    let chord = b == bars - 1 ? chords[0] : chords[b % 4]
    let len = b == bars - 1 ? duration - start - 0.2 : bar
    // pad: hai lớp lệch tông rất nhẹ cho dày và ấm
    for (k, n) in chord.enumerated() {
        let pan = 0.3 + 0.4 * Double(k) / 3
        addTone(freq(n), start: start, length: len, amp: 0.045, attack: 1.4, release: 1.6, detune: 0.0018, pan: pan,
                harmonics: [(1, 1), (2, 0.18), (3, 0.05)])
        addTone(freq(n), start: start, length: len, amp: 0.045, attack: 1.4, release: 1.6, detune: -0.0018, pan: 1 - pan,
                harmonics: [(1, 1), (2, 0.18)])
    }
    // trầm
    addTone(freq(chord[0] - 12), start: start, length: len, amp: 0.08, attack: 0.6, release: 1.2,
            harmonics: [(1, 1), (2, 0.25)])
}

// Chuông nhẹ (từ giây 8 đến gần cuối): nốt rải trên các nốt của hợp âm, nhịp 1 giây, có nghỉ.
var seed: UInt64 = 20261128
func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
var beat = 6.0
while beat < duration - 4 {
    let b = Int(beat / bar)
    let chord = chords[b % 4]
    if rnd() < 0.78 {
        let n = chord[Int(rnd() * 4) % 4] + (rnd() < 0.55 ? 24 : 12)
        let f = freq(n)
        let s0 = Int(beat * SR), s1 = min(N, s0 + Int(3.0 * SR))
        let pan = 0.25 + 0.5 * rnd()
        let amp = 0.035 + 0.015 * rnd()
        for i in s0..<s1 {
            let t = Double(i - s0) / SR
            let env = min(1, t / 0.006) * exp(-t / 0.9)
            let v = sin(2 * .pi * f * t) + 0.25 * sin(2 * .pi * f * 2.01 * t) * exp(-t / 0.3) + 0.08 * sin(2 * .pi * f * 3.98 * t) * exp(-t / 0.15)
            let x = Float(v * env * amp)
            musicL[i] += x * Float(sqrt(1 - pan)); musicR[i] += x * Float(sqrt(pan))
        }
    }
    beat += rnd() < 0.2 ? 0.5 : 1.0
}

// Vang (reverb) đơn giản: các bộ lọc comb song song + all-pass
func reverb(_ x: [Float], _ combs: [Int], _ aps: [Int]) -> [Float] {
    var out = [Float](repeating: 0, count: x.count)
    for d in combs {
        var buf = [Float](repeating: 0, count: d); var idx = 0
        for i in 0..<x.count {
            let y = buf[idx]; buf[idx] = x[i] + y * 0.82; idx = (idx + 1) % d
            out[i] += y * 0.25
        }
    }
    for d in aps {
        var buf = [Float](repeating: 0, count: d); var idx = 0
        for i in 0..<out.count {
            let b = buf[idx]; let y = -out[i] + b; buf[idx] = out[i] + b * 0.5; idx = (idx + 1) % d
            out[i] = y
        }
    }
    return out
}
let wetL = reverb(musicL, [1557, 1617, 1491, 1422], [225, 556])
let wetR = reverb(musicR, [1617, 1557, 1422, 1491], [341, 441])
for i in 0..<N { musicL[i] += wetL[i] * 0.35; musicR[i] += wetR[i] * 0.35 }

// chuẩn hoá nhạc về đỉnh 1
var peak: Float = 0.0001
for i in 0..<N { peak = max(peak, abs(musicL[i]), abs(musicR[i])) }
for i in 0..<N { musicL[i] /= peak; musicR[i] /= peak }

// MARK: - âm lượng cuối: nhạc là âm thanh duy nhất, fade đầu/cuối
var mixL = [Float](repeating: 0, count: N), mixR = [Float](repeating: 0, count: N)
for i in 0..<N {
    let t = Double(i) / SR
    let g = Float(0.6 * min(1, t / 2.5) * min(1, (duration - t) / 4))
    mixL[i] = 0.89 * tanh(musicL[i] * g)
    mixR[i] = 0.89 * tanh(musicR[i] * g)
}

// MARK: - ghi AAC
let tmpDir = FileManager.default.temporaryDirectory
let audioURL = tmpDir.appendingPathComponent("smile-demo-audio.m4a")
try? FileManager.default.removeItem(at: audioURL)
do {
    let out = try AVAudioFile(forWriting: audioURL, settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: SR, AVNumberOfChannelsKey: 2,
        AVEncoderBitRateKey: 192_000,
    ], commonFormat: .pcmFormatFloat32, interleaved: false)
    let chunk = 44100
    var pos = 0
    let fmt = AVAudioFormat(standardFormatWithSampleRate: SR, channels: 2)!
    while pos < N {
        let n = min(chunk, N - pos)
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        for k in 0..<n { b.floatChannelData![0][k] = mixL[pos + k]; b.floatChannelData![1][k] = mixR[pos + k] }
        try out.write(from: b)
        pos += n
    }
}
print("Đã trộn âm thanh (\(Int(duration)) giây)")

// MARK: - ghép vào video
let comp = AVMutableComposition()
let vAsset = AVURLAsset(url: videoIn), aAsset = AVURLAsset(url: audioURL)
let sem = DispatchSemaphore(value: 0)
Task {
    let vt = try! await vAsset.loadTracks(withMediaType: .video).first!
    let at = try! await aAsset.loadTracks(withMediaType: .audio).first!
    let vDur = try! await vAsset.load(.duration)
    let range = CMTimeRange(start: .zero, duration: vDur)
    let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
    try! cv.insertTimeRange(range, of: vt, at: .zero)
    let aDur = try! await aAsset.load(.duration)
    let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
    try! ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(aDur, vDur)), of: at, at: .zero)
    try? FileManager.default.removeItem(at: videoOut)
    let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough)!
    do {
        try await ex.export(to: videoOut, as: .mp4)
        print("Đã xuất video có tiếng: \(videoOut.path)")
    } catch { print("Lỗi ghép video: \(error)") }
    sem.signal()
}
sem.wait()
