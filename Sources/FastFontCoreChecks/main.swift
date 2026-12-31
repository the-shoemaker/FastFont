@testable import FastFontCore
import CoreText
import Foundation

try fm.createDirectory(at: root, withIntermediateDirectories: true)
if let copy = env["FASTFONT_MEASURE"] { try await measure(URL(fileURLWithPath: copy)); finish() }
// What would become of a download, without copying anything.
if let file = env["FASTFONT_IMPORT"] {
    let clock = ContinuousClock.now, found = await FontImport.look(at: [URL(fileURLWithPath: file)], temp: root.appendingPathComponent("temp"))
    print("\(ms(clock.duration(to: .now))), \(found.webFonts) web, \(found.damaged) damaged, locked \(found.locked), unreadable \(found.unreadable), versions \(found.versions.map(\.rawValue))")
    for f in found.families { print(" ", f.name, f.files.count, f.papers.map(\.lastPathComponent)) }
    for v in found.versions.map(Optional.some) + [nil] { let files = found.chosen(v); print("\(v?.rawValue ?? "all"): \(files.count)"); for s in found.steps(files, tidy: true, into: root).prefix(60) { print("   ", s.to, " <- ", s.from.lastPathComponent) } }
    finish()
}

try checkClaims()
try await checkScanner()
try await checkStore()
try await checkSearch()
try await checkActivation()
try await checkGoogle()
try await checkRenderer()
try checkSizes()
try await checkImport()
try await checkOthers()
try await checkMerge()
try await checkLicences()
try await checkFinder()
if env["FASTFONT_LIVE"] == "1" { try await checkLive() }
print("\(passed) checks passed")
finish()
