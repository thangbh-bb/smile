// Dựng video demo "Smile" (1920×1080, 30fps, 80 giây) bằng hoạt hình vẽ tay.
// Chạy:  swift make-video.swift <file.mp4>
// Xem thử vài khung: swift make-video.swift --stills <thư-mục> 3 8 18 ...
import AppKit
import AVFoundation

let W = 1920, H = 1080, FPS = 30
let DURATION = 80.0
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let iconImage = NSImage(contentsOf: here.appendingPathComponent("../icon/icon-1024.png"))!

// MARK: - tiện ích

func clamp(_ x: Double, _ a: Double = 0, _ b: Double = 1) -> Double { min(b, max(a, x)) }
func ease(_ x: Double) -> Double { let x = clamp(x); return 0.5 - 0.5 * cos(.pi * x) }
func easeOut(_ x: Double) -> Double { let x = clamp(x); return 1 - pow(1 - x, 3) }
func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
/// 0→1 trong [a, b]
func prog(_ t: Double, _ a: Double, _ b: Double) -> Double { clamp((t - a) / (b - a)) }
func hex(_ h: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((h >> 16) & 0xff) / 255, green: CGFloat((h >> 8) & 0xff) / 255,
            blue: CGFloat(h & 0xff) / 255, alpha: a)
}

// Bảng màu "nhiệt độ" giống hệt trong app
let stops: [(Double, (Double, Double, Double))] = [
    (0.00, (0.24, 0.71, 0.92)), (0.30, (0.30, 0.83, 0.63)), (0.55, (0.97, 0.79, 0.28)),
    (0.78, (0.95, 0.55, 0.22)), (1.00, (0.91, 0.29, 0.31)),
]
func thermo(_ t: Double) -> NSColor {
    let t = clamp(t)
    for i in 1..<stops.count where t <= stops[i].0 {
        let (t0, a) = stops[i - 1], (t1, b) = stops[i]; let k = (t - t0) / (t1 - t0)
        return NSColor(srgbRed: a.0 + (b.0 - a.0) * k, green: a.1 + (b.1 - a.1) * k, blue: a.2 + (b.2 - a.2) * k, alpha: 1)
    }
    return hex(0xE84A4F)
}
let lavender = NSColor(srgbRed: 0.56, green: 0.62, blue: 0.98, alpha: 1)

var ctx: CGContext!

func font(_ size: CGFloat, _ w: NSFont.Weight) -> NSFont { NSFont.systemFont(ofSize: size, weight: w) }

@discardableResult
func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, color: NSColor = .white,
          x: CGFloat, y: CGFloat, align: NSTextAlignment = .center, width: CGFloat = 1700) -> CGFloat {
    let para = NSMutableParagraphStyle(); para.alignment = align; para.lineSpacing = size * 0.18
    let str = NSAttributedString(string: s, attributes: [.font: font(size, weight), .foregroundColor: color, .paragraphStyle: para])
    let r = str.boundingRect(with: NSSize(width: width, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading])
    let ox = align == .center ? x - width / 2 : x
    str.draw(with: NSRect(x: ox, y: y, width: width, height: ceil(r.height) + 4), options: [.usesLineFragmentOrigin, .usesFontLeading])
    return ceil(r.height)
}
func textWidth(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
    NSAttributedString(string: s, attributes: [.font: font(size, weight)]).size().width
}

func roundRect(_ r: CGRect, _ rad: CGFloat, fill: NSColor, stroke: NSColor? = nil, lw: CGFloat = 2) {
    let p = CGPath(roundedRect: r, cornerWidth: min(rad, r.height / 2), cornerHeight: min(rad, r.height / 2), transform: nil)
    ctx.addPath(p); ctx.setFillColor(fill.cgColor); ctx.fillPath()
    if let stroke { ctx.addPath(p); ctx.setStrokeColor(stroke.cgColor); ctx.setLineWidth(lw); ctx.strokePath() }
}
func circle(_ c: CGPoint, _ r: CGFloat, fill: NSColor) {
    ctx.setFillColor(fill.cgColor); ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
}
func withAlpha(_ a: Double, _ body: () -> Void) {
    guard a > 0.001 else { return }
    ctx.saveGState(); ctx.setAlpha(CGFloat(a)); ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    body()
    ctx.endTransparencyLayer(); ctx.restoreGState()
}

