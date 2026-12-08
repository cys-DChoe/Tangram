// 앱 아이콘: 둥근 사각형 안에 탱그램 조각처럼 나뉜 창 4칸. resources/AppIcon.icns 생성 (tools/make_icon.sh)
import AppKit

func draw(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.09
    let body = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let r = body.width * 0.225
    // 그림자 + 배경
    let sh = NSShadow(); sh.shadowBlurRadius = s * 0.03; sh.shadowOffset = .init(width: 0, height: -s * 0.012)
    sh.shadowColor = NSColor.black.withAlphaComponent(0.35); sh.set()
    let bg = NSBezierPath(roundedRect: body, xRadius: r, yRadius: r)
    NSGradient(colors: [NSColor(calibratedRed: 0.13, green: 0.15, blue: 0.22, alpha: 1),
                        NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.11, alpha: 1)])!.draw(in: bg, angle: -90)
    NSShadow().set()

    // 칸: 왼쪽 반 + 오른쪽 위/아래 1/4
    let pad = body.width * 0.13, gap = body.width * 0.035
    let a = body.insetBy(dx: pad, dy: pad)
    let lw = (a.width - gap) / 2, hh = (a.height - gap) / 2
    let tiles: [(NSRect, NSColor, NSColor)] = [
        (NSRect(x: a.minX, y: a.minY, width: lw, height: a.height),
         NSColor(calibratedRed: 0.27, green: 0.56, blue: 1.0, alpha: 1), NSColor(calibratedRed: 0.17, green: 0.38, blue: 0.95, alpha: 1)),
        (NSRect(x: a.minX + lw + gap, y: a.minY + hh + gap, width: lw, height: hh),
         NSColor(calibratedRed: 1.0, green: 0.66, blue: 0.25, alpha: 1), NSColor(calibratedRed: 0.97, green: 0.45, blue: 0.18, alpha: 1)),
        (NSRect(x: a.minX + lw + gap, y: a.minY, width: lw, height: hh),
         NSColor(calibratedRed: 0.33, green: 0.85, blue: 0.6, alpha: 1), NSColor(calibratedRed: 0.15, green: 0.66, blue: 0.5, alpha: 1)),
    ]
    let tr = body.width * 0.06
    for (rect, c1, c2) in tiles {
        NSGradient(colors: [c1, c2])!.draw(in: NSBezierPath(roundedRect: rect, xRadius: tr, yRadius: tr), angle: -90)
    }
    // 가운데 바 손잡이
    let bw = gap * 0.9, bh = a.height * 0.2
    NSColor.white.withAlphaComponent(0.95).setFill()
    NSBezierPath(roundedRect: NSRect(x: a.minX + lw + gap / 2 - bw / 2, y: a.midY - bh / 2, width: bw, height: bh), xRadius: bw / 2, yRadius: bw / 2).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
