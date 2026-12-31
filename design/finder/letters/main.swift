import Foundation; import ImageIO; import CoreGraphics; import UniformTypeIdentifiers
let dir=CommandLine.arguments[2]; let mode=CommandLine.arguments[1]
func load(_ i:Int)->CGImage? { let u=URL(fileURLWithPath: String(format:"%@/img/%05d.jpg",dir,i)); return CGImageSourceCreateWithURL(u as CFURL,nil).flatMap{CGImageSourceCreateImageAtIndex($0,0,nil)} }
let split=mode=="index" ? [:] : try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir+"/split.json"))) as! [String:[Int]]
var label:[Int:[String:Any]]=[:]
if mode != "index" { for l in try String(contentsOfFile: dir+"/labels.jsonl", encoding:.utf8).split(separator:"\n") { let o=try JSONSerialization.jsonObject(with: Data(l.utf8)) as! [String:Any]; label[o["id"] as! Int]=o } }
/// The line that matters: the biggest one.
func best(_ lines:[TextReader.Line])->TextReader.Line? { lines.max{ $0.corners.height*$0.corners.width.squareRoot() < $1.corners.height*$1.corners.width.squareRoot() } }
if mode=="show" {
  let ids=CommandLine.arguments[3].split(separator:",").map{Int($0)!}
  for i in ids { guard let im=load(i),let p=Pixels(im),let b=best(TextReader.lines(in:im)),let l=Lettering.readings(p,b.corners,text:b.text).max(by:{ a,c in (a.parts.count,-a.blobs.count) < (c.parts.count,-c.blobs.count) }) else { print(i,"nothing",label[i]!["text"]!); continue }
    print(i,label[i]!["text"]!,"read",b.text,"parts",l.parts.map{$0.text},"blobs",l.blobs.count)
    var px=[UInt8](repeating:0,count:l.width*l.height); for k in px.indices { px[k]=UInt8(255-l.ink[k]*255) }
    for q in l.parts { let r=q.shape.box; for x in Int(r.minX)..<Int(r.maxX) { px[Int(r.minY)*l.width+x]=128; px[(Int(r.maxY)-1)*l.width+x]=128 }; for y in Int(r.minY)..<Int(r.maxY) { px[y*l.width+Int(r.minX)]=128; px[y*l.width+Int(r.maxX)-1]=128 } }
    let c=CGContext(data:&px,width:l.width,height:l.height,bitsPerComponent:8,bytesPerRow:l.width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!
    let d=CGImageDestinationCreateWithURL(URL(fileURLWithPath:"\(CommandLine.arguments[4])/\(i).png") as CFURL,UTType.png.identifier as CFString,1,nil)!; CGImageDestinationAddImage(d,c.makeImage()!,nil); CGImageDestinationFinalize(d) }
} else if mode=="stat" {
  let ids=Array(split["tune"]!.prefix(450)); let lock=NSLock(); var clean=0,merged=0,wrong=0,none=0; let t=Date()
  DispatchQueue.concurrentPerform(iterations: ids.count) { k in let i=ids[k]; let want=(label[i]!["text"] as! String).filter{ !$0.isWhitespace }
    guard let im=load(i),let p=Pixels(im),let b=best(TextReader.lines(in:im)),let l=Lettering(p,b.corners,text:b.text) else { lock.lock(); none+=1; lock.unlock(); return }
    let got=l.parts.map(\.text).joined(); lock.lock(); if got.lowercased() != want.lowercased() { wrong+=1 } else if l.parts.count==want.count { clean+=1 } else { merged+=1; print(i,want,l.parts.map(\.text)) }; lock.unlock() }
  print("clean",clean,"merged",merged,"wrong text",wrong,"none",none, Date().timeIntervalSince(t)/Double(ids.count))
}
import CoreText
if mode=="index" {
  let gf=dir; let out=CommandLine.arguments[3]; let files=try FileManager.default.contentsOfDirectory(atPath:gf).filter{$0.hasSuffix(".ttf")}.sorted()
  let C=FontShapes.letters.count, A=576; let shapes=UnsafeMutablePointer<UInt8>.allocate(capacity:files.count*C*A); shapes.initialize(repeating:0,count:files.count*C*A)
  let met=UnsafeMutablePointer<Float>.allocate(capacity:files.count*C*4); met.initialize(repeating:0,count:files.count*C*4); let t=Date()
  DispatchQueue.concurrentPerform(iterations: files.count) { f in autoreleasepool { guard let d=try? Data(contentsOf:URL(fileURLWithPath:gf+"/"+files[f])), let ds=CTFontManagerCreateFontDescriptorsFromData(d as CFData) as? [CTFontDescriptor], let one=ds.first else { print("bad",files[f]); return }
    let font=CTFontCreateWithFontDescriptor(one,FontShapes.em,nil)
    for (c,ch) in FontShapes.letters.enumerated() { guard let g=FontShapes.draw(font,ch) else { continue }; let o=f*C+c; for i in 0..<A { shapes[o*A+i]=g.shape.ink[i] }; met[o*4]=Float(g.left); met[o*4+1]=Float(g.bottom); met[o*4+2]=Float(g.width); met[o*4+3]=Float(g.height) } } }
  print("time",Date().timeIntervalSince(t),files.count)
  try Data(bytes:shapes,count:files.count*C*A).write(to:URL(fileURLWithPath:out+".shapes")); try Data(bytes:met,count:files.count*C*16).write(to:URL(fileURLWithPath:out+".met")); try files.joined(separator:"\n").write(toFile:out+".names",atomically:true,encoding:.utf8)
}
if mode=="feats" {
  let which=CommandLine.arguments[3], out=CommandLine.arguments[4]; let ids=split[which]!; let lock=NSLock(); var lines:[(Int,String,Data)]=[]
  DispatchQueue.concurrentPerform(iterations: ids.count) { k in autoreleasepool { let i=ids[k]
    var js:[String:Any]=["id":i,"text":label[i]!["text"]!,"family":label[i]!["family"]!,"title":label[i]!["title"]!,"source":label[i]!["source"]!,"cat":label[i]!["category"]!]; var d=Data()
    if let im=load(i),let p=Pixels(im),let b=best(TextReader.lines(in:im)) { js["read"]=b.text; let ls=Lettering.readings(p,b.corners,text:b.text).filter{ !$0.parts.isEmpty }; js["ways"]=ls.map{ l in l.parts.map{["t":$0.text,"b":[$0.shape.box.minX,$0.shape.box.minY,$0.shape.box.width,$0.shape.box.height]]} }; for l in ls { for q in l.parts { d.append(contentsOf:q.shape.ink) } } }
    let s=String(data: try! JSONSerialization.data(withJSONObject:js),encoding:.utf8)!; lock.lock(); lines.append((i,s,d)); lock.unlock() } }
  lines.sort{$0.0<$1.0}; try lines.map(\.1).joined(separator:"\n").write(toFile:out+".jsonl",atomically:true,encoding:.utf8); var all=Data(); for l in lines { all.append(l.2) }; try all.write(to:URL(fileURLWithPath:out+".shapes"))
}
