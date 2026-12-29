import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let size = points * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: image)!.cgContext
        context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
        let tile = CGPath(roundedRect: CGRect(x: 98, y: 98, width: 828, height: 828),
                          cornerWidth: 186, cornerHeight: 186, transform: nil)
        context.addPath(tile)
        context.clip()
        let colors = [CGColor(red: 0.09, green: 0.58, blue: 0.98, alpha: 1),
                      CGColor(red: 0.05, green: 0.13, blue: 0.48, alpha: 1)]
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: CGPoint(x: 430, y: 942),
                                   end: CGPoint(x: 600, y: 94), options: [.drawsAfterEndLocation])
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(49)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.move(to: CGPoint(x: 512, y: 798))
        context.addLine(to: CGPoint(x: 762, y: 696))
        context.addCurve(to: CGPoint(x: 512, y: 222), control1: CGPoint(x: 762, y: 443), control2: CGPoint(x: 744, y: 343))
        context.addCurve(to: CGPoint(x: 262, y: 696), control1: CGPoint(x: 280, y: 343), control2: CGPoint(x: 262, y: 443))
        context.closePath()
        context.strokePath()
        context.setStrokeColor(CGColor(red: 0.45, green: 1, blue: 0.95, alpha: 1))
        context.setLineWidth(40)
        context.addLines(between: [CGPoint(x: 355, y: 530), CGPoint(x: 418, y: 530),
            CGPoint(x: 479, y: 641), CGPoint(x: 545, y: 425), CGPoint(x: 600, y: 530), CGPoint(x: 665, y: 530)])
        context.strokePath()
        let file = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(file))
    }
}