// MARK: - các thành phần

func background(_ t: Double) {
    let g = CGGradient(colorsSpace: cs, colors: [hex(0x121829).cgColor, hex(0x1E2646).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: W, y: H), options: [])
    // các đốm sáng trôi chậm
    let blobs: [(NSColor, Double, Double, Double)] = [(hex(0x52B9EE), 0.2, 0.3, 0.0), (hex(0x46D1A2), 0.8, 0.75, 2.0), (hex(0x8E98F8), 0.75, 0.2, 4.0)]
    for (c, bx, by, ph) in blobs {
        let p = CGPoint(x: (bx + 0.05 * sin(t * 0.25 + ph)) * Double(W), y: (by + 0.05 * cos(t * 0.2 + ph)) * Double(H))
        let rg = CGGradient(colorsSpace: cs, colors: [c.withAlphaComponent(0.22).cgColor, c.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(rg, startCenter: p, startRadius: 0, endCenter: p, endRadius: 620, options: [])
    }
}

func icon(center c: CGPoint, size s: CGFloat) {
    iconImage.draw(in: NSRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s), from: .zero,
                   operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

/// Ô nhắc giống trong app, phóng to `s` lần.
func pill(center c: CGPoint, scale s: CGFloat, mood: Double, moodAlpha: CGFloat = 0.92, moodWidth: CGFloat = 1, level: Double, color: NSColor,
          message: String = "", expand: Double = 0, trackW: CGFloat = 22, breathe: Double = 0) {
    let h = 24 * s
    let compactW = 74 * s
    let msgW = textWidth(message, 12 * s, .semibold)
    let fullW = 30 * s + msgW + (trackW + 18) * s
    let w = compactW + (fullW - compactW) * CGFloat(ease(expand))
    let r = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 24, color: NSColor.black.withAlphaComponent(0.5).cgColor)
    roundRect(r, h / 2, fill: NSColor(white: 0.1, alpha: 0.92))
    ctx.restoreGState()
    roundRect(r, h / 2, fill: .clear, stroke: color.withAlphaComponent(0.2 + 0.6 * breathe), lw: 1.5 * s / 2)
    // nét biểu cảm: cong xuống (‿) = cười, ngang = bình thường, cong lên (⌒) = nghiêm/căng
    let mx = r.minX + 16 * s, mw = 14 * s * moodWidth
    let a = CGFloat(clamp(mood, -1, 1)) * 4.2 * s
    ctx.setStrokeColor(NSColor(white: 1, alpha: moodAlpha).cgColor)
    ctx.setLineWidth(2 * s); ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: mx - mw / 2, y: c.y - a * 0.5))
    ctx.addQuadCurve(to: CGPoint(x: mx + mw / 2, y: c.y - a * 0.5), control: CGPoint(x: mx, y: c.y + a * 1.5))
    ctx.strokePath()
    let track: CGRect
    if expand > 0.02 {
        let th = 5 * s
        track = CGRect(x: r.maxX - (trackW + 8) * s, y: c.y - th / 2, width: trackW * s, height: th)
        ctx.saveGState()
        ctx.clip(to: CGRect(x: r.minX, y: r.minY, width: max(0, track.minX - 4 * s - r.minX), height: r.height))
        withAlpha(ease(expand)) {
            text(message, 12 * s, .semibold, x: r.minX + 30 * s, y: c.y - 8 * s, align: .left, width: msgW + 20)
        }
        ctx.restoreGState()
    } else {
        let th = 6 * s
        track = CGRect(x: r.minX + 30 * s, y: c.y - th / 2, width: r.maxX - 9 * s - (r.minX + 30 * s), height: th)
    }
    roundRect(track, track.height / 2, fill: NSColor(white: 1, alpha: 0.14))
    let fw = max(track.height, track.width * CGFloat(clamp(level, 0.08, 1)))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: (3 + 6 * CGFloat(breathe)) * s, color: color.cgColor)
    roundRect(CGRect(x: track.minX, y: track.minY, width: fw, height: track.height), track.height / 2, fill: color)
    ctx.restoreGState()
}

