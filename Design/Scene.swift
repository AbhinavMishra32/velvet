import AppKit
import CoreML
import CoreImage
// The film in the website's transition.
//   zsh Design/scene.sh <first frame> <second frame> "<Title>" <time of first> <time of second> <length>     times as 1:02:03
//   zsh Design/scene.sh "<Title>"      goes back to a film used before, such as Charade
// Each film is kept in Design/Scenes/<Title>, with its depth maps and where its layers part (scene.txt, which can be adjusted by hand).
let a = CommandLine.arguments, R = a[1] + "/", ci = CIContext(), sr = CGColorSpace(name: CGColorSpace.sRGB)!, files = FileManager.default
func stop(_ s: String) -> Never { print(s); exit(1) }
func seconds(_ s: String) -> Int { s.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) } }
func clock(_ t: Int) -> String { t < 3600 ? String(format: "%d:%02d", t / 60, t % 60) : String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) }
func safe(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;") }
func two(_ x: Double) -> String { String(format: "%.3f", x) }

func depth(_ input: String, _ out_: String, _ name: String) -> (cuts: String, aim: String, face: String) {
guard let raw = CIImage(contentsOf: URL(fileURLWithPath: input), options: [.applyOrientationProperty: true]) else { stop("Couldn't open \(input)") }
let shrink = min(1, 1920 / raw.extent.width), i0 = raw.transformed(by: CGAffineTransform(scaleX: shrink, y: shrink)), i = i0.transformed(by: CGAffineTransform(translationX: -i0.extent.minX, y: -i0.extent.minY)).cropped(to: CGRect(x: 0, y: 0, width: floor(i0.extent.width), height: floor(i0.extent.height)))
try! ci.writeJPEGRepresentation(of:i,to:URL(fileURLWithPath:out_+name+".jpg"),colorSpace:sr,options:[kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption:0.84])
let k=MLModelConfiguration(); let m=try! MLModel(contentsOf:URL(fileURLWithPath:R+"Resources/depth.mlmodelc"),configuration:k), inp=m.modelDescription.inputDescriptionsByName.first!, out=m.modelDescription.outputDescriptionsByName.first!.key, z=inp.value.imageConstraint!
// two square-ish halves and the whole: the halves carry finer edges, fitted onto the whole
func read(_ q:CGRect)->([Float],Int,Int){ var b:CVPixelBuffer?; CVPixelBufferCreate(nil,z.pixelsWide,z.pixelsHigh,z.pixelFormatType,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&b)
  ci.render(i.cropped(to:q).transformed(by:CGAffineTransform(translationX:-q.minX,y:-q.minY).concatenating(CGAffineTransform(scaleX:Double(z.pixelsWide)/q.width,y:Double(z.pixelsHigh)/q.height))),to:b!,bounds:CGRect(x:0,y:0,width:z.pixelsWide,height:z.pixelsHigh),colorSpace:sr)
  let r=try! m.prediction(from:MLDictionaryFeatureProvider(dictionary:[inp.key:MLFeatureValue(pixelBuffer:b!)])).featureValue(for:out)!.imageBufferValue!; CVPixelBufferLockBaseAddress(r,.readOnly); let w=CVPixelBufferGetWidth(r),h=CVPixelBufferGetHeight(r),row=CVPixelBufferGetBytesPerRow(r)/2,p=CVPixelBufferGetBaseAddress(r)!.assumingMemoryBound(to:Float16.self); var v=[Float](); for y in 0..<h{for x in 0..<w{v.append(Float(p[y*row+x]))}}; return (v,w,h) }
let W=960,H=Int((960*i.extent.height/i.extent.width).rounded()); func at(_ t:([Float],Int,Int),_ u:Double,_ v:Double)->Float{ let x=max(0,min(Double(t.1)-1.001,u*Double(t.1)-0.5)),y=max(0,min(Double(t.2)-1.001,v*Double(t.2)-0.5)),a=Int(x),b=Int(y),f=Float(x)-Float(a),g=Float(y)-Float(b); return (t.0[b*t.1+a]*(1-f)+t.0[b*t.1+a+1]*f)*(1-g)+(t.0[(b+1)*t.1+a]*(1-f)+t.0[(b+1)*t.1+a+1]*f)*g }
let whole=read(i.extent); var sum=[Float](repeating:0,count:W*H),n=sum; let part=0.56
for q in 0..<3 { let u0=Double(q)*(1-part)/2; let t=read(CGRect(x:u0*i.extent.width,y:0,width:part*i.extent.width,height:i.extent.height)); var sx:Float=0,sy:Float=0,xx:Float=0,xy:Float=0,c:Float=0
  for y in stride(from:0,to:H,by:6){for x in stride(from:0,to:W,by:6){let u=(Double(x)+0.5)/Double(W),v=(Double(y)+0.5)/Double(H),lu=(u-u0)/part; if lu>0.02&&lu<0.98{let X=at(t,lu,v),Y=at(whole,u,v); sx+=X;sy+=Y;xx+=X*X;xy+=X*Y;c+=1}}}
  let g=(c*xy-sx*sy)/(c*xx-sx*sx),o=(sy-g*sx)/c; for y in 0..<H{for x in 0..<W{let u=(Double(x)+0.5)/Double(W),v=(Double(y)+0.5)/Double(H),lu=(u-u0)/part; if lu>0&&lu<1{let e=Float(min(lu,1-lu)); let w=max(0.0001,min(1,e/0.2)); sum[y*W+x]+=(g*at(t,lu,v)+o)*w; n[y*W+x]+=w}}} }
let d=zip(sum,n).map{$0/$1}, s=d.sorted(), lo=s[s.count/100],hi=s[s.count*995/1000]; var g=d.map{UInt8(max(0,min(1,($0-lo)/(hi-lo)))*255)}
let c=CGContext(data:&g,width:W,height:H,bitsPerComponent:8,bytesPerRow:W,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!; try! NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.jpeg,properties:[.compressionFactor:0.9])!.write(to:URL(fileURLWithPath:out_+name+"-depth.jpg"))
// where the layers part: the four groups the distances fall into, joined again where they lie close together
let v = g.map { Double($0) / 255 }; var mid = [0.05, 0.3, 0.6, 0.9], group = [Int](repeating: 0, count: v.count)
for _ in 0..<24 { var add = [0.0, 0, 0, 0], many = [0.0, 0, 0, 0]; for (k, x) in v.enumerated() { let q = (0..<4).min { abs(mid[$0] - x) < abs(mid[$1] - x) }!; group[k] = q; add[q] += x; many[q] += 1 }; for q in 0..<4 where many[q] > 0 { mid[q] = add[q] / many[q] } }
var cuts = [Double](); for q in 0..<3 where mid[q + 1] - mid[q] > 0.14 { cuts.append((mid[q] + mid[q + 1]) / 2) }; while cuts.count < 3 { cuts.append(2) }
// what to look at: the nearest thing in the middle band of the picture
var x_ = 0.0, w_ = 0.0, near = [Double](); for y in H / 6..<H * 2 / 3 { for x in W / 10..<W * 9 / 10 { let q = v[y * W + x], k = pow(q, 4); x_ += k * Double(x) / Double(W); w_ += k; near.append(q) } }; near.sort()
return (cuts.map(two).joined(separator: " "), two(w_ > 0 ? x_ / w_ : 0.5), two(near[near.count * 9 / 10]))
}

let title: String, home: String
if a.count == 8 {
    title = a[4]; if title.contains("/") || title.hasPrefix(".") { stop("The title can't contain a slash or start with a full stop.") }
    home = R + "Design/Scenes/" + title + "/"; let t = a[5...7].map(seconds); guard t[0] < t[1], t[1] < t[2] else { stop("The times must go first, second, length.") }
    if files.fileExists(atPath: home + "scene.txt") { stop("\(title) is already there. Use: zsh Design/scene.sh \"\(title)\", or move its folder in Design/Scenes away first.") }
    for f in a[2...3] where !files.fileExists(atPath: f) { stop("There is no picture at \(f)") }
    try! files.createDirectory(atPath: home, withIntermediateDirectories: true)
    let A = depth(a[2], home, "scene-a"), B = depth(a[3], home, "scene-b")
    let s = CIImage(contentsOf: URL(fileURLWithPath: home + "scene-b.jpg"))!, k = 480 / s.extent.width; try! ci.writeJPEGRepresentation(of: s.transformed(by: CGAffineTransform(scaleX: k, y: k)), to: URL(fileURLWithPath: home + "scene-b-small.jpg"), colorSpace: sr)
    try! ["title=\(title)", "alt=A scene from \(title)", "credit=The transition shows \(title), © its owners, for private use.", "cuts-a=\(A.cuts)", "aim-a=\(A.aim)", "face-a=\(A.face)", "cuts-b=\(B.cuts)", "aim-b=\(B.aim)", "face-b=\(B.face)", "start=\(t[0])", "end=\(t[1])", "long=\(t[2])"].joined(separator: "\n").write(toFile: home + "scene.txt", atomically: true, encoding: .utf8)
} else if a.count == 3 { title = a[2]; home = R + "Design/Scenes/" + title + "/" } else { stop("Use: zsh Design/scene.sh <first frame> <second frame> \"<Title>\" <time of first> <time of second> <length>") }
guard let text = try? String(contentsOfFile: home + "scene.txt", encoding: .utf8) else { stop("There is no film called \(title) in Design/Scenes.") }
var say = [String: String](); for l in text.split(separator: "\n") { let p = l.split(separator: "=", maxSplits: 1).map(String.init); if p.count == 2 { say[p[0]] = p[1] } }
let page = R + "Site/index.html"; var h = try! String(contentsOfFile: page, encoding: .utf8)
func put(_ before: String, _ after: String, _ new: String) { guard let s = h.range(of: before), let e = h.range(of: after, range: s.upperBound..<h.endIndex) else { stop("The page has changed: couldn't find \(before)") }; h.replaceSubrange(s.upperBound..<e.lowerBound, with: new) }
for k in ["cuts-a", "aim-a", "face-a", "cuts-b", "aim-b", "face-b", "start", "end", "long"] { guard let x = say[k] else { stop("scene.txt has no \(k)") }; put(" data-\(k)=\"", "\"", safe(x)) }
let from = Int(say["start"]!) ?? 0, long = Int(say["long"]!) ?? 0
put("<div class=\"row1\"><strong>", "</strong>", safe(title)); put("src=\"img/scene-b.jpg\" alt=\"", "\"", safe(say["alt"] ?? title)); put("id=\"clock\">", "<", clock(from)); put("id=\"left\">", "<", "-" + clock(long - from)); put("<span id=\"credit\">", "</span>", say["credit"] ?? "")
for f in ["scene-a.jpg", "scene-a-depth.jpg", "scene-b.jpg", "scene-b-depth.jpg", "scene-b-small.jpg"] { let to = R + "Site/img/" + f; try? files.removeItem(atPath: to); try! files.copyItem(atPath: home + f, toPath: to) }
try! h.write(toFile: page, atomically: true, encoding: .utf8); print("The transition now shows \(title).")
