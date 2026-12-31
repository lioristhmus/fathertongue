import AppKit
import ImageIO

func pixels(_ file: String, _ size: Int) -> [UInt8] {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil)!
    let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    precondition(img.width == size && img.height == size, file)
    let ctx = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: size, height: size))
    return Array(UnsafeBufferPointer(
        start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: 4 * size * size))
}

let icns = NSImage(contentsOfFile: "Mac/FatherTongue.icns")!
precondition(icns.isValid && icns.representations.count == 10)
print("AppKit read 10 representations")
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = pt * scale
        let name = "icon_\(pt)x\(pt)" + (scale == 1 ? "" : "@2x") + ".png"
        let original = pixels("Mac/FatherTongue.iconset/" + name, size)
        let decoded = pixels(CommandLine.arguments[1] + "/" + name, size)
        for i in stride(from: 0, to: decoded.count, by: 4) {
            precondition(original[i+3] == decoded[i+3], name)
            // Low-resolution legacy ICNS entries can quantize RGB in translucent shadows.
            if decoded[i+3] == 255 {
                precondition(original[i ..< i+3] == decoded[i ..< i+3], name)
            }
        }
        for corner in [0, size-1, size*(size-1), size*size-1] {
            precondition(decoded[4*corner+3] == 0, name)
        }
        let center = 4 * (size/2 * size + size/2)
        precondition(decoded[center+3] == 255, name)
        // Check paper above the quotes. At 16 px the center gap is antialiased.
        let page = 4 * (size * 2 / 5 * size + size/2)
        precondition(decoded[page] > 215, name)
        if size <= 32 {
            let left = 4 * (size/2 * size + 3*size/8)
            let right = 4 * (size/2 * size + size - 1 - 3*size/8)
            precondition(Int(decoded[center]) > Int(max(decoded[left], decoded[right])) + 50, name)
        } else {
            precondition(decoded[center] > 215, name)
        }
        print("\(name) \(size) px · alpha, opaque colors, corners and center OK")
    }
}
