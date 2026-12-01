// Smile — một ô nhỏ nổi trên màn hình, nhắc anh mỉm cười và hít thở khi họp Zoom / Google Meet.
// Toàn bộ xử lý hình ảnh chạy trên máy (Apple Vision), không gửi gì ra ngoài.

import AppKit
import AVFoundation
import Vision
import ServiceManagement
import CryptoKit
import CoreMediaIO
import os

let updateLog = Logger(subsystem: "app.thovacuoi", category: "update")
func ulog(_ s: String) { updateLog.notice("\(s, privacy: .public)") }

// MARK: - Tự cập nhật
// App đọc file appcast.json ở địa chỉ TVCUpdateURL (Info.plist). Nếu có bản mới hơn: tải file .zip,
// kiểm tra chữ ký Ed25519 bằng khóa công khai nhúng sẵn (TVCUpdatePublicKey), giải nén,
// rồi chờ lúc không họp mới thay app và tự mở lại.

struct UpdateInfo: Codable {
    let version: String
    let build: Int
    let url: String
    let signature: String
    let notes: String?
}

final class Updater {
    let feedURL: URL?
    let publicKey: Curve25519.Signing.PublicKey?
    private(set) var pending: (info: UpdateInfo, app: URL)?
    private(set) var checking = false
    var lastError: String?
    var onMessage: ((String) -> Void)?

    init() {
        let info = Bundle.main.infoDictionary ?? [:]
        feedURL = (info["TVCUpdateURL"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        publicKey = (info["TVCUpdatePublicKey"] as? String).flatMap { Data(base64Encoded: $0) }
            .flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }
    }

    var enabled: Bool { feedURL != nil && publicKey != nil }
    static var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    static var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0 }

    func check(manual: Bool) {
        guard enabled, !checking, pending == nil, let feedURL, let publicKey else {
            if manual && !enabled { onMessage?("Chưa cấu hình cập nhật") }
            return
        }
        checking = true
        ulog("kiểm tra \(feedURL.absoluteString)")
        Task {
            defer { Task { @MainActor in self.checking = false } }
            do {
                var req = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 30)
                req.setValue("Smile/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
                let (data, _) = try await URLSession.shared.data(for: req)
                let info = try JSONDecoder().decode(UpdateInfo.self, from: data)
                guard info.build > Self.currentBuild else {
                    if manual { await MainActor.run { self.onMessage?("Bạn đang dùng bản mới nhất ✓") } }
                    return
                }
                guard let zipURL = URL(string: info.url), zipURL.scheme == "https" || zipURL.isFileURL else {
                    throw NSError(domain: "update", code: 1, userInfo: [NSLocalizedDescriptionKey: "Link tải không an toàn"])
                }
                let (tmp, _) = try await URLSession.shared.download(from: zipURL)
                let zip = try Data(contentsOf: tmp)
                guard let sig = Data(base64Encoded: info.signature), publicKey.isValidSignature(sig, for: zip) else {
                    throw NSError(domain: "update", code: 2, userInfo: [NSLocalizedDescriptionKey: "Chữ ký bản cập nhật không hợp lệ"])
                }
                let app = try Self.unpack(zip, expectBuild: info.build)
                ulog("sẵn sàng cài bản \(info.version)")
                await MainActor.run {
                    self.pending = (info, app)
                    self.lastError = nil
                    if manual { self.onMessage?("Đã tải bản \(info.version), sẽ cài khi bạn rảnh") }
                }
            } catch {
                ulog("lỗi: \(error)")
                await MainActor.run {
                    self.lastError = error.localizedDescription
                    if manual { self.onMessage?("Không kiểm tra được cập nhật") }
                }
            }
        }
    }

    /// Giải nén vào thư mục tạm và kiểm tra đúng là app của mình, đúng phiên bản.
    static func unpack(_ zip: Data, expectBuild: Int) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thovacuoi-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let zipFile = dir.appendingPathComponent("update.zip")
        try zip.write(to: zipFile)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zipFile.path, dir.appendingPathComponent("x").path]
        try p.run(); p.waitUntilExit()
        let x = dir.appendingPathComponent("x")
        guard p.terminationStatus == 0,
              let name = try FileManager.default.contentsOfDirectory(atPath: x.path).first(where: { $0.hasSuffix(".app") }),
              let b = Bundle(url: x.appendingPathComponent(name)),
              b.bundleIdentifier == Bundle.main.bundleIdentifier,
              Int(b.infoDictionary?["CFBundleVersion"] as? String ?? "") == expectBuild else {
            throw NSError(domain: "update", code: 3, userInfo: [NSLocalizedDescriptionKey: "Gói cập nhật không đúng"])
        }
        return b.bundleURL
    }

    /// Thay app hiện tại bằng bản mới rồi mở lại. Trả về false nếu không ghi được vào thư mục app.
    func install() -> Bool {
        guard let (info, newApp) = pending else { return false }
        let target = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            lastError = "Không có quyền ghi vào \(target.deletingLastPathComponent().path)"
            ulog(lastError!)
            return false
        }
        ulog("đang cài bản \(info.version)")
        UserDefaults.standard.set(info.version, forKey: "justUpdatedTo")
        // $2: app cũ, $3: bản mới đã giải nén, $4: chỗ đặt bản mới (cùng thư mục, có thể đổi tên app)
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.3; done
        rm -rf "$2.old"
        if mv "$2" "$2.old"; then
          if [ "$4" != "$2" ]; then rm -rf "$4"; fi
          if mv "$3" "$4"; then rm -rf "$2.old"; else mv "$2.old" "$2"; fi
        fi
        if [ -d "$4" ]; then T="$4"; else T="$2"; fi
        xattr -dr com.apple.quarantine "$T" 2>/dev/null
        open "$T"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        let dest = target.deletingLastPathComponent().appendingPathComponent(newApp.lastPathComponent)
        p.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), target.path, newApp.path, dest.path]
        do { try p.run() } catch { lastError = error.localizedDescription; return false }
        NSApp.terminate(nil)
        return true
    }
}

// MARK: - Kiểm tra camera có đang được dùng ở đâu đó không (CoreMediaIO)

enum CameraProbe {
    static func address(_ sel: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(sel),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }
    /// true nếu bất kỳ camera nào đang chạy (kể cả do chính app này).
    static func runningSomewhere() -> Bool {
        var addr = address(Int(kCMIOHardwarePropertyDevices))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == 0, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &addr, 0, nil, size, &used, &ids) == 0 else { return false }
        for id in ids {
            var a = address(Int(kCMIODevicePropertyDeviceIsRunningSomewhere))
            var v: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &v) == 0, v != 0 { return true }
        }
        return false
    }
}

// MARK: - Cài đặt

enum Mode: String { case auto, always, off }

struct Baseline: Codable { var width, lift, brow, lipH: Double }
struct Sample { var width, lift, brow, lipH: Double }

