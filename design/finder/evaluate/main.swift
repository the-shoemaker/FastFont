import Foundation; import ImageIO; import CoreGraphics; import CoreText
// lab <bench> <gf> <model> <mode> ...
let A=CommandLine.arguments, bench=A[1], gf=A[2], model=LetterModel(try Data(contentsOf:URL(fileURLWithPath:A[3])))!, mode=A[4]
let files=try FileManager.default.contentsOfDirectory(atPath:gf).filter{$0.hasSuffix(".ttf")}.sorted()
let slugs=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:gf+"/../slugs.json"))) as! [String:String]
let fam=files.map{ f in slugs[String(f[..<f.lastIndex(of:"-")!])]! }
func canon(_ s:String)->String { s.lowercased().filter{ ("a"..."z").contains($0)||("0"..."9").contains($0) } }
let fams=Array(Set(fam)).map{(canon($0),$0)}.sorted{$0.0.count>$1.0.count}
func font(_ i:Int)->CTFont? { guard let d=try? Data(contentsOf:URL(fileURLWithPath:gf+"/"+files[i])),let ds=CTFontManagerCreateFontDescriptorsFromData(d as CFData) as? [CTFontDescriptor],let o=ds.first else { return nil }; return CTFontCreateWithFontDescriptor(o,128,nil) }
func load(_ i:Int)->CGImage? { let u=URL(fileURLWithPath: String(format:"%@/img/%05d.jpg",bench,i)); return CGImageSourceCreateWithURL(u as CFURL,nil).flatMap{CGImageSourceCreateImageAtIndex($0,0,nil)} }
// index
let cachePath=A[3]+".idx"; var index:FontIndex
if let d=try? Data(contentsOf:URL(fileURLWithPath:cachePath)) { index=FontIndex(d) } else { let t=Date(); var parts=[Data](repeating:Data(),count:files.count); let L=NSLock()
  DispatchQueue.concurrentPerform(iterations:files.count){ i in autoreleasepool { let e=font(i).map{FontIndex.entry($0,model)} ?? Data(count:FontIndex.stride); L.lock(); parts[i]=e; L.unlock() } }
  let all=parts.reduce(into:Data()){$0.append($1)}; try all.write(to:URL(fileURLWithPath:cachePath)); index=FontIndex(all); print("index",Date().timeIntervalSince(t),all.count) }
