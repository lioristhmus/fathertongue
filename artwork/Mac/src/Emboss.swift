// Native icon study. Each relief is lit directly from the vector outline.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Only the absolute path commands present in the two exported marks.
func paths(_ path: String) throws -> CGPath {
  let doc = try String(contentsOfFile:path, encoding:.utf8)
  let spec=String(doc.components(separatedBy:" d=\"")[1].prefix(while:{$0 != "\""}))
  let tokens=try NSRegularExpression(pattern:"[MLQCZ]|[0-9]+(?:\\.[0-9]+)?").matches(in:spec, range:NSRange(location:0, length:spec.utf16.count)).map{ (spec as NSString).substring(with:$0.range) }
  var i=0
  let p=CGMutablePath()
  func point() -> CGPoint {
    defer {i+=2}
    return CGPoint(x:Double(tokens[i])!, y:Double(tokens[i+1])!)
  }
  while i<tokens.count {
    let k=tokens[i]
    i+=1
    switch k {
    case "M": p.move(to:point())
    case "L": p.addLine(to:point())
    case "C": let a=point(), b=point(), end=point();p.addCurve(to:end,control1:a,control2:b)
    case "Q": let a=point(), end=point();p.addQuadCurve(to:end,control:a)
    case "Z": p.closeSubpath()
    default: fatalError("Only absolute M,L,C,Q,Z are valid")
    }
  }
  return p
}
let space=CGColorSpace(name:CGColorSpace.sRGB)!
func writeImage(_ bytes: Data,_ n:Int,_ path:String){
  let im=CGImage(width:n,height:n,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:n*4,space:space,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),provider:CGDataProvider(data:bytes as CFData)!,decode:nil,shouldInterpolate:true,intent:.defaultIntent)!
  let dest=CGImageDestinationCreateWithURL(URL(fileURLWithPath:path) as CFURL, UTType.png.identifier as CFString,1,nil)!
  CGImageDestinationAddImage(dest, im,nil)
  precondition(CGImageDestinationFinalize(dest))
}
func shape(_ path:CGPath,_ n:Int)->[Float] {
  let ctx=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
  let unit=CGFloat(n)/256
  ctx.translateBy(x:CGFloat(n)/2,y:CGFloat(n)/2)
  ctx.scaleBy(x:0.882*unit,y:-0.882*unit)
  ctx.translateBy(x:-128,y:-128)
  ctx.addPath(path);ctx.setFillColor(gray:1,alpha:1);ctx.fillPath(using:.evenOdd)
  let ptr=ctx.data!.assumingMemoryBound(to:UInt8.self)
  var a=[Float](repeating:0,count:n*n)
  for p in 0..<n*n {a[p]=Float(ptr[p])/255}
  return a
}
// A smooth family of normal fields. The entire field derives from the SVG path.
func blur(_ src:[Float], _ n:Int, _ width:Float)->[Float] {
  let k=width*Float(n)/256
  let rad=max(1,Int(k.rounded()))
  var a=src
  var b=[Float](repeating:0,count:n*n)
  for r in [rad,max(1,Int(k-0.1)),max(1,Int(k+0.35))] {
    let scale=Float(1)/Float(2*r+1)
    for y in 0..<n {
      let j=y*n
      var sum:Float=0
      for x in 0..<r {sum += a[j+x]}
      for x in 0..<n {
        if x+r<n {sum += a[j+x+r]}
        if x>r {sum -= a[j+x-r-1]}
        b[j+x]=sum*scale
      }
    }
    for x in 0..<n {
      var sum:Float=0
      for y in 0..<r {sum += b[x+y*n]}
      for y in 0..<n {
        if y+r<n {sum += b[x+(y+r)*n]}
        if y>r {sum -= b[x+(y-r-1)*n]}
        a[y*n+x]=sum*scale
      }
    }
  }
  return a
}
@inline(__always) func clamp(_ t:Float)->Float {max(0,min(1,t))}
@inline(__always) func byte(_ t:Float)->UInt8 { UInt8(clamp(t)*255+0.5) }

