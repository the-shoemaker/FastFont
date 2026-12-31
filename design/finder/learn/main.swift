import CoreText
import Foundation
// learn <library> <letters.model> [every nth file]: how long it takes to get to know fonts, and whether the numbers stay the same.
//   … save <file>      keeps them
//   … against <file>   compares them with the kept ones
let A = CommandLine.arguments, faces = try await LibraryStore(folder: URL(fileURLWithPath: A[1]).appendingPathComponent("Data")).load().faces
let model = LetterModel(try Data(contentsOf: URL(fileURLWithPath: A[2])))!, nth = A.count > 3 ? Int(A[3])! : 20
let files = Dictionary(grouping: faces.filter { $0.health == .valid }, by: \.path).values.sorted { $0[0].path < $1[0].path }.enumerated().filter { $0.offset % nth == 0 }.map(\.element)
func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
var out = Data(), n = 0, open = 0.0; let c0 = cpu()
for list in files { autoreleasepool {
    let t = cpu(), fonts = (CTFontManagerCreateFontDescriptorsFromURL(list[0].url as CFURL) as? [CTFontDescriptor]) ?? []; open += cpu() - t
    for f in list where fonts.indices.contains(f.faceIndex) { out.append(FontIndex.entry(CTFontCreateWithFontDescriptor(fonts[f.faceIndex], FontShapes.em, nil), model)); n += 1 }
} }
let all = cpu() - c0
print("\(n) styles, \(String(format: "%.2f", all / Double(n) * 1000)) ms each, of that opening \(String(format: "%.2f", open / Double(n) * 1000)) ms")
if A.count > 5, A[4] == "save" { try out.write(to: URL(fileURLWithPath: A[5])) }
if A.count > 5, A[4] == "against" {
    let old = try Data(contentsOf: URL(fileURLWithPath: A[5])); precondition(old.count == out.count)
    var codes = [Int](repeating: 0, count: 16), places = [Int](repeating: 0, count: 256)
    for i in 0..<out.count { let a = out[i], b = old[i]; if i % FontIndex.stride % FontIndex.one < FontIndex.codes { codes[abs(Int(a & 15) - Int(b & 15))] += 1; codes[abs(Int(a >> 4) - Int(b >> 4))] += 1 } else { places[abs(Int(a) - Int(b))] += 1 } }
    print("numbers that differ by 0, 1, 2…: \(codes.prefix(6)), positions by 0, 1, 2… hundredths: \(places.prefix(6)), more \(places.dropFirst(6).reduce(0, +))")
}