struct Case { let id:Int, text:String, title:String, source:String; var truth:String?, readings:[Lettering]=[], read="",time=0.0 }
let split=try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: bench+"/split.json"))) as! [String:[Int]]
var label:[Int:[String:Any]]=[:]
for l in try String(contentsOfFile: bench+"/labels.jsonl", encoding:.utf8).split(separator:"\n") { let o=try JSONSerialization.jsonObject(with: Data(l.utf8)) as! [String:Any]; label[o["id"] as! Int]=o }
func best(_ lines:[TextReader.Line])->TextReader.Line? { lines.max{ $0.corners.height*$0.corners.width.squareRoot() < $1.corners.height*$1.corners.width.squareRoot() } }
func cases(_ ids:[Int],google:Bool)->[Case] {
  var out=[Case?](repeating:nil,count:ids.count); let L=NSLock()
  DispatchQueue.concurrentPerform(iterations:ids.count){ k in autoreleasepool { let o=label[ids[k]]!, ct=canon(o["title"] as! String); var c=Case(id:ids[k],text:o["text"] as! String,title:o["title"] as! String,source:o["source"] as! String)
    c.truth=fams.first{ ct.hasPrefix($0.0) }?.1; if google && c.truth==nil { return }
    if let im=load(ids[k]),let p=Pixels(im),let b=best(TextReader.lines(in:im)) { c.read=b.text; let t=Date(); c.readings=TextReader.readings(b,p); c.time=Date().timeIntervalSince(t) }
    L.lock(); out[k]=c; L.unlock() } }
  return out.compactMap{$0}
}
nonisolated(unsafe) var lenient=false; nonisolated(unsafe) var twins=0
/// place of the right family, ties count against
func place(_ scored:[(String,Double)],_ truth:String)->Int { var b:[String:Double]=[:]; for (f,d) in scored { b[f]=min(b[f] ?? .infinity,d) }; guard let t=b[truth] else { return 9999 }; let n=b.values.filter{$0<=t}.count-1; twins = b.filter{ $0.value<=t && $0.value > t-0.05 }.count-1; return max(0,n-(lenient ? twins : 0)) }
func report(_ name:String,_ r:[Int]) { let n=Double(r.count); print(name,"n",r.count,String(format:"top1 %.1f  top5 %.1f  top20 %.1f  top60 %.1f",100*Double(r.filter{$0<1}.count)/n,100*Double(r.filter{$0<5}.count)/n,100*Double(r.filter{$0<20}.count)/n,100*Double(r.filter{$0<60}.count)/n)); fflush(stdout) }
var fonts:[Int:CTFont]=[:]; let FL=NSLock()
func cached(_ i:Int)->CTFont? { FL.lock(); let f=fonts[i]; FL.unlock(); if let f { return f }; let g=font(i); FL.lock(); fonts[i]=g; FL.unlock(); return g }
/// styles to look at closer: the best ones of the best families
func candidates(_ hits:[FontMatcher.Hit],_ families:Int,_ each:Int)->[FontMatcher.Hit] { var n:[String:Int]=[:],out:[FontMatcher.Hit]=[]; for h in hits { let f=fam[h.font]; if n[f]==nil && n.count>=families { continue }; if n[f] ?? 0 >= each { continue }; n[f,default:0]+=1; out.append(h) }; return out }
if mode=="tune" {
  let which=A[5]; let all=cases(split["tune"]!,google:true).filter{ which=="all" || ($0.id%2==0)==(which=="even") }; let M=FontMatcher(model)
  func run(_ name:String,_ set:(inout FontMatcher.Knobs)->Void)->[Int:[FontMatcher.Hit]] { var m=M; set(&m.knobs); var r:[Int]=[]; var hits:[Int:[FontMatcher.Hit]]=[:]; let t=Date(); for c in all { let h=m.search(c.readings,in:[index]); hits[c.id]=h; r.append(place(h.map{(fam[$0.font],$0.distance)},c.truth!)) }; report(name+String(format:" %.0f ms",1000*Date().timeIntervalSince(t)/Double(all.count)),r); return hits }
  if A.count>6, A[6]=="fast" {
    for g in [40.0,90,150] { for a in [10.0,30] { for w in [0.5,1.0] { _=run("group \(g) \(a) \(w)"){ $0.group=g;$0.groupAspect=a;$0.groupWeight=w } } } }
    _=run("nogroup"){ $0.groupWeight=0.0001 } }
  print("cutting ms",1000*all.map(\.time).reduce(0,+)/Double(all.count),"readings",Double(all.map(\.readings.count).reduce(0,+))/Double(all.count)); let hits=run("search"){_ in}
  var close:[[(String,Double)]]=[]
  for (name,set) in [("plain",{(k:inout FontMatcher.Knobs) in})] as [(String,(inout FontMatcher.Knobs)->Void)] {
    var m=M; set(&m.knobs); var r=[Int](repeating:9999,count:all.count); let L=NSLock(); let t=Date()
    var res=[[(String,Double)]](repeating:[],count:all.count)
    DispatchQueue.concurrentPerform(iterations:all.count){ i in autoreleasepool { let c=all[i]; let few=FontMatcher.promising(hits[c.id]!,c.readings); let s=candidates(hits[c.id]!,40,3).compactMap{ h in cached(h.font).map{ (fam[h.font],m.distance(few,$0)) } }; let p=place(s,c.truth!); L.lock(); r[i]=p; res[i]=s; L.unlock() } }
    report("close "+name+String(format:" %.0f ms",1000*Date().timeIntervalSince(t)/Double(all.count)),r); if name=="plain" { close=res } }
  for (i,c) in all.enumerated() { let p=place(close[i],c.truth!); if p>0 { let b=close[i].min{$0.1<$1.1}; let mine=close[i].filter{$0.0==c.truth!}.map(\.1).min(); print(c.id,c.text,"|",c.read,"|",c.truth!,p,"| first",b?.0 ?? "-",String(format:"%.2f",b?.1 ?? -1),"mine",String(format:"%.2f",mine ?? -1),"search",place(hits[c.id]!.map{(fam[$0.font],$0.distance)},c.truth!)) } }
}

// Everything about a set of pictures in one file, for looking at it from all sides: the closest families and how close.
if mode=="dump" {
  let ids=split[A[5]]!, out=A[6]; let M=FontMatcher(model); var lines:[String]=[]; let L=NSLock(); let t=Date()
  let all=cases(ids,google:false); print("read",Date().timeIntervalSince(t)); 
  DispatchQueue.concurrentPerform(iterations:all.count){ i in autoreleasepool { let c=all[i]; let h=M.search(c.readings,in:[index]); let few=FontMatcher.promising(h,c.readings); var b:[String:Double]=[:]
    for x in candidates(h,40,3) { if let f=cached(x.font) { b[fam[x.font]]=min(b[fam[x.font]] ?? .infinity,M.distance(few,f)) } }
    let top=b.sorted{$0.value<$1.value}.prefix(25).map{[$0.key,$0.value] as [Any]}
    let js:[String:Any]=["id":c.id,"text":c.text,"read":c.read,"title":c.title,"source":c.source,"truth":c.truth ?? "","top":top,"parts":few.first?.parts.count ?? 0,"cat":label[c.id]!["category"] ?? ""]
    let s=String(data:try! JSONSerialization.data(withJSONObject:js),encoding:.utf8)!; L.lock(); lines.append(s); L.unlock() } }
  try lines.joined(separator:"\n").write(toFile:out,atomically:true,encoding:.utf8); print("done",Date().timeIntervalSince(t)) }
