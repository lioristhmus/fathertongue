// Shared white tile for the Mac app and website. Artboard in 1024 units.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

typealias F = CGFloat
typealias P = CGPoint
typealias R = CGRect
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
var ctx: CGContext!
func color(_ h: UInt32, _ a: F = 1) -> CGColor {
  CGColor(
    colorSpace: cs,
    components: [F(h >> 16 & 255) / 255, F(h >> 8 & 255) / 255, F(h & 255) / 255, a])!
}

func scope(_ f: () -> Void) {
  ctx.saveGState()
  f()
  ctx.restoreGState()
}
func draw(
  inFile path: String, _ width: F, _ height: F, _ scale: F = 2, _ f: () -> Void
) {
  let current = ctx
  ctx = CGContext(
    data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8,
    bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.translateBy(x: 0, y: height * scale)
  ctx.scaleBy(x: scale, y: -scale)
  ctx.setShouldAntialias(true)
  ctx.interpolationQuality = .high
  f()
  let out = CGImageDestinationCreateWithURL(
    URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
  let image = ctx.makeImage()!
  CGImageDestinationAddImage(out, image, nil)
  precondition(CGImageDestinationFinalize(out))
  ctx = current
}

typealias G = CGPath
func fill(_ p: G, _ c: UInt32, _ a: F = 1) {
  ctx.addPath(p)
  ctx.setFillColor(color(c, a))
  ctx.fillPath()
}
func clip(_ g: G, _ block: () -> Void) {
  scope {
    ctx.addPath(g)
    ctx.clip()
    block()
  }
}
func linear(_ p0: P, _ p1: P, _ stops: [(F, UInt32, F)]) {
  let cg = stops.map { color($0.1, $0.2) }
  let loc = stops.map { $0.0 }
  let g = CGGradient(colorsSpace: cs, colors: cg as CFArray, locations: loc)!
  ctx.drawLinearGradient(
    g, start: p0, end: p1, options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])
}
func vert(_ y1: F, _ y2: F, _ stops: [(F, UInt32, F)]) {
  linear(P(x: 0, y: y1), P(x: 0, y: y2), stops)
}
func glow(_ x: F, _ y: F, _ r: F, _ c: UInt32, _ a: F) {
  let colors = [color(c, a), color(c, a * 0.55), color(c, 0)]
  let grad = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: [0, 0.5, 1])!
  ctx.drawRadialGradient(
    grad, startCenter: P(x: x, y: y), startRadius: 0, endCenter: P(x: x, y: y), endRadius: r,
    options: [])
}
func cast(_ g: G, _ colorValue: UInt32, _ opacity: F, _ dx: F, _ dy: F, _ blur: F) {
  scope {
    let k = abs(ctx.ctm.a)
    ctx.clip(to: R(x: -218, y: -218, width: 1460, height: 1460))
    ctx.setShadow(
      offset: CGSize(width: (dx + 1600) * k, height: -dy * k), blur: blur * k,
      color: color(colorValue, opacity))
    ctx.translateBy(x: -1600, y: 0)
    fill(g, colorValue)
  }
}
func translate(_ path: G, dx: F = 0, dy: F = 0, sx: F = 1, sy: F = 1) -> G {
  var t = CGAffineTransform(
    a: sx, b: 0, c: 0, d: sy, tx: dx + 512 * (1 - sx), ty: dy + 512 * (1 - sy))
  return path.copy(using: &t)!
}
func mask() -> G {
  let path = CGMutablePath()
  path.move(to: P(x: 512, y: 0))
  for i in 0...3 {
    let a = F(i) * F.pi / 2
    let m = CGAffineTransform(translationX: 512, y: 512).rotated(by: a).translatedBy(
      x: -512, y: -512)
    func q(_ x: F, _ y: F) -> P { P(x: x, y: y).applying(m) }
    path.addLine(to: q(652, 0))
    path.addCurve(to: q(895, 25.8), control1: q(783.6, 0), control2: q(849, 0))
    path.addCurve(to: q(998.2, 129), control1: q(940, 47.7), control2: q(976.3, 84))
    path.addCurve(to: q(1024, 372), control1: q(1024, 175), control2: q(1024, 240.4))
    path.addLine(to: q(1024, 512))
  }
  path.closeSubpath()
  return path
}
func lip(_ path: G, _ white: F, _ dark: F, _ depth: F = 4) {
  clip(path) {
    ctx.addPath(translate(path, dy: depth))
    ctx.addRect(R(x: -120, y: -120, width: 1260, height: 1260))
    ctx.clip(using: .evenOdd)
    linear(
      P(x: 80, y: 50), P(x: 910, y: 990),
      [(0, 0xffffff, white), (0.48, 0xffffff, white * 0.25), (1, 0xffffff, white * 0.88)])
  }
  clip(path) {
    ctx.addPath(translate(path, dy: -depth * 1.4))
    ctx.addRect(R(x: -120, y: -120, width: 1260, height: 1260))
    ctx.clip(using: .evenOdd)
    vert(0, 1024, [(0, 0x051027, 0), (1, 0x051027, dark)])
  }
}