enum Prefs {
    static let d = UserDefaults.standard
    static var mode: Mode {
        get { Mode(rawValue: d.string(forKey: "mode") ?? "") ?? .auto }
        set { d.set(newValue.rawValue, forKey: "mode") }
    }
    static var noSmileSec: Double {
        get { let v = d.double(forKey: "noSmileSec"); return v > 0 ? v : 60 }
        set { d.set(newValue, forKey: "noSmileSec") }
    }
    /// Độ nhạy nhận nụ cười: 1 (khó tính) … 10 (dễ nhận). Mặc định 5.
    static var sensitivityLevel: Int {
        get {
            if d.object(forKey: "sensitivityLevel") != nil { return min(10, max(1, d.integer(forKey: "sensitivityLevel"))) }
            let old = d.double(forKey: "sensitivity") // chuyển từ bản cũ (0.7 / 1.0 / 1.4)
            return old > 0 ? min(10, max(1, Int(((old - 0.6) / 0.1).rounded()) + 1)) : 5
        }
        set { d.set(newValue, forKey: "sensitivityLevel") }
    }
    /// Hệ số nhân: mức 1 = 0.6, mức 5 = 1.0, mức 10 = 1.5
    static var sensitivity: Double { 0.6 + Double(sensitivityLevel - 1) * 0.1 }
    /// Nhắc thở đúng theo giờ đồng hồ (:00, :15, :30…) thay vì tính từ lúc mở app.
    static var breathOnClock: Bool {
        get { d.bool(forKey: "breathOnClock") }
        set { d.set(newValue, forKey: "breathOnClock") }
    }
    static var baseline: Baseline? {
        get { d.data(forKey: "baseline").flatMap { try? JSONDecoder().decode(Baseline.self, from: $0) } }
        set { d.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "baseline") }
    }
    /// Ô nhắc tự chuyển sang màn hình có cửa sổ đang làm việc.
    static var followScreen: Bool {
        get { d.object(forKey: "followScreen") == nil ? true : d.bool(forKey: "followScreen") }
        set { d.set(newValue, forKey: "followScreen") }
    }
    /// Vị trí ô nhắc (tâm-x, đáy) nhớ riêng cho từng màn hình.
    static func anchor(for screenID: String, frame: NSRect) -> NSPoint? {
        if let v = (d.dictionary(forKey: "anchors") as? [String: [Double]])?[screenID], v.count == 2 {
            return NSPoint(x: v[0], y: v[1])
        }
        if let old = anchor, frame.contains(old) { return old } // vị trí từ bản cũ
        return nil
    }
    static func setAnchor(_ p: NSPoint?, for screenID: String) {
        var all = (d.dictionary(forKey: "anchors") as? [String: [Double]]) ?? [:]
        all[screenID] = p.map { [Double($0.x), Double($0.y)] }
        d.set(all, forKey: "anchors")
        if p == nil { anchor = nil }
    }
    static var anchor: NSPoint? { // (bản cũ) tâm-x và đáy của ô nhắc
        get { d.object(forKey: "anchorX") == nil ? nil : NSPoint(x: d.double(forKey: "anchorX"), y: d.double(forKey: "anchorY")) }
        set {
            if let p = newValue { d.set(p.x, forKey: "anchorX"); d.set(p.y, forKey: "anchorY") }
            else { d.removeObject(forKey: "anchorX"); d.removeObject(forKey: "anchorY") }
        }
    }
    static let cooldown: Double = 90
    /// Khoảng cách giữa hai lần nhắc thở, tính bằng phút (0 = tắt).
    static var breathMin: Double {
        get { d.object(forKey: "breathMin") == nil ? 20 : d.double(forKey: "breathMin") }
        set { d.set(newValue, forKey: "breathMin") }
    }
    /// Nhắc thở cả khi không trong cuộc họp.
    static var breathAlways: Bool {
        get { d.bool(forKey: "breathAlways") }
        set { d.set(newValue, forKey: "breathAlways") }
    }
    /// Cho người xem chia sẻ màn hình thấy ô nhắc (mặc định: giấu, chỉ mình bạn thấy).
    static var showInShare: Bool {
        get { d.bool(forKey: "showInShare") }
        set { d.set(newValue, forKey: "showInShare") }
    }
    /// Phát một tiếng chuông nhỏ khi bắt đầu nhắc thở.
    static var breathSound: Bool { breathBell != "none" }
    /// Tiếng chuông khi bắt đầu thở: "none" hoặc tên trong Bells.all (file bell-<tên>.wav trong app).
    static var breathBell: String {
        get {
            if let v = d.string(forKey: "breathBell") { return v }
            // từ bản cũ: đã tắt chuông thì giữ tắt
            return d.object(forKey: "breathSound") != nil && !d.bool(forKey: "breathSound") ? "none" : "temple"
        }
        set { d.set(newValue, forKey: "breathBell") }
    }
    static var breathCycles: Int {
        get { let v = d.integer(forKey: "breathCycles"); return v > 0 ? v : 3 }
        set { d.set(newValue, forKey: "breathCycles") }
    }
}

/// Các tiếng chuông nhắc thở (tạo bằng sound/make-bells.py).
enum Bells {
    static let all: [(id: String, name: String)] = [
        ("temple", "Chuông chùa"), ("bowl", "Bát hát"), ("chimes", "Chuông gió"),
        ("kalimba", "Đàn kalimba"), ("tingsha", "Chuông Tây Tạng"),
    ]
}

/// Nhịp thở: hít vào 4 giây, thở ra 6 giây (thở ra dài giúp thả lỏng).
enum Breath {
    static let inhale = 4.0, exhale = 6.0
    static var cycle: Double { inhale + exhale }
    /// Vài giây "gọi" trước khi bắt đầu đếm nhịp, để kịp nhận ra và không lỡ hơi thở đầu.
    static let intro = 3.0
    static let color = NSColor(srgbRed: 0.56, green: 0.62, blue: 0.98, alpha: 1) // tím lavender dịu
}

// MARK: - Đọc nét mặt từ camera

final class FaceAnalyzer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "thovacuoi.face")
    private var lastT: CFTimeInterval = 0
    private var currentDeviceID: String?
    private var outputAdded = false
    var onSample: ((Sample?) -> Void)?
    private(set) var running = false

    func start(device: AVCaptureDevice?) {
        running = true
        queue.async { [self] in
            configure(device)
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        running = false
        queue.async { [self] in if session.isRunning { session.stopRunning() } }
    }

    private func configure(_ preferred: AVCaptureDevice?) {
        guard let device = preferred ?? AVCaptureDevice.default(for: .video) else { return }
        if device.uniqueID == currentDeviceID { return }
        guard let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        else { session.sessionPreset = .medium }
        if session.canAddInput(input) { session.addInput(input); currentDeviceID = device.uniqueID }
        if !outputAdded {
            let out = AVCaptureVideoDataOutput()
            out.alwaysDiscardsLateVideoFrames = true
            out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            out.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(out) { session.addOutput(out); outputAdded = true }
        }
        session.commitConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from c: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        if now - lastT < 0.25 { return } // ~4 hình/giây là đủ, nhẹ máy
        lastT = now
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        let req = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up).perform([req])
        let size = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        let face = req.results?.max { $0.boundingBox.width < $1.boundingBox.width }
        let s = face.flatMap { Self.measure($0, size) }
        DispatchQueue.main.async { self.onSample?(s) }
    }

    /// Đo hình dạng miệng và chân mày, chuẩn hoá theo khoảng cách hai mắt và độ nghiêng đầu.
    static func measure(_ f: VNFaceObservation, _ size: CGSize) -> Sample? {
        guard let lm = f.landmarks, let lips = lm.outerLips, let le = lm.leftEye, let re = lm.rightEye,
              let lb = lm.leftEyebrow, let rb = lm.rightEyebrow else { return nil }
        func pts(_ r: VNFaceLandmarkRegion2D) -> [CGPoint] { r.pointsInImage(imageSize: size) }
        func centroid(_ p: [CGPoint]) -> CGPoint {
            CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
        }
        let eL = centroid(pts(le)), eR = centroid(pts(re))
        let iod = hypot(eR.x - eL.x, eR.y - eL.y)
        guard iod > 8 else { return nil }
        let ang = atan2(eR.y - eL.y, eR.x - eL.x)
        let mid = CGPoint(x: (eL.x + eR.x) / 2, y: (eL.y + eR.y) / 2)
        let c = cos(-ang), s = sin(-ang)
        func norm(_ p: CGPoint) -> CGPoint {
            let dx = p.x - mid.x, dy = p.y - mid.y
            return CGPoint(x: (dx * c - dy * s) / iod, y: (dx * s + dy * c) / iod)
        }
        let eyes = (pts(le) + pts(re)).map(norm)
        let brows = (pts(lb) + pts(rb)).map(norm)
        var brow = centroid(brows).y - centroid(eyes).y
        let flip: CGFloat = brow >= 0 ? 1 : -1 // tự nhận chiều trục y
        brow *= flip
        let L = pts(lips).map(norm).map { CGPoint(x: $0.x, y: $0.y * flip) }
        guard let lc = L.min(by: { $0.x < $1.x }), let rc = L.max(by: { $0.x < $1.x }),
              let top = L.map(\.y).max(), let bot = L.map(\.y).min() else { return nil }
        let center = (top + bot) / 2
        return Sample(width: Double(rc.x - lc.x),
                      lift: Double((lc.y + rc.y) / 2 - center),
                      brow: Double(brow),
                      lipH: Double(top - bot))
    }
}