/// Cửa sổ gọi video minh hoạ: 4 ô video, ô "Bạn" có gương mặt đổi nét.
func meeting(rect r: CGRect, smile: Double, tense: Double) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 20), blur: 50, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    roundRect(r, 22, fill: hex(0x1B1F27))
    ctx.restoreGState()
    for (i, c) in [hex(0xFF5F57), hex(0xFEBC2E), hex(0x28C840)].enumerated() {
        circle(CGPoint(x: r.minX + 26 + CGFloat(i) * 24, y: r.minY + 22), 7, fill: c)
    }
    text("Cuộc gọi video", 17, .medium, color: NSColor(white: 1, alpha: 0.55), x: r.midX, y: r.minY + 11, width: 600)
    let pad: CGFloat = 14, top: CGFloat = 46
    let tw = (r.width - pad * 3) / 2, th = (r.height - top - pad * 2) / 2
    let people: [(String, UInt32)] = [("Bạn", 0), ("Minh", 0x5B8DEF), ("Lan", 0xE58BB5), ("Huy", 0x5FC3A0)]
    for (i, p) in people.enumerated() {
        let tile = CGRect(x: r.minX + pad + CGFloat(i % 2) * (tw + pad), y: r.minY + top + CGFloat(i / 2) * (th + pad), width: tw, height: th)
        roundRect(tile, 14, fill: hex(0x2A2F3A))
        let c = CGPoint(x: tile.midX, y: tile.midY - 6)
        if i == 0 { face(center: c, r: th * 0.3, smile: smile, tense: tense) }
        else {
            circle(c, th * 0.24, fill: hex(p.1))
            text(String(p.0.prefix(1)), th * 0.22, .semibold, x: c.x, y: c.y - th * 0.15, width: 200)
        }
        roundRect(CGRect(x: tile.minX + 12, y: tile.maxY - 40, width: textWidth(p.0, 17, .medium) + 22, height: 28), 8,
                  fill: NSColor(white: 0, alpha: 0.45))
        text(p.0, 17, .medium, x: tile.minX + 23, y: tile.maxY - 37, align: .left, width: 200)
    }
}

