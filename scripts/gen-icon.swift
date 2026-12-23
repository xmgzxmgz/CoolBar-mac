import AppKit
import Foundation

let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                           isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// 圆角背景 + 蓝色渐变
let rounded = CGPath(roundedRect: CGRect(x: 8, y: 8, width: 1008, height: 1008),
                     cornerWidth: 224, cornerHeight: 224, transform: nil)
ctx.addPath(rounded)
ctx.clip()

let colors = [
    NSColor(calibratedRed: 0.04, green: 0.16, blue: 0.38, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.08, green: 0.45, blue: 0.82, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.16, green: 0.72, blue: 0.95, alpha: 1).cgColor
] as CFArray
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                      locations: [0.0, 0.55, 1.0])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 1024),
                       end: CGPoint(x: 1024, y: 0), options: [])

// 外圈温控环
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
ctx.setLineWidth(14)
ctx.strokeEllipse(in: CGRect(x: 512 - 392, y: 512 - 392, width: 784, height: 784))

// 雪花主枝 + 分叉
let cx: CGFloat = 512, cy: CGFloat = 512
let R: CGFloat = 292
ctx.setStrokeColor(NSColor.white.cgColor)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.setLineWidth(36)
for i in 0..<6 {
    let angle = CGFloat(i) * .pi / 3
    let dx = cos(angle), dy = sin(angle)
    let start = CGPoint(x: cx, y: cy)
    let end = CGPoint(x: cx + dx * R, y: cy + dy * R)
    ctx.move(to: start); ctx.addLine(to: end); ctx.strokePath()

    // 分叉
    let bx = cx + dx * R * 0.68
    let by = cy + dy * R * 0.68
    let branch: CGFloat = 112
    for sign in [-1, 1] {
        let a2 = angle + CGFloat(sign) * 0.72
        ctx.move(to: CGPoint(x: bx, y: by))
        ctx.addLine(to: CGPoint(x: bx + cos(a2) * branch, y: by + sin(a2) * branch))
        ctx.strokePath()
    }
}

// 中心冰晶圆点
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillEllipse(in: CGRect(x: cx - 46, y: cy - 46, width: 92, height: 92))
ctx.setFillColor(NSColor(calibratedRed: 0.10, green: 0.52, blue: 0.88, alpha: 1).cgColor)
ctx.fillEllipse(in: CGRect(x: cx - 20, y: cy - 20, width: 40, height: 40))

NSGraphicsContext.restoreGraphicsState()

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/CoolBarIcon.png"
let data = rep.representation(using: .png, properties: [:])!
try data.write(to: URL(fileURLWithPath: out))
print("WROTE \(out)")
