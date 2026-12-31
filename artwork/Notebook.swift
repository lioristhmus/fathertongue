// One transparent mask for the menu bar, OpenClip and the browser.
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
  inFile path: String, _ width: F, _ height: F, _ scale: F = 2, ink: UInt8? = nil, _ f: () -> Void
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
  let image = ink.map { solidInk($0, in: ctx) } ?? ctx.makeImage()!
  CGImageDestinationAddImage(out, image, nil)
  precondition(CGImageDestinationFinalize(out))
  ctx = current
}

// Keep exactly one RGB value, including partially covered edge pixels.
// Store coverage as straight alpha so rounding cannot introduce extra grays.
func solidInk(_ gray: UInt8, in mask: CGContext) -> CGImage {
  let w = mask.width
  let h = mask.height
  let src = mask.data!.assumingMemoryBound(to: UInt8.self)
  var rgba = Data(repeating: gray, count: w * h * 4)
  for y in 0..<h {
    for x in 0..<w { rgba[(y * w + x) * 4 + 3] = src[y * mask.bytesPerRow + 4 * x + 3] }
  }
  return CGImage(
    width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: cs,
    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
    provider: CGDataProvider(data: rgba as CFData)!, decode: nil, shouldInterpolate: true,
    intent: .defaultIntent)!
}
typealias G = CGPath
func fill(_ p: G, _ c: UInt32, _ a: F = 1) {
  ctx.addPath(p)
  ctx.setFillColor(color(c, a))
  ctx.fillPath()
}
// Original mirrored quotation outlines. Units are relative to the 256-unit source.
func quotes() -> CGPath {
  let by: F = 4
  let dy: F = 14
  let scale: F = 3.25
  let pair = CGMutablePath()
  do {
    let p = CGMutablePath()
    p.move(to: P(x: 39.5, y: 105.6792))
    p.addLine(to: P(x: 52.031, y: 100.1969))
    p.addCurve(
      to: P(x: 80.2257, y: 122.1261), control1: P(x: 56.7301, y: 114.2942),
      control2: P(x: 66.9115, y: 122.1261))
    p.addCurve(
      to: P(x: 102.1549, y: 99.4137), control1: P(x: 81.0088, y: 108.0288),
      control2: P(x: 89.6239, y: 99.4137))
    p.addCurve(
      to: P(x: 124.0841, y: 122.1261), control1: P(x: 114.6858, y: 99.4137),
      control2: P(x: 124.0841, y: 108.8119))
    p.addCurve(
      to: P(x: 85.708, y: 156.5863), control1: P(x: 124.0841, y: 140.9226),
      control2: P(x: 107.6372, y: 156.5863))
    p.addCurve(
      to: P(x: 39.5, y: 105.6792), control1: P(x: 62.2124, y: 156.5863),
      control2: P(x: 44.1991, y: 137.7898))
    p.closeSubpath()
    var t = CGAffineTransform(
      a: scale, b: 0, c: 0, d: scale, tx: 512 - (128 + by) * scale, ty: 512 - (128 - dy) * scale)
    let half = p.copy(using: &t)!
    let box = half.boundingBoxOfPath
    precondition(
      abs(box.midY - (512 + dy * scale)) < 0.002 && abs(box.width - 84.5841 * scale) < 0.001
        && abs(512 - box.maxX - (3.9159 + by) * scale) < 0.001)
    pair.addPath(half)
  }
  do {
    let p = CGMutablePath()
    p.move(to: P(x: 216.5, y: 105.6792))
    p.addLine(to: P(x: 203.969, y: 100.1969))
    p.addCurve(
      to: P(x: 175.7743, y: 122.1261), control1: P(x: 199.2699, y: 114.2942),
      control2: P(x: 189.0885, y: 122.1261))
    p.addCurve(
      to: P(x: 153.8451, y: 99.4137), control1: P(x: 174.9912, y: 108.0288),
      control2: P(x: 166.3761, y: 99.4137))
    p.addCurve(
      to: P(x: 131.9159, y: 122.1261), control1: P(x: 141.3142, y: 99.4137),
      control2: P(x: 131.9159, y: 108.8119))
    p.addCurve(
      to: P(x: 170.292, y: 156.5863), control1: P(x: 131.9159, y: 140.9226),
      control2: P(x: 148.3628, y: 156.5863))
    p.addCurve(
      to: P(x: 216.5, y: 105.6792), control1: P(x: 193.7876, y: 156.5863),
      control2: P(x: 211.8009, y: 137.7898))
    p.closeSubpath()
    var t = CGAffineTransform(
      a: scale, b: 0, c: 0, d: scale, tx: 512 - (128 - by) * scale, ty: 512 - (128 - dy) * scale)
    let half = p.copy(using: &t)!
    let box = half.boundingBoxOfPath
    precondition(
      abs(box.midY - (512 + dy * scale)) < 0.002 && abs(box.width - 84.5841 * scale) < 0.001
        && abs(box.minX - 512 - (3.9159 + by) * scale) < 0.001)
    pair.addPath(half)
  }
  return pair
}
let W: UInt32 = 0xffffff