let W: UInt32 = 0xffffff
func face() {
  let panel = mask()
  clip(panel) {
    linear(
      P(x: 488, y: -20), P(x: 544, y: 1050), [(0, W, 1), (0.54, 0xf8f9fb, 1), (1, 0xf1f2f5, 1)])
    glow(14, -40, 680, W, 0.16)
    glow(991, 1100, 520, W, 0.085)
  }
  lip(panel, 0.93, 0.18, 8)
}
func loadImage(_ name: String) -> CGImage {
  let src = CGImageSourceCreateWithURL(URL(fileURLWithPath:name) as CFURL, nil)!
  return CGImageSourceCreateImageAtIndex(src, 0, nil)!
}
let normal = loadImage("work/open.png")
let small = loadImage("work/compact-open.png")

func icon(_ file: String, pixels: Int, ratio: F, forDock: Bool, compact: Bool = false) {
  draw(inFile:file,1024,1024,F(pixels)/1024) {
    if forDock {
      // Match the previous Dock icon's 104 pt in a 128 pt canvas.
      ctx.translateBy(x:96,y:96)
      ctx.scaleBy(x:0.8125,y:0.8125)
      cast(mask(),0x0b1426,0.15,0,16,34)
      cast(mask(),0x111527,0.095,0,3,8)
    }
    face()
    // The book spans 240 units inside the 256 unit SVG. Emboss.swift places
    // that SVG on the transparent layer at 88.2% of its original size.
    let side = 1024 * ratio / (0.882 * 240 / 256)
    scope {
      ctx.translateBy(x:512-side/2,y:512+side/2)
      ctx.scaleBy(x:1,y:-1)
      ctx.draw(compact ? small : normal, in:R(x:0,y:0,width:side,height:side))
    }
  }
}

// Use the compact outline only for 16 px and 32 px. The outside edges land
// on whole pixels at both sizes. The foreground and white field stay the
// same across appearances.
for points in [16,32,128,256,512] {
  for density in [1,2] {
    let pixels=points*density
    let suffix=density==1 ? "" : "@2x"
    let name="icon_\(points)x\(points)\(suffix).png"
    let ratio: CGFloat
    switch pixels {
      case 16,32: ratio=10.0/13.0
      case 64: ratio=38.0/52.0
      default: ratio=0.74
    }
    icon("Mac/FatherTongue.iconset/"+name,pixels:pixels,ratio:ratio,forDock:true,compact:pixels<=32)
  }
}

// The site supplies its own drop shadow. Fill the image with the white tile.
// Snap the outer edges of the compact book to whole pixels in both favicons.
for (filename, pixels) in [
  ("favicon-16.png", 16), ("favicon-32.png", 32), ("mark.png", 128),
  ("app.png", 256), ("Notebook.png", 1024)
] {
  icon("work/" + filename, pixels: pixels, ratio: pixels <= 32 ? 0.75 : 0.74,
       forDock: false, compact: pixels <= 32)
}