// MARK: - Ô nhắc nhỏ

final class PillView: NSView {
    let bg = CALayer()
    let track = CALayer()
    let fill = CALayer()
    /// Nét biểu cảm: cong xuống (‿) = đang cười, ngang = bình thường, cong lên (⌒) = nghiêm/căng.
    let mood = CAShapeLayer()
    let message = NSTextField(labelWithString: "")
    var expanded = false { didSet { needsLayout = true } }
    var trackWidth: CGFloat = 22 { didSet { needsLayout = true } } // vạch khi ô đang dãn ra
    var onRightClick: ((NSEvent) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(bg)
        bg.backgroundColor = NSColor(white: 0.1, alpha: 0.82).cgColor
        bg.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
        bg.borderWidth = 0.5
        layer?.addSublayer(track)
        track.backgroundColor = NSColor(white: 1, alpha: 0.14).cgColor
        track.addSublayer(fill)
        fill.shadowOpacity = 1
        fill.shadowRadius = 4
        fill.shadowOffset = .zero
        mood.fillColor = nil
        mood.strokeColor = NSColor(white: 1, alpha: 0.92).cgColor
        mood.lineWidth = 2
        mood.lineCap = .round
        layer?.addSublayer(mood)
        message.font = .systemFont(ofSize: 12, weight: .semibold)
        message.textColor = .white
        message.alphaValue = 0
        addSubview(message)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }
    override func rightMouseDown(with e: NSEvent) { onRightClick?(e) }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let b = bounds
        bg.frame = b
        bg.cornerRadius = b.height / 2
        mood.frame = NSRect(x: 8, y: 0, width: 16, height: b.height)
        let tx: CGFloat = 30
        if expanded {
            track.frame = NSRect(x: b.width - trackWidth - 8, y: (b.height - 5) / 2, width: trackWidth, height: 5)
            message.sizeToFit()
            message.frame.origin = NSPoint(x: tx, y: (b.height - message.frame.height) / 2)
        } else {
            track.frame = NSRect(x: tx, y: (b.height - 6) / 2, width: b.width - tx - 9, height: 6)
        }
        track.cornerRadius = track.frame.height / 2
        CATransaction.commit()
    }

    /// value: -1 (nghiêm) … 0 (bình thường) … 1 (cười). widthScale: độ dài nét (dùng khi thở).
    func setMood(_ value: Double, alpha: CGFloat = 0.92, widthScale: CGFloat = 1) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let h = mood.bounds.height, cx: CGFloat = 8, cy = h / 2
        let w = 14 * widthScale
        let a = CGFloat(max(-1, min(1, value))) * 4.2
        let p = CGMutablePath()
        p.move(to: CGPoint(x: cx - w / 2, y: cy + a * 0.5))
        p.addQuadCurve(to: CGPoint(x: cx + w / 2, y: cy + a * 0.5), control: CGPoint(x: cx, y: cy - a * 1.5))
        mood.path = p
        mood.strokeColor = NSColor(white: 1, alpha: alpha).cgColor
        CATransaction.commit()
    }

    /// Làm ô nổi bật lên (0 = bình thường, 1 = sáng nhất): nền ánh tím, viền dày và sáng.
    func attention(_ k: Double, color: NSColor) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let k = CGFloat(max(0, min(1, k)))
        let base = NSColor(white: 0.1, alpha: 0.82)
        bg.backgroundColor = (base.blended(withFraction: 0.55 * k, of: color) ?? base).cgColor
        bg.borderWidth = 0.5 + 1.5 * k
        bg.borderColor = color.withAlphaComponent(0.25 + 0.75 * k).cgColor
        CATransaction.commit()
    }

    func render(temp: Double, color: NSColor, breathe: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let t = max(0.08, min(1, temp))
        fill.frame = NSRect(x: 0, y: 0, width: track.bounds.width * t, height: track.bounds.height)
        fill.cornerRadius = track.bounds.height / 2
        fill.backgroundColor = color.cgColor
        fill.shadowColor = color.cgColor
        fill.shadowRadius = 3 + 5 * breathe
        bg.borderColor = color.withAlphaComponent(0.15 + 0.55 * breathe).cgColor
        CATransaction.commit()
    }
}

// MARK: - Thanh trượt trong menu

final class SliderMenuView: NSView {
    let slider = NSSlider(value: 5, minValue: 1, maxValue: 10, target: nil, action: nil)
    let valueLabel = NSTextField(labelWithString: "")
    var onChange: ((Int) -> Void)?

    init(title: String, left: String, right: String, value: Int) {
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 66))
        let t = NSTextField(labelWithString: title)
        t.font = .menuFont(ofSize: 0)
        t.frame = NSRect(x: 21, y: 44, width: 170, height: 17)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.frame = NSRect(x: 190, y: 44, width: 52, height: 17)
        slider.numberOfTickMarks = 10
        slider.allowsTickMarkValuesOnly = true
        slider.tickMarkPosition = .below
        slider.isContinuous = true
        slider.integerValue = value
        slider.frame = NSRect(x: 18, y: 18, width: 226, height: 26)
        slider.target = self
        slider.action = #selector(changed)
        for (txt, x, align) in [(left, CGFloat(21), NSTextAlignment.left), (right, CGFloat(140), .right)] {
            let l = NSTextField(labelWithString: txt)
            l.font = .systemFont(ofSize: 10); l.textColor = .tertiaryLabelColor; l.alignment = align
            l.frame = NSRect(x: x, y: 2, width: 102, height: 14)
            addSubview(l)
        }
        [t, valueLabel, slider].forEach(addSubview)
        updateLabel()
    }
    required init?(coder: NSCoder) { fatalError() }
    func updateLabel() { valueLabel.stringValue = "\(slider.integerValue)/10" }
    @objc func changed() { updateLabel(); onChange?(slider.integerValue) }
}

// MARK: - Bảng màu "nhiệt độ"

