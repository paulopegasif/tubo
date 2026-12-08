import AppKit
import CoreGraphics

// Tubo app icon: a flat white "T" drawn as one tube with round ends (a pipe
// tee whose stem points down) on a flat teal squircle. Two colours, no effects.
// Usage: generate_icon.swift <output.png | output.icns>

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: generate_icon.swift <output_png_path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = 1024

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: size * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

// MARK: - Icon body (standard macOS grid: 824 squircle centred in 1024)

let body = CGRect(x: 100, y: 100, width: 824, height: 824)

/// Superellipse approximating the continuous-corner macOS icon shape.
func squirclePath(in rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2
    let b = rect.height / 2
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t)
        let s = sin(t)
        let x = rect.midX + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = rect.midY + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    path.closeSubpath()
    return path
}

let bodyPath = squirclePath(in: body)

ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()

// Flat teal background.
ctx.setFillColor(rgb(0.02, 0.52, 0.58))
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

// MARK: - Mark: tube "T" (y-up)

let tubeWidth: CGFloat = 176
let barY: CGFloat = 700
ctx.move(to: CGPoint(x: 320, y: barY))
ctx.addLine(to: CGPoint(x: 704, y: barY))
ctx.move(to: CGPoint(x: 512, y: barY))
ctx.addLine(to: CGPoint(x: 512, y: 324))
ctx.setStrokeColor(rgb(1, 1, 1))
ctx.setLineWidth(tubeWidth)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.strokePath()

ctx.restoreGState()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to make CGImage\n", stderr)
    exit(1)
}

// MARK: - Output

func pngData(for image: CGImage, pixelSize: Int) -> Data? {
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let resizedCtx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: pixelSize * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    resizedCtx.interpolationQuality = .high
    resizedCtx.draw(image, in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
    guard let resized = resizedCtx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: resized)
    return rep.representation(using: .png, properties: [:])
}

if outputPath.lowercased().hasSuffix(".icns") {
    let entries: [(String, Int)] = [
        ("icp4", 16),
        ("icp5", 32),
        ("ic11", 32),
        ("icp6", 64),
        ("ic12", 64),
        ("ic07", 128),
        ("ic13", 256),
        ("ic08", 256),
        ("ic14", 512),
        ("ic09", 512),
        ("ic10", 1024),
    ]
    var body = Data()
    for (fourCC, px) in entries {
        guard let png = pngData(for: cgImage, pixelSize: px) else { continue }
        var chunk = Data(fourCC.utf8.prefix(4))
        var len = UInt32(8 + png.count).bigEndian
        chunk.append(Data(bytes: &len, count: 4))
        chunk.append(png)
        body.append(chunk)
    }
    var icns = Data("icns".utf8)
    var totalLen = UInt32(8 + body.count).bigEndian
    icns.append(Data(bytes: &totalLen, count: 4))
    icns.append(body)
    try icns.write(to: URL(fileURLWithPath: outputPath))
    print("Generated ICNS at \(outputPath)")
} else {
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG\n", stderr)
        exit(1)
    }
    try data.write(to: URL(fileURLWithPath: outputPath))
    print("Generated PNG at \(outputPath)")
}