// The upper and lower notches suggest the fold without a vertical stroke.
func silhouette(compact: Bool) -> CGPath {
  let p = CGMutablePath()
  func pt(_ x: F, _ y: F) -> P { P(x: x, y: y) }
  func line(_ x: F, _ y: F) { p.addLine(to: pt(x, y)) }
  func quad(_ x: F, _ y: F, _ u: F, _ v: F) { p.addQuadCurve(to: pt(u, v), control: pt(x, y)) }
  func curve(_ x: F, _ y: F, _ u: F, _ v: F, _ a: F, _ b: F) {
    p.addCurve(to: pt(a, b), control1: pt(x, y), control2: pt(u, v))
  }

  // A single open spread, with a heavier page edge for 16 pt icons.
  p.move(to: pt(128, 50))
  curve(97, 26, 59, 23, 18, 33)
  quad(8, 36, 8, 47)
  line(8, 205)
  curve(8, 214, 15, 218, 23, 216)
  quad(76, 201, 118, 225)
  quad(128, 231, 138, 225)
  quad(180, 201, 233, 216)
  curve(241, 218, 248, 214, 248, 205)
  line(248, 47)
  quad(248, 36, 238, 33)
  curve(197, 23, 159, 26, 128, 50)
  p.closeSubpath()

  let edge: F = compact ? 29 : 24
  let inside: F = compact ? 117 : 121
  let top: F = compact ? 53 : 48
  let bottom: F = compact ? 193 : 199
  let foldTop: F = compact ? 66 : 61
  let foldBottom: F = compact ? 202 : 208
  p.move(to: pt(inside, foldTop))
  quad(77, top - 21, edge, top)
  line(edge, bottom)
  quad(73, bottom - 11, inside, foldBottom)
  quad(128, compact ? 207 : 211, 256 - inside, foldBottom)
  quad(183, bottom - 11, 256 - edge, bottom)
  line(256 - edge, top)
  quad(179, top - 21, 256 - inside, foldTop)
  quad(128, compact ? 74 : 66.5, inside, foldTop)
  p.closeSubpath()

  // Use the same lowered and separated quotation marks as the app.
  // Leave more air at the outer edges on small toolbars.
  let sx: F = (compact ? 0.928 : 1) / 3.25
  let sy: F = 1 / 3.25
  p.addPath(
    quotes(),
    transform: CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: 128 - 512 * sx, ty: 128 - 512 * sy))
  return p
}

