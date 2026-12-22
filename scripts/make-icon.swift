import AppKit

let folder = URL(filePath: CommandLine.arguments[1])
for (name, pixels) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
    ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let s = CGFloat(pixels) / 1024
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: s, y: s)
    func bar(_ rect: CGRect, _ radius: CGFloat, _ hex: UInt32) {
        context.setFillColor(CGColor(
            srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1))
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }
    bar(CGRect(x: 100, y: 100, width: 824, height: 824), 185, 0x25404D)
    bar(CGRect(x: 230, y: 400, width: 564, height: 84), 42, 0xF6F1E4)
    bar(CGRect(x: 230, y: 270, width: 210, height: 84), 42, 0xF6F1E4)
    bar(CGRect(x: 480, y: 270, width: 314, height: 84), 42, 0xFFC53D)
    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: folder.appending(path: "icon_\(name).png"))
}