enum Thermo {
    // mát (đang cười) → nóng (nghiêm/căng lâu)
    static let stops: [(Double, (Double, Double, Double))] = [
        (0.00, (0.24, 0.71, 0.92)), // xanh trời
        (0.30, (0.30, 0.83, 0.63)), // xanh bạc hà
        (0.55, (0.97, 0.79, 0.28)), // vàng nắng
        (0.78, (0.95, 0.55, 0.22)), // cam
        (1.00, (0.91, 0.29, 0.31)), // đỏ
    ]
    static func color(_ t: Double) -> NSColor {
        let t = max(0, min(1, t))
        for i in 1..<stops.count where t <= stops[i].0 {
            let (t0, a) = stops[i - 1], (t1, b) = stops[i]
            let k = (t - t0) / (t1 - t0)
            return NSColor(srgbRed: a.0 + (b.0 - a.0) * k, green: a.1 + (b.1 - a.1) * k,
                           blue: a.2 + (b.2 - a.2) * k, alpha: 1)
        }
        let c = stops.last!.1
        return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let compact = NSSize(width: 74, height: 24)
    var panel: NSPanel!
    var pill: PillView!
    var statusItem: NSStatusItem!
    let menu = NSMenu()
    let analyzer = FaceAnalyzer()
    let updater = Updater()
    var installFailedFor: Int? = nil

    // trạng thái
    var active = false
    var inMeeting = false
    /// Lý do đang tạm dừng camera: máy ngủ, màn hình tắt, màn hình khoá, chuyển sang người dùng khác.
    var pausedFor = Set<String>()
    /// Máy đang ngủ/màn hình tắt/khoá: app "ngủ" theo, không làm gì cả.
    var asleep: Bool { !pausedFor.isEmpty }
    var busyStreak = 0, idleStreak = 0
    var temp = 0.0, shownTemp = 0.0
    var smile = 0.0, tense = 0.0
    var lastSampleT = CACurrentMediaTime()
    var lastNudge = 0.0
    var calibration: [Sample]? = nil
    var smileTime = 0.0, totalTime = 0.0
    var messageUntil = 0.0
    var resizing = false
    var breathStart: Double? = nil
    var chime: NSSound?

    /// Phát tiếng chuông. Giữ tham chiếu tới âm thanh: nếu là biến tạm, nó bị giải phóng ngay và không kêu.
    func playBell(_ id: String) {
        chime?.stop()
        guard id != "none" else { chime = nil; return }
        chime = Bundle.main.url(forResource: "bell-\(id)", withExtension: "wav")
            .flatMap { NSSound(contentsOf: $0, byReference: true) }
            ?? NSSound(contentsOfFile: "/System/Library/Sounds/Glass.aiff", byReference: true)
        chime?.volume = 0.35
        chime?.play()
    }
    var lastBreath = CACurrentMediaTime()
    var lastBreathSlot = -1
    enum Look { case face, noFace, calibrating }
    var look = Look.face
    var moodTarget = 0.0, moodShown = 0.0
    var avUnreliable = false, probing = false

    /// Bản cũ tên "Thở và Cười.app" được cập nhật tại chỗ: tự đổi tên thư mục app thành "Smile.app" rồi mở lại.
    func renameLegacyBundleIfNeeded() -> Bool {
        let me = Bundle.main.bundleURL
        guard me.lastPathComponent != "Smile.app", me.lastPathComponent.hasPrefix("Th") else { return false }
        let dest = me.deletingLastPathComponent().appendingPathComponent("Smile.app")
        guard !FileManager.default.fileExists(atPath: dest.path),
              FileManager.default.isWritableFile(atPath: me.deletingLastPathComponent().path) else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; mv \"$2\" \"$3\" && open \"$3\" || open \"$2\"",
                       "sh", String(ProcessInfo.processInfo.processIdentifier), me.path, dest.path]
        guard (try? p.run()) != nil else { return false }
        ulog("đổi tên \(me.lastPathComponent) → Smile.app")
        NSApp.terminate(nil)
        return true
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        if renameLegacyBundleIfNeeded() { return }
        if !UserDefaults.standard.bool(forKey: "anchorsResetV17") {
            UserDefaults.standard.set(true, forKey: "anchorsResetV17")
            UserDefaults.standard.removeObject(forKey: "anchors")
            Prefs.anchor = nil
        }
        setupPanel()
        setupStatusItem()
        analyzer.onSample = { [weak self] s in self?.handle(s) }

        if Prefs.baseline == nil { calibration = [] }

        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard self?.asleep == false else { return } // máy ngủ: không dò camera, không nhắc thở, không cài cập nhật
            self?.pollMeeting()
            self?.checkBreath()
            self?.installUpdateIfIdle()
        }
        Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            if self?.asleep == false { self?.animate() }
        }
        // Theo màn hình đang làm việc: khi đổi app và định kỳ (bắt cả lúc kéo cửa sổ sang màn hình khác)
        Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            if self?.asleep == false { self?.followActiveScreen() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.followActiveScreen() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.settleScreens() // cắm/rút màn hình, máy thức dậy
        }
        watchSleepAndLock()
        refresh()

        // Cập nhật: kiểm tra 20 giây sau khi mở, rồi mỗi 4 giờ
        updater.onMessage = { [weak self] m in self?.flash(m) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { if !self.asleep { self.updater.check(manual: false) } }
        Timer.scheduledTimer(withTimeInterval: 4 * 3600, repeats: true) { [weak self] _ in
            if self?.asleep == false { self?.updater.check(manual: false) }
        }
        if let v = UserDefaults.standard.string(forKey: "justUpdatedTo") {
            UserDefaults.standard.removeObject(forKey: "justUpdatedTo")
            UserDefaults.standard.set(v, forKey: "unseenWhatsNew") // đánh dấu "Có gì mới" trong menu đến khi xem
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self.flash("Đã lên bản \(v) · xem có gì mới ở menu")
            }
        }
    }

    /// Chỉ thay app khi không trong cuộc họp và không đang thở, để không làm phiền.
    func installUpdateIfIdle() {
        guard !asleep else { return }
        guard let p = updater.pending else { return }
        // "Rảnh" = không có app nào đang dùng camera (không họp) và không đang hướng dẫn thở.
        // Không dựa vào `active` vì ở chế độ "Luôn bật" app luôn active.
        guard !inMeeting, busyStreak == 0, breathStart == nil, installFailedFor != p.info.build else { return }
        if !updater.install() { installFailedFor = p.info.build }
    }

    /// Hiện ô nhắc với một dòng chữ trong vài giây, kể cả khi đang không họp.
    func flash(_ text: String) {
        guard !asleep else { return }
        if !active {
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.3; panel.animator().alphaValue = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { self.fadeOutIfIdle() }
        }
        showMessage(text, seconds: 4)
    }

    // MARK: cửa sổ nổi
    func setupPanel() {
        currentScreenID = (activeWindowScreen() ?? NSScreen.main).map(screenID)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: compact),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        // Mặc định giấu ô nhắc khỏi chia sẻ màn hình (người xem không thấy); bật trong menu nếu muốn họ thấy.
        panel.sharingType = Prefs.showInShare ? .readOnly : .none
        panel.delegate = self
        pill = PillView(frame: NSRect(origin: .zero, size: compact))
        pill.autoresizingMask = [.width, .height]
        pill.onRightClick = { [weak self] e in
            guard let self else { return }
            NSMenu.popUpContextMenu(self.menu, with: e, for: self.pill)
        }
        panel.contentView = pill
        placePanel(width: compact.width)
        panel.alphaValue = 0
    }

    // MARK: đi theo màn hình đang làm việc
    var currentScreenID: String?

    func screenID(_ s: NSScreen) -> String {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? s.localizedName
    }

    /// Màn hình đang đặt ô nhắc (mặc định: màn hình chính).
    var currentScreen: NSScreen {
        NSScreen.screens.first { screenID($0) == currentScreenID } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Màn hình chứa cửa sổ trên cùng của app đang được dùng (không cần quyền ghi màn hình: chỉ đọc vị trí cửa sổ).
    func activeWindowScreen() -> NSScreen? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first else { return nil }
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary,
                  let cg = CGRect(dictionaryRepresentation: bd), cg.width > 80, cg.height > 60 else { continue }
            // toạ độ CoreGraphics (gốc trên-trái màn hình chính) → toạ độ AppKit (gốc dưới-trái)
            let r = NSRect(x: cg.minX, y: primary.frame.height - cg.maxY, width: cg.width, height: cg.height)
            func overlap(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(r); return i.isNull ? 0 : i.width * i.height }
            return NSScreen.screens.max { overlap($0) < overlap($1) }
        }
        return nil
    }

    func followActiveScreen() {
        guard Prefs.followScreen, NSEvent.pressedMouseButtons == 0, !resizing,
              let s = activeWindowScreen() else { return }
        let id = screenID(s)
        guard id != currentScreenID else { return }
        currentScreenID = id
        let width = panel.frame.width
        guard panel.alphaValue > 0.01 else { placePanel(width: width); return }
        // mờ đi ở màn hình cũ, hiện lại ở màn hình mới
        let target = panel.alphaValue
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; panel.animator().alphaValue = 0 }, completionHandler: {
            self.placePanel(width: width)
            NSAnimationContext.runAnimationGroup { $0.duration = 0.25; self.panel.animator().alphaValue = target }
        })
    }

    func defaultAnchor(_ s: NSScreen? = nil) -> NSPoint {
        let s = s ?? currentScreen
        // giữa mép trên, ngay dưới thanh menu: gần camera nhất
        return NSPoint(x: s.visibleFrame.midX, y: s.visibleFrame.maxY - compact.height - 6)
    }

    func placePanel(width: CGFloat, animate: Bool = false) {
        let scr = currentScreen
        var a = Prefs.anchor(for: screenID(scr), frame: scr.frame) ?? defaultAnchor(scr)
        if !scr.frame.contains(a) { a = defaultAnchor(scr) }
        let f = NSRect(x: a.x - width / 2, y: a.y, width: width, height: compact.height)
        resizing = true
        if animate {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                panel.animator().setFrame(f, display: true)
            }, completionHandler: { self.resizing = false })
        } else { panel.setFrame(f, display: true); resizing = false }
    }

    func windowDidMove(_ n: Notification) {
        // Chỉ nhớ vị trí khi chính người dùng kéo ô (đang giữ chuột). Khi máy thức dậy hay cắm/rút màn hình,
        // macOS tự dời cửa sổ; trước đây vị trí bị dời đó cũng bị nhớ, làm ô lệch khỏi chỗ camera.
        guard !resizing, NSEvent.pressedMouseButtons != 0 else { return }
        // người dùng kéo ô: nhớ vị trí cho màn hình nơi ô được thả
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        let scr = NSScreen.screens.first { $0.frame.contains(center) } ?? currentScreen
        currentScreenID = screenID(scr)
        Prefs.setAnchor(NSPoint(x: panel.frame.midX, y: panel.frame.minY), for: screenID(scr))
    }

    /// seconds = nil: không tự thu lại. sizeFor: chuỗi dùng để tính độ rộng (giữ ô không bị giật khi đổi chữ).
    func showMessage(_ text: String, seconds: Double? = 5, sizeFor: String? = nil, trackWidth: CGFloat = 22) {
        pill.trackWidth = trackWidth
        pill.message.stringValue = sizeFor ?? text
        pill.expanded = true
        pill.message.sizeToFit()
        let w = 7 + 18 + 5 + pill.message.frame.width + trackWidth + 18
        pill.message.stringValue = text
        placePanel(width: w, animate: true)
        pill.message.animator().alphaValue = 1
        messageUntil = seconds.map { CACurrentMediaTime() + $0 } ?? 0
    }

    func hideMessage() {
        messageUntil = 0
        pill.message.alphaValue = 0
        pill.expanded = false
        placePanel(width: compact.width, animate: true)
    }

    // MARK: phát hiện cuộc họp
    // Khi Zoom, Google Meet (Chrome/Safari/Arc…) hay app họp nào bật camera, ô nhắc tự hiện.
    func pollMeeting() {
        guard !asleep else { return }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { refresh(); return }
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified).devices
        guard !probing else { return }
        let avBusy = devices.first { $0.isInUseByAnotherApplication }
        // Dự phòng: hỏi thẳng CoreMediaIO xem camera có đang chạy ở đâu không (chỉ có nghĩa khi app mình không dùng camera)
        let busy = avBusy != nil || (!analyzer.running && CameraProbe.runningSomewhere())
        if busy { busyStreak += 1; idleStreak = 0 } else { idleStreak += 1; busyStreak = 0 }
        if !inMeeting && busyStreak >= 2 {
            inMeeting = true; meetingDevice = avBusy
            if avBusy == nil { avUnreliable = true }
            ulog("bắt đầu họp (camera bận, av=\(avBusy != nil))")
            refresh()
        }
        if inMeeting && idleStreak >= 5 {
            if analyzer.running && (avUnreliable || Prefs.mode == .always) {
                // Có máy báo sai "không bận" khi app mình cũng đang dùng camera: tạm dừng camera của mình để kiểm tra lại
                probing = true
                analyzer.stop()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    let still = CameraProbe.runningSomewhere()
                    self.probing = false
                    if still { self.idleStreak = 0; self.analyzer.start(device: self.meetingDevice) }
                    else { self.inMeeting = false; ulog("kết thúc họp"); self.analyzer.start(device: nil); self.refresh() }
                    if !self.active || self.asleep { self.analyzer.stop() }
                }
                return
            }
            inMeeting = false
            ulog("kết thúc họp")
            refresh()
        }
    }
    var meetingDevice: AVCaptureDevice?
    var askedCamera = false

    /// Tắt hẳn camera khi máy ngủ, màn hình tắt hay bị khoá; bật lại khi người dùng quay lại.
    func watchSleepAndLock() {
        let ws = NSWorkspace.shared.notificationCenter
        let pairs: [(Notification.Name, Notification.Name, String)] = [
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, "sleep"),
            (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, "screen"),
            (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, "session"),
        ]
        for (off, on, why) in pairs {
            ws.addObserver(forName: off, object: nil, queue: .main) { [weak self] _ in self?.pause(why, true) }
            ws.addObserver(forName: on, object: nil, queue: .main) { [weak self] _ in self?.pause(why, false) }
        }
        let dc = DistributedNotificationCenter.default()
        dc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.pause("lock", true) }
        dc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.pause("lock", false) }
    }

    /// Sau khi màn hình thay đổi (thức dậy, cắm/rút màn hình), macOS cần một lúc để xếp lại màn hình và thanh menu:
    /// đặt lại ô nhắc ngay, rồi thêm vài lần nữa cho chắc nó về đúng chỗ cạnh camera.
    func settleScreens() {
        for delay in [0.0, 1.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if let s = self.activeWindowScreen(), Prefs.followScreen { self.currentScreenID = self.screenID(s) }
                if !NSScreen.screens.contains(where: { self.screenID($0) == self.currentScreenID }) {
                    self.currentScreenID = (NSScreen.main ?? NSScreen.screens.first).map(self.screenID)
                }
                self.placePanel(width: self.panel.frame.width)
            }
        }
    }

    func pause(_ why: String, _ on: Bool) {
        if on { pausedFor.insert(why) } else { pausedFor.remove(why) }
        // Thức dậy thì coi như đã mở lại màn hình (có máy không gửi đủ cặp thông báo)
        if !on && why == "sleep" { pausedFor.remove("screen") }
        if !on { settleScreens() }
        ulog(on ? "tạm dừng camera (\(why))" : "hết tạm dừng (\(why)), còn: \(pausedFor.sorted())")
        if on {
            // Máy ngủ/khoá: dừng chuông, bỏ lần thở đang dở (không hiện chữ), ẩn ô nhắc ngay.
            chime?.stop()
            if breathStart != nil { endBreathing(skipped: true, quiet: true) }
            hideMessage()
            panel.alphaValue = 0; panel.orderOut(nil)
        } else if pausedFor.isEmpty {
            // Quay lại: tính giờ nhắc thở từ lúc này, không reo ngay khi vừa mở máy.
            lastBreath = CACurrentMediaTime()
            lastBreathSlot = clockSlot(minutes: max(1, Prefs.breathMin)).0
        }
        refresh()
        if !pausedFor.isEmpty { analyzer.stop() } // chắc chắn tắt, kể cả khi đang dò camera
    }

    func refresh() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined && !askedCamera {
            askedCamera = true
            AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async { self.refresh() } }
        }
        let allowed = status == .authorized
        let want = allowed && pausedFor.isEmpty && (Prefs.mode == .always || (Prefs.mode == .auto && inMeeting))
        if want && !active {
            active = true
            temp = 0; shownTemp = 0; smile = 0; tense = 0
            smileTime = 0; totalTime = 0
            lastSampleT = CACurrentMediaTime()
            if !Prefs.breathAlways { lastBreath = CACurrentMediaTime() } // đếm giờ nhắc thở từ đầu cuộc họp
            analyzer.start(device: meetingDevice)
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.4; panel.animator().alphaValue = 1 }
            if calibration != nil { showMessage("Đang làm quen mặt bạn…", seconds: 12) }
        } else if !want && active {
            active = false
            analyzer.stop()
            if breathStart == nil { fadeOutIfIdle() }
        }
        updateStatusIcon()
    }

    // MARK: xử lý nét mặt
    func handle(_ s: Sample?) {
        guard active else { return }
        let now = CACurrentMediaTime()
        let dt = min(0.6, now - lastSampleT)
        lastSampleT = now
        guard let s else { look = .noFace; return } // không thấy mặt: giữ nguyên nhiệt độ

        if var cal = calibration {
            cal.append(s); calibration = cal
            look = .calibrating
            if cal.count >= 32 {
                func med(_ k: KeyPath<Sample, Double>) -> Double { cal.map { $0[keyPath: k] }.sorted()[cal.count / 2] }
                Prefs.baseline = Baseline(width: med(\.width), lift: med(\.lift), brow: med(\.brow), lipH: med(\.lipH))
                calibration = nil
                look = .face
                showMessage("Xong! Đã quen mặt bạn", seconds: 3)
            }
            return
        }
        guard let b = Prefs.baseline else { calibration = []; return }
        if breathStart != nil { return } // đang thở thì không tính "nhiệt độ"

        let k = Prefs.sensitivity
        let smileRaw = max(0, (s.width - b.width) / 0.09) + max(0, (s.lift - b.lift) / 0.035)
        smile = smile * 0.5 + min(1, smileRaw * 0.7 * k) * 0.5
        let tenseRaw = max(max(0, (b.brow - s.brow) / 0.035), max(0, (b.lipH - s.lipH) / 0.06) * 0.7)
        tense = tense * 0.6 + min(1, tenseRaw) * 0.4

        let smiling = smile > 0.5
        totalTime += dt
        if smiling {
            smileTime += dt
            temp = max(0, temp - dt / 2.5) // cười là "mát" lại rất nhanh
        } else {
            let boost = tense > 0.4 ? 1 + 2.5 * tense : 1 // mặt căng thì "nóng" nhanh hơn
            temp = min(1, temp + dt / Prefs.noSmileSec * boost)
        }

        look = .face
        // cười: cong xuống; mặt căng hoặc nghiêm lâu: cong lên dần; còn lại: ngang
        moodTarget = smiling ? 1 : -max(tense > 0.4 ? tense : 0, max(0, min(1, (temp - 0.45) / 0.55)))

        if temp >= 1 && now - lastNudge > Prefs.cooldown { nudge() }
        if smiling && messageUntil > 0 && now - lastNudge < 30 { hideMessage() } // cười rồi thì thu ô lại
    }

    func nudge(_ text: String? = nil) {
        lastNudge = CACurrentMediaTime()
        let lines = ["Mỉm cười nào", "Thả lỏng chân mày nhé", "Cười nhẹ một cái nào", "Thư giãn, mỉm cười"]
        showMessage(text ?? (tense > 0.4 ? "Thả lỏng chân mày nhé" : lines.randomElement()!), seconds: 6)
    }

    // MARK: nhắc thở
    func checkBreath() {
        let m = Prefs.breathMin
        guard m > 0, breathStart == nil, calibration == nil, messageUntil == 0, pausedFor.isEmpty,
              active || Prefs.breathAlways else { return }
        if Prefs.breathOnClock {
            // Theo giờ đồng hồ: mốc là bội số của khoảng nhắc tính từ 0:00 (vd 15 phút → :00 :15 :30 :45).
            // Chỉ nhắc trong 2 phút đầu của mốc; lỡ (đang bận) thì đợi mốc sau.
            let (slot, into) = clockSlot(minutes: m)
            guard into < 120, slot != lastBreathSlot else { return }
            lastBreathSlot = slot
        } else {
            guard CACurrentMediaTime() - lastBreath >= m * 60 else { return }
        }
        startBreathing()
    }

    /// (mã mốc duy nhất trong ngày, số giây đã trôi trong mốc)
    func clockSlot(minutes m: Double, at date: Date = Date()) -> (Int, Int) {
        let cal = Calendar.current
        let c = cal.dateComponents([.hour, .minute, .second], from: date)
        let secs = (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
        let len = max(60, Int(m * 60))
        let day = cal.ordinality(of: .day, in: .era, for: date) ?? 0
        return (day * 10_000 + secs / len, secs % len)
    }

    /// Giờ của lần nhắc thở tiếp theo (để hiện trong menu).
    func nextBreathDate() -> Date? {
        let m = Prefs.breathMin
        guard m > 0 else { return nil }
        if Prefs.breathOnClock {
            let (_, into) = clockSlot(minutes: m)
            return Date().addingTimeInterval(Double(Int(m * 60) - into))
        }
        return Date().addingTimeInterval(max(0, m * 60 - (CACurrentMediaTime() - lastBreath)))
    }

    func startBreathing() {
        guard breathStart == nil, pausedFor.isEmpty else { return } // máy ngủ, màn hình tắt/khoá: không nhắc, không chuông
        ulog("bắt đầu nhắc thở")
        if calibration != nil && active { return }
        // Nhịp đầu bắt đầu sau vài giây "gọi": ô nhảy nhẹ, sáng tím và (tuỳ chọn) kêu một tiếng chuông nhỏ.
        breathStart = CACurrentMediaTime() + Breath.intro
        lastBreath = CACurrentMediaTime()
        if !active || panel.alphaValue < 1 {
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.3; panel.animator().alphaValue = 1 }
        }
        playBell(Prefs.breathBell)
        showMessage("Cùng thở nhé", seconds: nil, sizeFor: "Cùng thở nhé", trackWidth: 40)
    }

    func endBreathing(skipped: Bool = false, quiet: Bool = false) {
        breathStart = nil
        pill.attention(0, color: Breath.color)
        placePanel(width: panel.frame.width)
        temp = min(temp, 0.3) // thở xong thì "mát" lại
        lastBreath = CACurrentMediaTime()
        moodTarget = 1
        if quiet { return }
        showMessage(skipped ? "Để lần sau nhé" : "Tốt lắm", seconds: 2.5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { self.fadeOutIfIdle() }
    }

    func fadeOutIfIdle() {
        guard !active, breathStart == nil else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; panel.animator().alphaValue = 0 },
                                             completionHandler: {
            if !self.active && self.breathStart == nil { self.panel.orderOut(nil); self.temp = 0; self.shownTemp = 0 }
        })
    }

    // MARK: hiệu ứng
    func animate() {
        guard panel.alphaValue > 0 || active || breathStart != nil else { return }
        let now = CACurrentMediaTime()

        if let bs = breathStart {
            let el = now - bs
            if el < 0 { // đang "gọi": nhấp nháy sáng tím và nảy nhẹ hai lần
                let t = Breath.intro + el
                let pulse = 0.5 + 0.5 * cos(2 * .pi * t * 1.2)
                pill.attention(pulse * (1 - 0.5 * t / Breath.intro), color: Breath.color)
                pill.render(temp: 1, color: Breath.color, breathe: pulse)
                pill.setMood(0, alpha: 0.95, widthScale: CGFloat(0.6 + 0.4 * pulse))
                if t > 0.35 && t < 1.55 && NSEvent.pressedMouseButtons == 0 {
                    let hop = abs(sin(.pi * (t - 0.35) / 0.6)) * (t < 0.95 ? 7 : 4)
                    let scr = currentScreen
                    var a = Prefs.anchor(for: screenID(scr), frame: scr.frame) ?? defaultAnchor(scr)
                    if !scr.frame.contains(a) { a = defaultAnchor(scr) }
                    resizing = true
                    panel.setFrameOrigin(NSPoint(x: panel.frame.origin.x, y: a.y - hop))
                    resizing = false
                }
                return
            }
            if el < 0.1 { pill.attention(0, color: Breath.color); placePanel(width: panel.frame.width) }
            let cycles = Prefs.breathCycles
            if el >= Breath.cycle * Double(cycles) { endBreathing(); return }
            let p = el.truncatingRemainder(dividingBy: Breath.cycle)
            let round = Int(el / Breath.cycle) + 1
            let ease = { (x: Double) in 0.5 - 0.5 * cos(.pi * min(1, max(0, x))) }
            let inhaling = p < Breath.inhale
            let level = inhaling ? ease(p / Breath.inhale) : 1 - ease((p - Breath.inhale) / Breath.exhale)
            let suffix = cycles > 1 ? " \(round)" : ""
            pill.message.stringValue = (inhaling ? "Hít vào…" : "Thở ra…") + suffix
            pill.setMood(0, alpha: 0.95, widthScale: CGFloat(0.45 + 0.55 * level)) // nét dài ra khi hít, ngắn lại khi thở
            shownTemp += (0 - shownTemp) * 0.03
            pill.render(temp: 0.1 + 0.9 * level, color: Breath.color, breathe: level)
            return
        }
        shownTemp += (temp - shownTemp) * 0.06 // chuyển màu từ từ
        let breathe = shownTemp > 0.7 ? (0.5 + 0.5 * sin(now * (2 + 3 * shownTemp))) * (shownTemp - 0.7) / 0.3 : 0
        let showT = calibration != nil ? 0.5 + 0.5 * sin(now * 3) : shownTemp
        let color = calibration != nil ? NSColor(white: 0.8, alpha: 1) : Thermo.color(shownTemp)
        pill.render(temp: showT, color: color, breathe: breathe)
        moodShown += (moodTarget - moodShown) * 0.12
        switch look {
        case .face: pill.setMood(moodShown)
        case .noFace: pill.setMood(0, alpha: 0.3)
        case .calibrating: pill.setMood(0, alpha: 0.45 + 0.4 * (0.5 + 0.5 * sin(now * 3)))
        }
        if messageUntil > 0 && now > messageUntil { hideMessage() }
    }

    // MARK: thanh menu
    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon()
    }

    func updateStatusIcon() {
        // Đang theo dõi: nét cười; đang chờ/tắt: nét ngang
        let smileCurve = active
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let p = NSBezierPath()
            p.lineWidth = 2; p.lineCapStyle = .round
            let a: CGFloat = smileCurve ? 4.5 : 0
            p.move(to: NSPoint(x: 3, y: 9 + a * 0.5))
            p.curve(to: NSPoint(x: 15, y: 9 + a * 0.5), controlPoint1: NSPoint(x: 6, y: 9 - a), controlPoint2: NSPoint(x: 12, y: 9 - a))
            NSColor.black.setStroke(); p.stroke()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Smile"
        statusItem?.button?.image = img
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        // 1. Trạng thái
        let status: String
        if AVCaptureDevice.authorizationStatus(for: .video) != .authorized { status = "Chưa có quyền dùng camera" }
        else if active {
            let pct = totalTime > 0 ? Int(smileTime / totalTime * 100) : 0
            status = calibration != nil ? "Đang làm quen mặt bạn…" : "Đang theo dõi · cười \(pct)% thời gian"
        } else if Prefs.mode == .off { status = "Đang tắt" }
        else { status = "Đang chờ camera bật…" }
        m.addItem(label(status))
        if (active || Prefs.breathAlways), let next = nextBreathDate() {
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            m.addItem(label("Lần thở tới: \(f.string(from: next))"))
        }
        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
            m.addItem(item("Mở cài đặt quyền camera…", #selector(openCameraSettings)))
        }
        m.addItem(.separator())
        if breathStart != nil { m.addItem(item("Bỏ qua lần thở này", #selector(skipBreath))) }
        else { m.addItem(item("Thở ngay bây giờ", #selector(breatheNow))) }
        m.addItem(.separator())

        // 2. Cài đặt, gom theo nhóm; tên nhóm cho biết đang chọn gì
        let modes: [(String, String, Mode)] = [("Tự bật khi camera bật (gọi video…)", "theo camera", .auto),
                                                ("Luôn bật", "luôn bật", .always), ("Tắt", "đang tắt", .off)]
        let modeMenu = NSMenu()
        for (title, _, mode) in modes {
            let it = item(title, #selector(setMode(_:))); it.representedObject = mode.rawValue
            it.state = Prefs.mode == mode ? .on : .off; modeMenu.addItem(it)
        }
        let modeShort = modes.first { $0.2 == Prefs.mode }?.1 ?? ""
        m.addItem(group("Bật Smile: \(modeShort)", modeMenu))

        let smileOpts: [(String, Double)] = [("30 giây", 30), ("1 phút", 60), ("2 phút", 120), ("3 phút", 180)]
        let smileMenu = NSMenu()
        smileMenu.addItem(.sectionHeader(title: "Nhắc khi không cười trong"))
        addOptions(smileMenu, smileOpts, current: Prefs.noSmileSec, #selector(setNoSmile(_:)))
        smileMenu.addItem(.separator())
        let sv = SliderMenuView(title: "Độ nhạy nhận nụ cười", left: "Khó tính", right: "Cười mỉm cũng tính",
                                value: Prefs.sensitivityLevel)
        sv.onChange = { Prefs.sensitivityLevel = $0 }
        let sItem = NSMenuItem(); sItem.view = sv
        smileMenu.addItem(sItem)
        smileMenu.addItem(.separator())
        smileMenu.addItem(item("Thử nhắc", #selector(testNudge)))
        smileMenu.addItem(item("Làm quen lại mặt mình", #selector(recalibrate)))
        let smileShort = smileOpts.first { abs($0.1 - Prefs.noSmileSec) < 0.001 }?.0 ?? ""
        m.addItem(group("Nhắc cười: sau \(smileShort)", smileMenu))

        let breathOpts: [(String, Double)] = [("Tắt", 0), ("Mỗi 5 phút", 5), ("Mỗi 10 phút", 10), ("Mỗi 15 phút", 15),
                                              ("Mỗi 20 phút", 20), ("Mỗi 30 phút", 30), ("Mỗi 45 phút", 45), ("Mỗi 60 phút", 60)]
        let breathMenu = NSMenu()
        breathMenu.addItem(.sectionHeader(title: "Bao lâu nhắc một lần"))
        addOptions(breathMenu, breathOpts, current: Prefs.breathMin, #selector(setBreathMin(_:)))
        breathMenu.addItem(check("Đúng mốc giờ đồng hồ (:00, :15, :30…)", Prefs.breathOnClock, #selector(toggleBreathOnClock)))
        breathMenu.addItem(.separator())
        breathMenu.addItem(.sectionHeader(title: "Mỗi lần thở"))
        addOptions(breathMenu, [("1 nhịp (10 giây)", 1), ("3 nhịp (30 giây)", 3), ("5 nhịp (50 giây)", 5)],
                   current: Double(Prefs.breathCycles), #selector(setBreathCycles(_:)))
        breathMenu.addItem(.separator())
        breathMenu.addItem(.sectionHeader(title: "Tiếng chuông (chọn để nghe thử)"))
        for (id, name) in [("none", "Không chuông")] + Bells.all.map({ ($0.id, $0.name) }) {
            let it = check(name, Prefs.breathBell == id, #selector(setBell(_:))); it.representedObject = id
            breathMenu.addItem(it)
        }
        breathMenu.addItem(.separator())
        breathMenu.addItem(check("Nhắc cả khi không dùng camera", Prefs.breathAlways, #selector(toggleBreathAlways)))
        let breathShort = Prefs.breathMin <= 0 ? "tắt"
            : (breathOpts.first { abs($0.1 - Prefs.breathMin) < 0.001 }?.0.lowercased() ?? "")
        m.addItem(group("Nhắc thở: \(breathShort)", breathMenu))

        let pillMenu = NSMenu()
        pillMenu.addItem(check("Đi theo màn hình đang làm việc", Prefs.followScreen, #selector(toggleFollowScreen)))
        pillMenu.addItem(check("Hiện khi chia sẻ màn hình", Prefs.showInShare, #selector(toggleShowInShare)))
        pillMenu.addItem(.separator())
        pillMenu.addItem(item("Đưa về gần camera", #selector(resetPosition)))
        m.addItem(group("Ô nhắc", pillMenu))
        m.addItem(.separator())

        // 3. Ứng dụng
        m.addItem(check("Mở cùng máy", SMAppService.mainApp.status == .enabled, #selector(toggleLogin)))
        let unseen = UserDefaults.standard.string(forKey: "unseenWhatsNew") != nil
        m.addItem(item(unseen ? "Có gì mới ở bản \(Updater.currentVersion)  ●" : "Có gì mới…", #selector(showWhatsNew)))
        if let p = updater.pending {
            m.addItem(item("Cài bản \(p.info.version) ngay", #selector(installNow)))
            if installFailedFor == p.info.build, let e = updater.lastError { m.addItem(label("Không cài được: \(e)")) }
        } else if updater.enabled {
            m.addItem(item(updater.checking ? "Đang kiểm tra cập nhật…" : "Kiểm tra cập nhật (đang dùng \(Updater.currentVersion))",
                           #selector(checkUpdates)))
        } else {
            m.addItem(label("Phiên bản \(Updater.currentVersion)"))
        }
        m.addItem(.separator())
        m.addItem(item("Thoát Smile", #selector(quit)))
    }

    func label(_ t: String) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.isEnabled = false; return i
    }
    func check(_ t: String, _ on: Bool, _ a: Selector) -> NSMenuItem {
        let i = item(t, a); i.state = on ? .on : .off; return i
    }
    func group(_ t: String, _ sub: NSMenu) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); i.submenu = sub; return i
    }
    func addOptions(_ menu: NSMenu, _ opts: [(String, Double)], current: Double, _ a: Selector) {
        for (t, v) in opts {
            let i = item(t, a); i.representedObject = v; i.state = abs(v - current) < 0.001 ? .on : .off
            menu.addItem(i)
        }
    }

    @objc func checkUpdates() { updater.check(manual: true) }

    /// Cửa sổ "Có gì mới": lịch sử thay đổi của từng bản (đọc CHANGELOG.md đi kèm trong app).
    @objc func showWhatsNew() {
        UserDefaults.standard.removeObject(forKey: "unseenWhatsNew")
        let raw = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let body = NSMutableAttributedString()
        let normal: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
        let head: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.labelColor]
        let current: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .bold), .foregroundColor: NSColor.controlAccentColor]
        for line in raw.components(separatedBy: "\n") {
            if line.hasPrefix("# ") || line.hasPrefix("<!--") || line.hasPrefix("Mỗi bản") { continue }
            if line.hasPrefix("## ") {
                let t = String(line.dropFirst(3))
                let isCurrent = t.hasPrefix(Updater.currentVersion + " ")
                if body.length > 0 { body.append(NSAttributedString(string: "\n", attributes: normal)) }
                body.append(NSAttributedString(string: "Bản " + t + (isCurrent ? "  (đang dùng)" : "") + "\n",
                                               attributes: isCurrent ? current : head))
            } else if line.hasPrefix("- ") {
                body.append(NSAttributedString(string: "•  " + line.dropFirst(2) + "\n", attributes: normal))
            }
        }
        if body.length == 0 { body.append(NSAttributedString(string: "Chưa có ghi chú thay đổi.", attributes: normal)) }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 260))
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        let tv = NSTextView(frame: scroll.bounds)
        tv.isEditable = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 2, height: 4)
        tv.autoresizingMask = [.width]
        tv.textStorage?.setAttributedString(body)
        scroll.documentView = tv
        let a = NSAlert()
        a.messageText = "Smile có gì mới"
        a.informativeText = "Bạn đang dùng bản \(Updater.currentVersion). Ứng dụng tự cập nhật, không cần cài lại."
        a.accessoryView = scroll
        a.addButton(withTitle: "Đóng")
        if updater.enabled { a.addButton(withTitle: "Xem trên GitHub") }
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertSecondButtonReturn, let feed = updater.feedURL,
           let r = feed.absoluteString.range(of: "/releases/") {
            NSWorkspace.shared.open(URL(string: String(feed.absoluteString[..<r.lowerBound]) + "/releases")!)
        }
    }
    @objc func installNow() {
        if !updater.install(), let b = updater.pending?.info.build { installFailedFor = b }
    }

    func item(_ t: String, _ a: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self; return i
    }
    @objc func setMode(_ s: NSMenuItem) { Prefs.mode = Mode(rawValue: s.representedObject as! String)!; refresh() }
    @objc func setNoSmile(_ s: NSMenuItem) { Prefs.noSmileSec = s.representedObject as! Double }
    @objc func setBreathMin(_ s: NSMenuItem) {
        Prefs.breathMin = s.representedObject as! Double
        lastBreath = CACurrentMediaTime() // tính lại từ bây giờ
    }
    @objc func setBreathCycles(_ s: NSMenuItem) { Prefs.breathCycles = Int(s.representedObject as! Double) }
    @objc func toggleBreathAlways() { Prefs.breathAlways.toggle(); lastBreath = CACurrentMediaTime() }
    @objc func breatheNow() { startBreathing() }
    @objc func setBell(_ s: NSMenuItem) {
        let id = s.representedObject as! String
        Prefs.breathBell = id
        playBell(id) // nghe thử ngay
    }
    @objc func toggleBreathOnClock() {
        Prefs.breathOnClock.toggle()
        lastBreath = CACurrentMediaTime()
        lastBreathSlot = clockSlot(minutes: max(1, Prefs.breathMin)).0 // không nhắc ngay ở mốc hiện tại
    }
    @objc func skipBreath() { if breathStart != nil { endBreathing(skipped: true) } }
    @objc func recalibrate() {
        calibration = []
        if active { showMessage("Giữ nét mặt tự nhiên như mọi ngày…", seconds: 12) }
    }
    @objc func testNudge() {
        if !active { panel.orderFrontRegardless(); panel.alphaValue = 1 }
        temp = 1
        nudge("Mỉm cười nào")
        if !active {
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
                if !self.active { self.temp = 0; self.panel.alphaValue = 0; self.panel.orderOut(nil) }
            }
        }
    }
    @objc func resetPosition() {
        Prefs.setAnchor(nil, for: screenID(currentScreen))
        placePanel(width: pill.expanded ? panel.frame.width : compact.width)
    }
    @objc func toggleShowInShare() {
        Prefs.showInShare.toggle()
        panel.sharingType = Prefs.showInShare ? .readOnly : .none
        if Prefs.showInShare { flash("Người xem chia sẻ màn hình sẽ thấy ô này") }
    }
    @objc func toggleFollowScreen() {
        Prefs.followScreen.toggle()
        followActiveScreen()
    }
    @objc func toggleLogin() {
        let svc = SMAppService.mainApp
        do { if svc.status == .enabled { try svc.unregister() } else { try svc.register() } }
        catch {
            let a = NSAlert(); a.messageText = "Không bật được \"Mở cùng máy\""
            a.informativeText = "Hãy chép Smile vào thư mục Applications rồi thử lại.\n\n\(error.localizedDescription)"
            a.runModal()
        }
    }
    @objc func openCameraSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
    }
    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
