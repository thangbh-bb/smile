// Vẽ icon "Thở và Cười" 1024×1024: nền chuyển màu dịu (tím thở → xanh trời → bạc hà),
// các vòng sóng thở lan ra, ở giữa là gương mặt mắt cười híp.
// Chạy: swift make-icon.swift <đường-dẫn-png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// Thân icon theo lưới macOS: 824×824, bo góc ~185, có bóng đổ nhẹ.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.28))
ctx.addPath(shape); ctx.setFillColor(rgb(0x7FA8F0)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(shape); ctx.clip()
// Nền chuyển màu (trục y của CoreGraphics hướng lên)
let bg = CGGradient(colorsSpace: cs, colors: [rgb(0x46D1A2), rgb(0x52B9EE), rgb(0x8E98F8)] as CFArray,
                    locations: [0, 0.5, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 300, y: 100), end: CGPoint(x: 724, y: 924),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
// Ánh sáng mềm phía trên
let glow = CGGradient(colorsSpace: cs, colors: [rgb(0xFFFFFF, 0.35), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 400, y: 820), startRadius: 0,
                       endCenter: CGPoint(x: 400, y: 820), endRadius: 520, options: [])

// Vòng sóng thở
let c = CGPoint(x: 512, y: 500)
for (r, a, w) in [(372.0, 0.10, 26.0), (318.0, 0.17, 22.0), (268.0, 0.26, 18.0)] {
    ctx.setStrokeColor(rgb(0xFFFFFF, a)); ctx.setLineWidth(w)
    ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
}

// Đĩa mặt trắng
let R: CGFloat = 212
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 36, color: rgb(0x23306A, 0.30))
ctx.setFillColor(rgb(0xFFFDF8))
ctx.fillEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2))
ctx.restoreGState()

// Má hồng
ctx.setFillColor(rgb(0xFF8FA3, 0.45))
for dx in [-118.0, 118.0] {
    ctx.fillEllipse(in: CGRect(x: c.x + dx - 34, y: c.y - 46, width: 68, height: 40))
}

// Mắt cười híp (hình vòng cung úp) và miệng cười
let ink = rgb(0x2B3A67)
ctx.setStrokeColor(ink); ctx.setLineCap(.round); ctx.setLineWidth(24)
for dx in [-78.0, 78.0] {
    ctx.addArc(center: CGPoint(x: c.x + dx, y: c.y + 30), radius: 36,
               startAngle: .pi * 0.15, endAngle: .pi * 0.85, clockwise: false)
    ctx.strokePath()
}
ctx.setLineWidth(26)
ctx.addArc(center: CGPoint(x: c.x, y: c.y - 6), radius: 96,
           startAngle: .pi * 1.22, endAngle: .pi * 1.78, clockwise: false)
ctx.strokePath()

// Làn gió nhỏ ở góc trên phải: gợi "thở"
ctx.setStrokeColor(rgb(0xFFFFFF, 0.9)); ctx.setLineWidth(20)
let wind = CGMutablePath()
for (x, y, w) in [(640.0, 812.0, 170.0), (684.0, 762.0, 120.0)] {
    wind.move(to: CGPoint(x: x, y: y))
    wind.addCurve(to: CGPoint(x: x + w, y: y), control1: CGPoint(x: x + w * 0.33, y: y + 26),
                  control2: CGPoint(x: x + w * 0.66, y: y - 26))
}
ctx.addPath(wind); ctx.strokePath()
ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Đã vẽ: \(out)")
