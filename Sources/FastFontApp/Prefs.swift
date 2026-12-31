import AppKit
import FastFontCore
import SwiftUI

/// A folder for tests: with FASTFONT_TEST set, nothing of the real library, its settings or active fonts is touched.
enum Place {
    static let test = ProcessInfo.processInfo.environment["FASTFONT_TEST"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static let defaults: UserDefaults = test.map { UserDefaults(suiteName: "fastfont.test." + $0.lastPathComponent)! } ?? .standard
    static let data = test?.appendingPathComponent("Data") ?? LibraryStore.usualFolder
    static let cache = test?.appendingPathComponent("Cache") ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ch.fastfont.FastFont")
    private static let home = test ?? FileManager.default.homeDirectoryForCurrentUser
    static let activation = home.appendingPathComponent("Library/Fonts/FastFont", isDirectory: true)
    static let providers = test?.appendingPathComponent("Providers", isDirectory: true) ?? home.appendingPathComponent("Library/Application Support/FastFont/Providers", isDirectory: true)
    /// For someone whose first fonts come out of a download.
    static let fonts = home.appendingPathComponent("Fonts", isDirectory: true)
    static let downloads = home.appendingPathComponent("Downloads/FastFont", isDirectory: true)
}

struct SampleText: Hashable, Identifiable {
    let name: String, text: String
    var id: String { name }
    static let builtIn = [
        SampleText(name: String(localized: "Quick Brown Fox"), text: String(localized: "The quick brown fox jumps over the lazy dog")),
        SampleText(name: String(localized: "Alphabet"), text: "ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz"),
        SampleText(name: "Hamburgefontsiv", text: "Hamburgefontsiv"),
        SampleText(name: String(localized: "Numbers and Signs"), text: "0123456789 !?.,:;()[]{} @#%&"),
        SampleText(name: String(localized: "Design Sample"), text: "Sphinx of black quartz, judge my vow"),
    ]
}

/// All settings. The names in the defaults are the ones older versions used, so nothing has to be set again.
@MainActor @Observable
final class Prefs {
    static let shared = Prefs()
    enum Look: String, CaseIterable { case system, light, dark }
    enum Mode: String { case grid, list }
    enum DoubleClick: String { case details, activate, compare }

    @ObservationIgnored private let d = Place.defaults
    var look: Look { didSet { d.set(look.rawValue, forKey: "appearance"); applyLook() } }
    var activationFolder: URL { didSet { d.set(activationFolder.path, forKey: "activationDirectory") } }
    var providerFolder: URL { didSet { d.set(providerFolder.path, forKey: "providerDirectory") } }
    var downloadsFolder: URL { didSet { d.set(downloadsFolder.path, forKey: "downloadsDirectory") } }
    var size: Double { didSet { d.set(size, forKey: "previewSize") } }
    var warnAbove: Int { didSet { d.set(warnAbove, forKey: "activationWarningThreshold") } }
    var byFamily: Bool { didSet { d.set(byFamily, forKey: "groupByFamily") } }
    var googleKey: String { didSet { d.set(googleKey, forKey: "googleFontsAPIKey") } }
    var variableFiles: Bool { didSet { d.set(variableFiles, forKey: "googleVariableFiles") } }
    var text: String { didSet { d.set(text, forKey: "previewText") } }
    var mode: Mode { didSet { d.set(mode.rawValue, forKey: "browserMode") } }
    var ownTexts: [String: String] { didSet { d.set(try? JSONEncoder().encode(ownTexts), forKey: "customSpecimens") } }
    var showsInspector: Bool { didSet { d.set(!showsInspector, forKey: "inspectorHidden") } }
    var inspectorWidth: Double { didSet { d.set(inspectorWidth, forKey: "inspectorWidth") } }
    /// Added fonts get clean names, and of several versions this one is taken.
    var tidyFonts: Bool { didSet { d.set(!tidyFonts, forKey: "addsFontsAsTheyAre") } }
    var fontVersion: FontImport.Version { didSet { d.set(fontVersion.rawValue, forKey: "addsFontVersion") } }
    var doubleClick: DoubleClick { didSet { d.set(doubleClick.rawValue, forKey: "doubleClick") } }
    /// The page at the start: a name from `Browser.named`, or "last".
    var startsWith: String { didSet { d.set(startsWith, forKey: "startsWith") } }
    /// Closing the window closes FastFont.
    var quitsWithWindow: Bool { didSet { d.set(!quitsWithWindow, forKey: "staysOpenWithoutWindow") } }

    static let sizes = 16.0...96.0
    private init() {
        func folder(_ key: String, _ usual: URL) -> URL { Place.defaults.string(forKey: key).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? usual }
        look = Look(rawValue: d.string(forKey: "appearance") ?? "") ?? .system
        activationFolder = folder("activationDirectory", Place.activation); providerFolder = folder("providerDirectory", Place.providers); downloadsFolder = folder("downloadsDirectory", Place.downloads)
        size = min(max(d.object(forKey: "previewSize") as? Double ?? 32, Self.sizes.lowerBound), Self.sizes.upperBound)
        warnAbove = max(1, d.object(forKey: "activationWarningThreshold") as? Int ?? 100)
        byFamily = d.object(forKey: "groupByFamily") as? Bool ?? true
        googleKey = d.string(forKey: "googleFontsAPIKey") ?? ""
        variableFiles = d.object(forKey: "googleVariableFiles") as? Bool ?? true
        let kept = d.string(forKey: "previewText") ?? ""
        text = kept.isEmpty ? SampleText.builtIn[0].text : kept
        mode = Mode(rawValue: d.string(forKey: "browserMode") ?? "") ?? .grid
        ownTexts = d.data(forKey: "customSpecimens").flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        showsInspector = !d.bool(forKey: "inspectorHidden")
        inspectorWidth = d.object(forKey: "inspectorWidth") as? Double ?? 310
        tidyFonts = !d.bool(forKey: "addsFontsAsTheyAre")
        fontVersion = FontImport.Version(rawValue: d.string(forKey: "addsFontVersion") ?? "") ?? .variable
        doubleClick = DoubleClick(rawValue: d.string(forKey: "doubleClick") ?? "") ?? .details
        startsWith = d.string(forKey: "startsWith") ?? "all"
        quitsWithWindow = !d.bool(forKey: "staysOpenWithoutWindow")
    }
    var texts: [SampleText] { SampleText.builtIn + ownTexts.keys.sorted().map { SampleText(name: $0, text: ownTexts[$0]!) } }
    func applyLook() { NSApp.appearance = look == .system ? nil : NSAppearance(named: look == .dark ? .darkAqua : .aqua) }
}
