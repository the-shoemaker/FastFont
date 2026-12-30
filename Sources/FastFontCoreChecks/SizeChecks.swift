@testable import FastFontCore
import Foundation

func checkSizes() throws {
    let home = root.appendingPathComponent("Sizes"), a = home.appendingPathComponent("A"), b = a.appendingPathComponent("Inner"), google = a.appendingPathComponent("Google")
    func write(_ count: Int, _ to: URL) throws { try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(repeating: 7, count: count).write(to: to) }
    try write(1000, a.appendingPathComponent("one.ttf")); try write(5000, b.appendingPathComponent("deep/two.ttf")); try write(300, b.appendingPathComponent("three.txt")); try write(9000, google.appendingPathComponent("four.ttf"))
    try fm.createSymbolicLink(at: a.appendingPathComponent("link"), withDestinationURL: google)
    let all = FolderSize.of(a), some = FolderSize.of(a, without: [google])
    check(all?.bytes == 15300 && all?.files == 4, "a folder with everything in it, links left out: \(all?.bytes ?? -1)")
    check(all?.parts.map(\.name) == ["Google", "Inner", nil] && all?["Inner"] == 5300, "the largest first, files outside of folders together")
    check(some?.bytes == 6300 && some?["Google"] == 0, "without what is counted somewhere else")
    check(FolderSize.of(home.appendingPathComponent("nowhere")) == nil, "a folder that isn't there has no size")
    let link = home.appendingPathComponent("Link"); try fm.createSymbolicLink(at: link, withDestinationURL: a)
    check(FolderSize.of(link)?.bytes == 15300, "a folder behind a link")
    check(FolderSize.outermost([b, a, link, home.appendingPathComponent("AB")]).map(\.lastPathComponent).sorted() == ["A", "AB"], "folders inside another one count once")
}