/// Gương mặt minh hoạ. smile: -0.3 (mếu nhẹ) … 1 (cười tươi), tense: 0 … 1 (nhíu mày).
func face(center c: CGPoint, r: CGFloat, smile: Double, tense: Double) {
    let hair = hex(0x3A2A22)
    circle(CGPoint(x: c.x, y: c.y - r * 0.12), r * 1.06, fill: hair)
    circle(c, r, fill: hex(0xF3CBA5))
    // tóc mái
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)); ctx.clip()
    ctx.setFillColor(hair.cgColor)
    ctx.fillEllipse(in: CGRect(x: c.x - r * 1.2, y: c.y - r * 1.55, width: r * 2.4, height: r * 1.05))
    ctx.restoreGState()
    let ink = hex(0x2B2B33).cgColor
    ctx.setStrokeColor(ink); ctx.setLineCap(.round)
    let sm = CGFloat(smile), tn = CGFloat(tense)
    // mắt: cười tươi thì híp thành vòng cung
    for dx in [-0.36, 0.36] {
        let e = CGPoint(x: c.x + CGFloat(dx) * r, y: c.y - r * 0.08)
        if sm > 0.6 {
            ctx.setLineWidth(r * 0.07)
            ctx.move(to: CGPoint(x: e.x - r * 0.12, y: e.y + r * 0.03))
            ctx.addQuadCurve(to: CGPoint(x: e.x + r * 0.12, y: e.y + r * 0.03), control: CGPoint(x: e.x, y: e.y - r * 0.12))
            ctx.strokePath()
        } else { circle(e, r * 0.075, fill: hex(0x2B2B33)) }
        // chân mày: căng thì chụm xuống phía giữa
        let inner = CGFloat(dx < 0 ? 1 : -1)
        ctx.setLineWidth(r * 0.065)
        ctx.move(to: CGPoint(x: e.x - inner * r * 0.16, y: e.y - r * 0.24))
        ctx.addLine(to: CGPoint(x: e.x + inner * r * 0.14, y: e.y - r * 0.24 + tn * r * 0.12 - sm * r * 0.03))
        ctx.strokePath()
    }
    // má hồng khi cười
    if sm > 0 {
        for dx in [-0.55, 0.55] {
            circle(CGPoint(x: c.x + CGFloat(dx) * r, y: c.y + r * 0.2), r * 0.13, fill: hex(0xFF8FA3, 0.5 * sm))
        }
    }
    // miệng
    let mw = r * (0.28 + 0.12 * max(0, sm) - 0.06 * tn)
    let my = c.y + r * 0.45
    ctx.setLineWidth(r * 0.075)
    ctx.move(to: CGPoint(x: c.x - mw, y: my))
    ctx.addQuadCurve(to: CGPoint(x: c.x + mw, y: my), control: CGPoint(x: c.x, y: my + r * 0.36 * sm))
    ctx.strokePath()
}

func sceneLabel(_ s: String, y: CGFloat = 70) {
    let w = textWidth(s, 22, .bold) + 40
    roundRect(CGRect(x: CGFloat(W) / 2 - w / 2, y: y, width: w, height: 42), 21, fill: NSColor(white: 1, alpha: 0.1))
    text(s, 22, .bold, color: hex(0xBFD9FF), x: CGFloat(W) / 2, y: y + 7, width: w)
}
func caption(_ s: String, y: CGFloat = 930, size: CGFloat = 40) {
    text(s, size, .semibold, x: CGFloat(W) / 2, y: y, width: 1600)
}

// MARK: - các cảnh

struct Scene { let start, end: Double; let draw: (Double) -> Void }

let fade = 0.5

