import CoreGraphics
import Foundation
import ImageIO

let space = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, 1])! }
func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: CGColor) {
    ctx.setFillColor(c)
    ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
}
let dark = color(0.06, 0.06, 0.08)
let orange = color(1, 0.6, 0.1)
let gradient = CGGradient(colorsSpace: space, colors: [color(0.02, 0.02, 0.03), color(0.14, 0.14, 0.18)] as CFArray, locations: nil)!
ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1024, y: 1024), options: [])
circle(512, 512, 350, orange)
for i in 0..<6 {
    let a = CGFloat(i) * .pi / 3
    circle(512 + 232 * cos(a), 512 + 232 * sin(a), 76, dark)
}
circle(512, 512, 130, dark)
ctx.setFillColor(orange)
ctx.move(to: CGPoint(x: 470, y: 585))
ctx.addLine(to: CGPoint(x: 595, y: 512))
ctx.addLine(to: CGPoint(x: 470, y: 439))
ctx.fillPath()

let url = URL(fileURLWithPath: "Sources/Assets.xcassets/AppIcon.appiconset/icon.png")
let out = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(out, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(out))