// Emit the same curves in an OpenClip template. Its tint comes from the host.
func svg(_ shape: CGPath, size: Int) -> String {
  var d = ""
  shape.applyWithBlock { v in
    let elem = v.pointee
    func xy(_ i: Int) -> String {
      let p = elem.points[i]
      return String(
        format: "%.4f %.4f", locale: Locale(identifier: "en_US_POSIX"), Double(p.x), Double(p.y))
    }
    switch elem.type {
    case .moveToPoint: d += "M" + xy(0)
    case .addLineToPoint: d += "L" + xy(0)
    case .addQuadCurveToPoint: d += "Q" + xy(0) + " " + xy(1)
    case .addCurveToPoint: d += "C" + xy(0) + " " + xy(1) + " " + xy(2)
    case .closeSubpath: d += "Z"
    @unknown default: preconditionFailure("Unexpected path element")
    }
  }
  return """
    <svg xmlns="http://www.w3.org/2000/svg" width="\(size)" height="\(size)" viewBox="0 0 256 256" fill="currentColor">
      <path fill-rule="evenodd" d="\(d)"/>
    </svg>

    """
}

func badge(_ state: String) {
  let disk = CGPath(ellipseIn: R(x: 71, y: 71, width: 62, height: 62), transform: nil)
  let inset = CGPath(ellipseIn: R(x: 79, y: 79, width: 46, height: 46), transform: nil)
  ctx.setBlendMode(.clear)
  fill(disk, W)
  ctx.setBlendMode(.normal)
  fill(inset, W)
  let p = CGMutablePath()
  func polygon(_ vertices: [P]) {
    p.addLines(between: vertices)
    p.closeSubpath()
  }
  switch state {
  case "hidden": p.addRect(R(x: 89, y: 98, width: 26, height: 8))
  case "error":
    polygon([P(x: 98, y: 87), P(x: 106, y: 87), P(x: 105, y: 105), P(x: 99, y: 105)])
    p.addEllipse(in: R(x: 98, y: 108, width: 8, height: 8))
  case "translated":
    polygon([
      P(x: 86, y: 102), P(x: 91, y: 97), P(x: 99, y: 105), P(x: 113, y: 90), P(x: 119, y: 96),
      P(x: 99, y: 116),
    ])
  case "working":
    polygon([
      P(x: 98, y: 87), P(x: 105, y: 87), P(x: 105, y: 100), P(x: 115, y: 106), P(x: 111, y: 112),
      P(x: 98, y: 104),
    ])
  case "watching":
    p.addEllipse(in: R(x: 90, y: 90, width: 24, height: 24))
    p.addEllipse(in: R(x: 97, y: 97, width: 10, height: 10))
  default: preconditionFailure("Unknown toolbar badge")
  }
  ctx.setBlendMode(.clear)
  ctx.addPath(p)
  ctx.setFillColor(color(W))
  ctx.fillPath(using: .evenOdd)
}

func exportSymbol(_ path: String, _ pixels: Int, ink: UInt8, state: String? = nil) {
  draw(inFile: path, 256, 256, F(pixels) / 256, ink: ink) {
    scope {
      if state != nil {
        ctx.translateBy(x: 14, y: 0)
        ctx.scaleBy(x: 0.89, y: 0.89)
      }
      ctx.addPath(silhouette(compact: pixels <= 32))
      ctx.setFillColor(color(W))
      ctx.fillPath(using: .evenOdd)
    }
    if let state {
      ctx.scaleBy(x: 2, y: 2)
      badge(state)
    }
  }
}

let chrome = "fathertongue/extension/icons"
// Match the toolbar's light or dark appearance without a background plate.
for n in [16, 32, 48, 128] { exportSymbol(chrome + "/brand-\(n).png", n, ink: 0) }
for (suffix, ink) in [("", UInt8(0)), ("-dark", UInt8(255))] {
  for n in [16, 32] {
    for state in ["idle", "working", "watching", "translated", "hidden", "error"] {
      exportSymbol(chrome + "/\(state)\(suffix)-\(n).png", n, ink: ink,
                   state: state == "idle" ? nil : state)
    }
  }
}
exportSymbol("fathertongue-app/Resources/StatusFace.png", 32, ink: 0)
let plugin = "fathertongue-app/Integrations/OpenClip/fathertongue.openclipext/icon.svg"
try svg(silhouette(compact: true), size: 16).write(
  toFile: plugin, atomically: true, encoding: .utf8)
try svg(silhouette(compact: false), size: 256).write(
  toFile: "artwork/Monochrome.svg", atomically: true, encoding: .utf8)
