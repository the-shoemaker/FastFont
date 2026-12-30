@testable import FastFontCore
import CoreText
import Foundation

try fm.createDirectory(at: root, withIntermediateDirectories: true)
if let copy = env["FASTFONT_MEASURE"] { try await measure(URL(fileURLWithPath: copy)); finish() }

try checkClaims()
try await checkScanner()
try await checkStore()
try await checkSearch()
try await checkActivation()
try await checkGoogle()
try await checkRenderer()
if env["FASTFONT_LIVE"] == "1" { try await checkLive() }
print("\(passed) checks passed")
finish()