let scenes: [Scene] = [
    // 1. Mở đầu
    Scene(start: 0, end: 6) { t in
        let k = easeOut(prog(t, 0.2, 1.4))
        withAlpha(k) { icon(center: CGPoint(x: 960, y: 420 - 20 * k), size: 300 + 40 * CGFloat(k)) }
        withAlpha(ease(prog(t, 1.0, 1.8))) { text("Smile", 110, .bold, x: 960, y: 630) }
        withAlpha(ease(prog(t, 1.6, 2.4))) {
            text("Trợ lý nhỏ nhắc bạn mỉm cười và hít thở, để mỗi ngày sống vui hơn", 36, .regular,
                 color: NSColor(white: 1, alpha: 0.75), x: 960, y: 765)
        }
    },
    // 2. Vấn đề
    Scene(start: 6, end: 12) { t in
        withAlpha(ease(prog(t, 0, 0.8))) {
            meeting(rect: CGRect(x: 460, y: 160, width: 1000, height: 600), smile: -0.2, tense: lerp(0.2, 0.8, ease(prog(t, 0.5, 3))))
        }
        withAlpha(ease(prog(t, 0.6, 1.3))) { caption("Cả ngày bận rộn bên máy tính, gương mặt căng lúc nào không hay…", y: 820) }
        withAlpha(ease(prog(t, 2.6, 3.3))) {
            text("…và niềm vui mỗi ngày cũng vơi đi lúc nào không biết.", 36, color: NSColor(white: 1, alpha: 0.7), x: 960, y: 890)
        }
    },
    // 3. Nhắc mỉm cười
    Scene(start: 12, end: 29) { t in
        sceneLabel("TÍNH NĂNG 1 · NHẮC MỈM CƯỜI")
        let heat = ease(prog(t, 0.8, 9))
        let relief = ease(prog(t, 13.6, 14.4))
        let cool = ease(prog(t, 14, 16.5))
        let temp = heat * (1 - cool)
        let smile = lerp(lerp(0, -0.22, heat), 1, relief)
        let tense = lerp(heat * 0.85, 0, relief)
        meeting(rect: CGRect(x: 510, y: 250, width: 900, height: 540), smile: smile, tense: tense)
        let expand = ease(prog(t, 9.2, 9.7)) * (1 - ease(prog(t, 16.3, 16.8)))
        let mood = lerp(-clamp(heat * 1.15), 1, relief)
        let breathe = temp > 0.7 ? (0.5 + 0.5 * sin(t * 6)) * (temp - 0.7) / 0.3 : 0
        pill(center: CGPoint(x: 960, y: 180), scale: 3, mood: mood, level: max(temp, 0.08), color: thermo(temp),
             message: "Mỉm cười nào", expand: expand, breathe: breathe)
        withAlpha(ease(prog(t, 0.5, 1)) * (1 - ease(prog(t, 8.8, 9.2)))) {
            caption("Vạch màu “nóng” dần lên khi bạn nghiêm mặt quá lâu", y: 840)
            text("xanh → vàng → cam → đỏ", 30, color: NSColor(white: 1, alpha: 0.65), x: 960, y: 905)
        }
        withAlpha(ease(prog(t, 9.3, 9.8)) * (1 - ease(prog(t, 13.4, 13.8)))) {
            caption("Đến lúc “nóng”, ô nhắc khéo léo dãn ra nhắc bạn", y: 840)
        }
        withAlpha(ease(prog(t, 13.9, 14.4))) {
            caption("Cười một cái, vạch mát lại ngay 😊", y: 840)
        }
    },
    // 4. Nhắc thở
    Scene(start: 29, end: 40) { t in
        sceneLabel("TÍNH NĂNG 2 · NHẮC HÍT THỞ")
        let bt = max(0, t - 0.8)
        let p = bt.truncatingRemainder(dividingBy: 10)
        let inhaling = p < 4
        let level = bt <= 0 ? 0 : (inhaling ? ease(p / 4) : 1 - ease((p - 4) / 6))
        let word = inhaling ? "Hít vào…" : "Thở ra…"
        pill(center: CGPoint(x: 960, y: 180), scale: 3, mood: 0, moodAlpha: 0.95, moodWidth: CGFloat(0.45 + 0.55 * level),
             level: 0.1 + 0.9 * level, color: lavender,
             message: word, expand: ease(prog(t, 0.2, 0.7)), trackW: 40, breathe: level)
        let c = CGPoint(x: 960, y: 520)
        let R = 120 + 110 * CGFloat(level)
        for k in 0..<3 {
            circle(c, R + CGFloat(k) * 46, fill: lavender.withAlphaComponent(0.10 - CGFloat(k) * 0.03))
        }
        let rg = CGGradient(colorsSpace: cs, colors: [hex(0xB9C1FF).cgColor, lavender.cgColor] as CFArray, locations: [0, 1])!
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)); ctx.clip()
        ctx.drawRadialGradient(rg, startCenter: CGPoint(x: c.x - R * 0.3, y: c.y - R * 0.3), startRadius: 0, endCenter: c, endRadius: R, options: [.drawsAfterEndLocation])
        ctx.restoreGState()
        text(word, 44, .semibold, color: hex(0x1E2646), x: c.x, y: c.y - 30, width: 400)
        withAlpha(ease(prog(t, 0.5, 1))) {
            caption("Định kỳ, ô nhắc hướng dẫn bạn hít vào 4 giây, thở ra 6 giây", y: 860)
            text("Tự chọn: mỗi 5 – 60 phút, hoặc đúng giờ đồng hồ (:00, :15, :30…)", 30, color: NSColor(white: 1, alpha: 0.65), x: 960, y: 925)
        }
    },
    // 5. Tự động, nhỏ gọn, riêng tư
    Scene(start: 40, end: 49) { t in
        text("Nhỏ gọn · Tự động · Riêng tư", 60, .bold, x: 960, y: 150)
        let cards: [(String, String, String)] = [
            ("🎥", "Tự động", "Tự bật khi bạn gọi video, hoặc ở bên bạn cả ngày"),
            ("🤫", "Kín đáo", "Ô nhắc nhỏ xíu cạnh camera, chỉ mình bạn thấy"),
            ("🔒", "Riêng tư", "Xử lý ngay trên máy. Không lưu, không gửi hình đi đâu"),
        ]
        for (i, cd) in cards.enumerated() {
            let at = [0.4, 2.0, 3.6][i]
            let a = easeOut(prog(t, at, at + 0.8))
            withAlpha(a) {
                let r = CGRect(x: 180 + CGFloat(i) * 540, y: 330 + 40 * CGFloat(1 - a), width: 480, height: 440)
                roundRect(r, 32, fill: NSColor(white: 1, alpha: 0.07), stroke: NSColor(white: 1, alpha: 0.12))
                text(cd.0, 96, x: r.midX, y: r.minY + 50, width: 300)
                text(cd.1, 40, .bold, x: r.midX, y: r.minY + 190, width: 420)
                text(cd.2, 30, color: NSColor(white: 1, alpha: 0.75), x: r.midX, y: r.minY + 260, width: 400)
            }
        }
    },
    // 6. Lợi ích
    Scene(start: 49, end: 56) { t in
        text("Sống vui hơn mỗi ngày", 60, .bold, x: 960, y: 200)
        let items: [(String, String)] = [
            ("😊", "Nụ cười thành thói quen, ai gặp bạn cũng thấy dễ chịu"),
            ("🍃", "Hít thở sâu, bớt căng thẳng, lòng nhẹ nhõm hơn"),
            ("🌱", "Mỗi ngày vui thêm một chút, không cần cố nhớ"),
        ]
        for (i, it) in items.enumerated() {
            let at = [0.4, 1.6, 2.8][i]
            let a = easeOut(prog(t, at, at + 0.8))
            withAlpha(a) {
                let y = 360 + CGFloat(i) * 160
                let x = 420 - 40 * CGFloat(1 - a)
                text(it.0, 72, x: x, y: y - 10, align: .left, width: 120)
                text(it.1, 42, .medium, x: x + 130, y: y + 10, align: .left, width: 1200)
            }
        }
    },
    // 7. Hướng dẫn nhanh
    Scene(start: 56, end: 72) { t in
        text("Bắt đầu trong 1 phút", 60, .bold, x: 960, y: 120)
        let steps = [
            "Mở file Smile.dmg, kéo “Smile” vào thư mục Applications",
            "Lần đầu mở: Cài đặt hệ thống → Quyền riêng tư & Bảo mật → bấm “Vẫn mở”",
            "Khi được hỏi, bấm “Cho phép” để ứng dụng dùng camera",
            "Ô nhắc tự hiện khi camera bật, hoặc chọn “Luôn bật” để có nó cả ngày",
        ]
        let subs = [3: "Tuỳ chỉnh ở biểu tượng nét cong trên thanh menu"]
        for (i, s) in steps.enumerated() {
            let at = [0.5, 3.5, 6.5, 9.5][i]
            let a = easeOut(prog(t, at, at + 0.8))
            withAlpha(a) {
                let y = 290 + CGFloat(i) * 165
                let x: CGFloat = 260 + 30 * CGFloat(1 - a)
                circle(CGPoint(x: x + 40, y: y + 40), 40, fill: thermo(0.1 + Double(i) * 0.15))
                text("\(i + 1)", 40, .bold, color: hex(0x121829), x: x + 40, y: y + 15, width: 80)
                text(s, 36, .medium, x: x + 120, y: y + (subs[i] == nil ? 15 : -2), align: .left, width: 1320)
                if let sub = subs[i] { text(sub, 28, color: NSColor(white: 1, alpha: 0.65), x: x + 120, y: y + 50, align: .left, width: 1320) }
            }
        }
    },
    // 8. Kết
    Scene(start: 72, end: DURATION) { t in
        let k = easeOut(prog(t, 0.2, 1.2))
        withAlpha(k) { icon(center: CGPoint(x: 960, y: 400), size: 280) }
        withAlpha(ease(prog(t, 0.8, 1.6))) { text("Thở sâu. Mỉm cười. Sống vui hơn.", 64, .bold, x: 960, y: 600) }
        withAlpha(ease(prog(t, 1.5, 2.3))) {
            text("Smile · dành cho macOS 14 trở lên", 32, color: NSColor(white: 1, alpha: 0.65), x: 960, y: 710)
        }
    },
]