struct Pigment {
  let name:String, white:Float, black:Float, side:Float, spec:Float
}
let slate=Pigment(name:"ink",white:0.194,black:0.078,side:0.35,spec:0.26)
struct Edge {
 let name:String,r:Float,d:Float
}
let standard=Edge(name:"press",r:1.61,d:0.88)
func render(_ path:CGPath,_ n:Int, _ key:String, _ style:Edge) {
  let unit=Float(n)/256
  let m=shape(path,n)
  let r=style.r, depth=style.d
  let f=blur(m,n,0.59*r)
  let g=blur(m,n,r)
  let specular=blur(m,n,max(0.39,0.29*r))
  let b=blur(m,n,1.95*r)
  let shadow=blur(m,n,2.38*r)
  let scale:Float=2.5066*r*unit*0.5
  let small=max(1,Int(unit*0.5))
  let spread=Int(1.43*r*unit+0.5)
  let lift=Int(0.77*r*unit+0.5)
  let indent=Int(0.55*r*unit+0.5)
  let inset=max(spread+2,Int(3*unit))
  let pigment=slate
    var buf=Data(repeating:0,count:n*n*4)
    buf.withUnsafeMutableBytes { raw in
      let out=raw.bindMemory(to:UInt8.self)
      for y in inset..<(n-inset){
        let v=Float(y)/Float(n)
        for x in inset..<(n-inset){
          let i=y*n+x,u=Float(x)/Float(n)
          let m0=m[i]
          @inline(__always) func dotted(_ a:[Float],_ zoom:Float)->Float{
            let ax=(a[i+small]-a[i-small]) * 0.43
            let ay=(a[i+n*small]-a[i-n*small]) * 0.9028
            return (ax+ay)*scale*zoom/Float(small)
          }
          let micro=dotted(specular,max(0.39/r,0.29))
          let middle=dotted(f,0.59)
          let slope=dotted(g,1)
          let broad=dotted(b,1.95)
          let pl=(0.09*micro+0.27*middle+0.47*slope+0.17*broad)*depth
          let i0 = i-lift*n-Int(Float(lift)*0.37)
          let i1 = i-spread*n-Int(Float(spread)*0.35)
          let i2 = i+indent*n+Int(Float(indent)*0.3)
          let ao = (f[i0]*0.32 + b[i0]*0.16 + shadow[i1]*0.14) * depth
          var alpha:Float,gr:Float
          do {
            let base = pigment.white + (pigment.black-pigment.white)*clamp(v*0.93+u*0.23-0.09)
            var top = base
            let up = clamp(pl)
            let fillet = clamp((f[i]-0.47)*3.9)*clamp((1-f[i])*1.85)
            let edge = clamp(micro*0.19+middle*0.56+slope*0.25)
            let tight = clamp(edge*fillet*depth)
            let rim = clamp(micro*depth)
            let shimmer = 0.3*up + 0.32*rim + 0.38*tight
            let hi = (1-base)*pigment.side*up + pigment.spec*shimmer*shimmer + tight*0.12
            let bottom = clamp(-pl)
            let lo = (0.395*base+0.016)*bottom + 0.042*clamp(-micro)*depth
            let accent = clamp(-slope)*clamp((specular[i]-0.67)*4.1)*clamp((0.96-f[i])*3.2)
            top=clamp(top+hi-lo + accent*0.158*depth)
            let reflected = clamp(0.027*max(0,f[i2]-m0)*depth)
            let outer=clamp(ao)*0.80
            let bg=outer+(1-outer)*reflected
            alpha=m0+(1-m0)*bg
            gr=(m0*top+(1-m0)*(1-outer)*reflected)/max(0.00001,alpha)
          }
          let k=4*i
          let l=byte(gr),opacity=byte(alpha)
          if opacity>0 {out[k]=l;out[k+1]=l;out[k+2]=l;out[k+3]=opacity}
        }
      }
    }
    writeImage(buf,n,"work/\(key).png")
}
for name in ["open","compact-open"] {
  try render(paths("src/"+name+".svg"),1024,name,standard)
}