func render(_ t: Double) {
    background(t)
    for s in scenes where t >= s.start && t < s.end + 0.0001 {
        let lt = t - s.start
        let a = min(ease(lt / fade), s.end >= DURATION ? 1 : ease((s.end - t) / fade))
        withAlpha(a) { s.draw(lt) }
    }
}

func makeContext(data: UnsafeMutableRawPointer?, bytesPerRow: Int) -> CGContext {
    let c = CGContext(data: data, width: W, height: H, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    c.translateBy(x: 0, y: CGFloat(H)); c.scaleBy(x: 1, y: -1) // gốc toạ độ ở góc trên trái
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    return c
}

// MARK: - xuất

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--cues" {
    print("duration \(DURATION)")
    exit(0)
}
if args.first == "--stills" {
    let dir = URL(fileURLWithPath: args[1])
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for ts in args.dropFirst(2) {
        let t = Double(ts)!
        ctx = makeContext(data: nil, bytesPerRow: 0)
        render(t)
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("t\(ts).png"))
    }
    print("Đã xuất ảnh thử vào \(dir.path)")
    exit(0)
}

let outURL = URL(fileURLWithPath: args.first ?? "demo.mp4")
try? FileManager.default.removeItem(at: outURL)
let writer = try! AVAssetWriter(outputURL: outURL, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
])
input.expectsMediaDataInRealTime = false
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H,
])
writer.add(input)
writer.startWriting()
writer.startSession(atSourceTime: .zero)
let total = Int(DURATION * Double(FPS))
for f in 0..<total {
    while !input.isReadyForMoreMediaData { usleep(2000) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    let buf = pb!
    CVPixelBufferLockBaseAddress(buf, [])
    ctx = makeContext(data: CVPixelBufferGetBaseAddress(buf), bytesPerRow: CVPixelBufferGetBytesPerRow(buf))
    render(Double(f) / Double(FPS))
    ctx.flush()
    CVPixelBufferUnlockBaseAddress(buf, [])
    adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(FPS)))
    if f % (FPS * 10) == 0 { print("… \(f / FPS)s / \(Int(DURATION))s") }
}
input.markAsFinished()
let sem = DispatchSemaphore(value: 0)
writer.finishWriting { sem.signal() }
sem.wait()
print(writer.status == .completed ? "Đã xuất video: \(outURL.path)" : "Lỗi: \(String(describing: writer.error))")
