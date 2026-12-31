import AppKit
import FastFontCore
import PDFKit
import SwiftUI

/// Everything about one family, in a window of its own. Asking again brings the same window to the front.
@MainActor
final class DetailsWindow: NSObject, NSWindowDelegate {
    private static var open: [String: DetailsWindow] = [:]
    static var present: ((NSWindow) -> Void)?
    #if DEV
    static var origin: NSPoint?
    #endif
    let window: NSWindow, details: Details, key: String

    @discardableResult static func show(_ item: BrowserItem, tab: Details.Tab? = nil, style: String? = nil) -> DetailsWindow {
        let one = open[item.id] ?? DetailsWindow(item)
        open[item.id] = one
        if let tab { one.details.tab = tab }
        if let style { one.details.chosen = style }
        if case .google(let f) = item { Task { await Trials.shared.open(f) } }
        if let present { present(one.window) } else { one.window.makeKeyAndOrderFront(nil); one.stayInFront() }
        return one
    }
    /// The click that opens it can still bring the main window forward right afterwards, and so does a second click out of habit. For a moment this one takes the front back.
    private func stayInFront() {
        let until = Date().addingTimeInterval(max(0.6, NSEvent.doubleClickInterval + 0.1))
        settling?.cancel()
        settling = Task { [weak self] in
            while Date() < until {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled, let self, self.window.isVisible, let main = MainWindow.shared.window, NSApp.isActive else { return }
                let order = NSApp.orderedWindows
                if main.isKeyWindow || (order.firstIndex(of: main) ?? .max) < (order.firstIndex(of: self.window) ?? .max), main.attachedSheet == nil { self.window.makeKeyAndOrderFront(nil) }
            }
        }
    }
    private var settling: Task<Void, Never>?
    static func isOpen(_ id: String) -> Bool { open[id] != nil }
    static func closeAll() { for w in open.values { w.window.close() } }

    private init(_ item: BrowserItem) {
        key = item.id; details = Details(item)
        window = MainWindow.kind.init(contentRect: NSRect(x: 0, y: 0, width: 860, height: 640), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = item.name; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true; window.isReleasedWhenClosed = false; window.tabbingMode = .disallowed
        let host = NSHostingView(rootView: DetailsPage(details: details).frame(minWidth: 620, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity).modifier(InColours { [weak window] in window }))
        host.sizingOptions = [.minSize, .maxSize]
        window.contentView = host
        if Place.test != nil || !window.setFrameUsingName("details") { window.setContentSize(NSSize(width: 860, height: 640)); window.center() }
        if let last = Self.open.values.map(\.window).last { window.setFrameOrigin(NSPoint(x: last.frame.minX + 24, y: last.frame.minY - 24)) }
        #if DEV
        if let o = Self.origin { window.setFrameOrigin(o) }
        #endif
        window.delegate = self
    }
    func windowWillClose(_ notification: Notification) { settling?.cancel(); if Place.test == nil { window.saveFrame(usingName: "details") }; Self.open[key] = nil }
}

@MainActor @Observable
final class Details {
    enum Tab: CaseIterable { case styles, info, text, glyphs, features, license }
    let name: String, item: BrowserItem
    var tab = Tab.styles
    /// The style that text, glyphs and features are about.
    var chosen: String?
    init(_ item: BrowserItem) {
        self.item = item; name = item.name
        if case .fonts(let e) = item, !e.isWholeFamily, e.faces.count == 1, e.family.styles.count > 1 { chosen = e.faces[0].styleKey }
    }
    /// Only here to be tried out, and not in the library.
    var isTrial: Bool { if case .google(let f) = item { item.faces.isEmpty && Trials.shared.faces[f.id] != nil } else { false } }
    /// Read anew each time, so the window follows the library.
    var styles: [FontStyle] {
        let library = Library.shared.fonts
        switch item {
        case .fonts(let e): return library.byFamily[e.family.id]?.styles ?? []
        case .google(let f): return Dictionary(grouping: isTrial ? Trials.shared.faces[f.id] ?? [] : item.faces, by: \.styleKey).values.map { FontStyle(key: $0[0].styleKey, copies: $0) }.sorted { FontFace.inOrder($0.copies[0], $1.copies[0]) }
        }
    }
    var faces: [FontFace] { let on = Library.shared.active; return styles.map { $0.best(on) } }
    var face: FontFace? { let all = faces; return all.first { $0.styleKey == chosen } ?? all.sorted { abs($0.weight - 400) < abs($1.weight - 400) }.first { !$0.traits.contains(.italic) } ?? all.first }
}

/// The whole window in the colours that were chosen for trying out fonts.
private struct InColours: ViewModifier {
    let window: () -> NSWindow?
    func body(content: Content) -> some View { content.modifier(WearsColours(colours: Stage.details.chosen, window: window)) }
}

struct DetailsPage: View {
    @Bindable var details: Details
    @Environment(\.ground) private var ground
    private var library: Library { .shared }

    var body: some View {
        let faces = details.faces
        VStack(alignment: .leading, spacing: 0) {
            head(faces).padding(.horizontal, 24).padding(.top, 38).padding(.bottom, 14)
            if faces.isEmpty { absent } else {
                if details.isTrial, case .google(let f) = details.item { TrialNote(family: f).padding(.horizontal, 24).padding(.bottom, 14) }
                HStack(spacing: 12) { Picker("Page", selection: $details.tab) {
                    Text("Styles").tag(Details.Tab.styles); Text("Information").tag(Details.Tab.info); Text("Try It").tag(Details.Tab.text); Text("Glyphs").tag(Details.Tab.glyphs); Text("Features").tag(Details.Tab.features); Text("License").tag(Details.Tab.license)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize(); Spacer(minLength: 0); ColoursButton(stage: .details) }.padding(.horizontal, 24).padding(.bottom, 12)
                Divider()
                Group {
                    switch details.tab {
                    case .styles: StylesTab(details: details)
                    case .info: InfoTab(details: details)
                    case .text: TryTab(details: details)
                    case .glyphs: GlyphsTab(details: details)
                    case .features: FeaturesTab(details: details)
                    case .license: LicenseTab(details: details)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .background { ground.ignoresSafeArea() }
        .background { Button("") { details.window?.performClose(nil) }.keyboardShortcut(.cancelAction).buttonStyle(.plain).opacity(0).accessibilityHidden(true) }
    }

    private func head(_ faces: [FontFace]) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: details.name).font(.system(size: 22, weight: .bold)).lineLimit(1).textSelection(.enabled)
                Text(note(faces)).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if FontListCoordinator.isBusy(details.item) { ProgressView().controlSize(.small) }
            else if !faces.isEmpty {
                Text("All styles").foregroundStyle(.secondary); OnSwitch(faces: faces, name: details.name, small: false)
                HStack(spacing: 0) {
                    Button { Trials.shared.kept(faces) { library.toggleFavorite($0) } } label: { symbol(library.isFavorite(faces) ? "heart.fill" : "heart") }.buttonStyle(Felt()).tip(library.isFavorite(faces) ? "Remove from Favorites" : "Add to Favorites").accessibilityLabel("Favorite")
                    Menu {
                        ForEach(library.document.collections) { c in Button(c.name) { Trials.shared.kept(faces) { library.add($0, to: c.id) } } }
                        if !library.document.collections.isEmpty { Divider() }
                        Button("New Collection…") { Trials.shared.kept(faces) { NameSheet.newCollection(with: Set($0.map(\.id))) } }
                    } label: { symbol("folder.badge.plus") }.menuStyle(.button).buttonStyle(Felt()).menuIndicator(.hidden).fixedSize().tip("Add to Collection").accessibilityLabel("Add to Collection")
                    Button { Browser.shared.compare([details.item]); MainWindow.shared.show() } label: { symbol("rectangle.split.1x2") }.buttonStyle(Felt()).tip("Compare").accessibilityLabel("Compare")
                }
            }
        }
    }
    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 32, height: 30).contentShape(.rect) }
    private func note(_ faces: [FontFace]) -> String {
        guard !faces.isEmpty else { return FontListCoordinator.note(details.item).text }
        let on = faces.filter(library.isOn).count
        return [String(localized: "\(faces.count) styles"), on == 0 ? nil : String(localized: "\(on) of \(faces.count) active"), faces.lazy.compactMap { $0.details.designer }.first].compactMap { $0 }.joined(separator: " · ")
    }
    /// A Google family that isn't on this Mac yet, or a font that has left the library.
    private var absent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if case .google(let f) = details.item {
                    if Trials.shared.loading.contains(f.id) { PartStatus("Getting all of it, so you can try it out…", .busy).font(.system(size: 12)) }
                    else if let problem = Trials.shared.problems[f.id] { HStack(spacing: 10) { PartStatus(problem, .problem); Button("Try Again") { Task { await Trials.shared.open(f) } }.controlSize(.small) }.font(.system(size: 12)) }
                    FontText(sample: .google(f), text: details.item.text(Prefs.shared.text), size: 50, lines: 4)
                    FontText(sample: .google(f), text: details.item.text("ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz 0123456789"), size: 24, lines: 4)
                    HStack(spacing: 10) {
                        Button("Download and Activate") { GoogleFonts.shared.setOn(true, [f]) }.buttonStyle(.borderedProminent)
                        Button("Download Only") { GoogleFonts.shared.download([f]) }
                        if let url = FontMenu.page(f) { Link("Open on Google Fonts", destination: url).font(.system(size: 12)).padding(.leading, 6) }
                    }
                    .disabled(GoogleFonts.shared.busy.contains(f.id))
                    GoogleFacts(family: f, width: 110)
                    if f.isVariable { VStack(alignment: .leading, spacing: 10) { Text("Axes").font(.system(size: 14, weight: .semibold)); AxisFacts(axes: f.axes.map(FontAxisMetadata.init), width: 110) } }
                } else { Text("This font isn’t in your library any more.").foregroundStyle(.secondary) }
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .overlay(alignment: .top) { Divider() }
    }
}
private extension Details { var window: NSWindow? { NSApp.keyWindow } }

/// Says that a family from Google is only borrowed, and how it can stay.
private struct TrialNote: View {
    let family: GoogleFamily
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hourglass").font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18)
            Text("Only here to try. It goes away again some time after you close this window, unless you switch it on, like it or put it into a collection.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if GoogleFonts.shared.busy.contains(family.id) { ProgressView().controlSize(.small) } else { Button("Keep") { GoogleFonts.shared.download([family]) } }
        }
        .font(.system(size: 12)).padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10).partCard()
    }
}

/// Which style a page is about.
private struct StylePicker: View {
    @Bindable var details: Details
    var body: some View {
        let faces = details.faces
        if faces.count > 1 { Picker("Style", selection: Binding { details.face?.styleKey ?? "" } set: { details.chosen = $0 }) { ForEach(faces) { Text(verbatim: $0.style).tag($0.styleKey) } }.labelsHidden().fixedSize().accessibilityLabel("Style") }
    }
}

private struct StylesTab: View {
    let details: Details
    @AppStorage("detailsStyleSize", store: Place.defaults) private var size = 34.0
    @Bindable private var prefs = Prefs.shared
    private var library: Library { .shared }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) { SampleField(text: $prefs.text); SizeSlider(value: $size, range: 20...80).frame(width: 150) }.padding(.horizontal, 24).padding(.vertical, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(details.styles, id: \.key) { s in
                        let f = s.best(library.active)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 10) {
                                Text(verbatim: f.style).font(.system(size: 13, weight: .medium)); Group { if f.health == .valid { Text(verbatim: note(s, f)).foregroundStyle(.secondary) } else { PartStatus(note(s, f), .problem) } }.font(.system(size: 11.5)).lineLimit(1)
                                Spacer(minLength: 8)
                                Button { QuickLook.show(f) } label: { Image(systemName: "eye").foregroundStyle(.secondary).frame(width: 30, height: 26).contentShape(.rect) }.buttonStyle(Felt()).tip("Show large").accessibilityLabel("Show \(f.style) large")
                                OnSwitch(faces: [f], name: f.fullName)
                            }
                            FontLine(sample: .face(f), text: prefs.text, size: size).frame(height: size * 1.55)
                        }
                        .padding(.vertical, 10).overlay(alignment: .bottom) { Divider() }.contentShape(.rect)
                        .contextMenu { Button("Compare") { Browser.shared.compare([f]); MainWindow.shared.show() }; Button("Try It") { details.chosen = f.styleKey; details.tab = .text }; Divider(); Button("Show in Finder") { library.reveal([f]) }; Button("Copy Path") { library.copyPath([f]) }; Button("Copy Files to Downloads") { library.copyFiles([f]) } }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
            }
        }
    }
    private func note(_ s: FontStyle, _ f: FontFace) -> String {
        if f.health == .broken { return String(localized: "Damaged file") }
        if f.health == .missing { return String(localized: "File is gone, still active") }
        let source = library.document.sources.first { $0.id == f.sourceID }?.name
        return [f.format, f.glyphCount > 0 ? String(localized: "\(f.glyphCount) glyphs") : nil, s.copies.count > 1 ? String(localized: "\(s.copies.count) copies") : nil, source].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct InfoTab: View {
    let details: Details
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                StylePicker(details: details)
                if let f = details.face { Facts(face: f, all: true, width: 120) }
                if case .google(let f) = details.item { VStack(alignment: .leading, spacing: 10) { Text(verbatim: "Google Fonts").font(.system(size: 14, weight: .semibold)); GoogleFacts(family: f, width: 120) } }
                let groups = Library.shared.groups(holding: details.faces)
                if !groups.isEmpty { Fact("On because of", groups.formatted(.list(type: .and)), width: 120) }
                if !details.isTrial { VStack(alignment: .leading, spacing: 10) { Text("Files").font(.system(size: 14, weight: .semibold)); Places(faces: files, details: true) } }
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
    private var files: [FontFace] { var seen = Set<String>(); return details.styles.flatMap(\.copies).filter { seen.insert($0.fileID).inserted } }
}

private struct TryTab: View {
    let details: Details
    @AppStorage("trySize", store: Place.defaults) private var size = 56.0
    @State private var text = Prefs.shared.text
    @State private var axes: [Int: Double] = [:]
    @State private var font: NSFont?
    var body: some View {
        let face = details.face
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                StylePicker(details: details)
                Menu("Text") { ForEach(Prefs.shared.texts) { t in Button(t.name) { text = t.text } } }.fixedSize()
                SizeSlider(value: $size, range: 12...240).frame(maxWidth: 240)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
            if let face, !face.axes.isEmpty {
                Flow(gap: 14) {
                    ForEach(face.axes, id: \.identifier) { a in
                        HStack(spacing: 8) {
                            Text(verbatim: AxisFacts.name(a)).foregroundStyle(.secondary).lineLimit(1)
                            Slider(value: Binding { value(a) } set: { axes[a.identifier] = $0 }, in: a.minimum...max(a.maximum, a.minimum + 0.001)) { Text(verbatim: AxisFacts.name(a)) }.labelsHidden().controlSize(.small).frame(width: 130)
                            Text(value(a).formatted(.number.precision(.fractionLength(a.maximum - a.minimum <= 10 ? 1 : 0)))).monospacedDigit().frame(width: 38, alignment: .leading)
                        }
                    }
                    if !axes.isEmpty { Button("Reset") { axes = [:] }.controlSize(.small) }
                }
                .font(.system(size: 12)).padding(.horizontal, 24).padding(.bottom, 12)
            }
            Divider()
            if let font { TryText(text: $text, font: font) } else { Spacer() }
        }
        .task(id: Key(id: face?.id, size: size, axes: axes)) { if let face, let new = await Loaded.font(face, size: size, axes: axes), !Task.isCancelled { font = new } }
        .onChange(of: face?.id) { axes = [:] }
    }
    /// A style such as Regular or Bold has a place of its own on the axes, and the optical size follows the size of the text. The font that is drawn knows both.
    private func value(_ a: FontAxisMetadata) -> Double { axes[a.identifier] ?? font.flatMap { Loaded.position($0)[a.identifier] } ?? a.defaultValue }
    private struct Key: Hashable { let id: String?, size: Double, axes: [Int: Double] }
}
private struct TryText: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    @Environment(\.ink) private var ink
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(_ t: Binding<String>) { text = t }
        func textDidChange(_ n: Notification) { if let v = n.object as? NSTextView { text.wrappedValue = v.string } }
    }
    func makeCoordinator() -> Coordinator { Coordinator($text) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView(), v = scroll.documentView as! NSTextView
        v.delegate = context.coordinator; v.isRichText = false; v.allowsUndo = true; v.usesFontPanel = false; v.drawsBackground = false; v.textContainerInset = NSSize(width: 18, height: 18); v.alignment = .natural
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticSpellingCorrectionEnabled = false; v.isContinuousSpellCheckingEnabled = false; v.textColor = .labelColor; v.string = text; v.font = font
        v.setAccessibilityLabel(String(localized: "Sample text"))
        scroll.drawsBackground = false
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let v = scroll.documentView as! NSTextView
        context.coordinator.text = $text
        if v.string != text { v.string = text }
        if v.font != font { v.font = font }
        if v.textColor != ink { v.textColor = ink; v.insertionPointColor = ink; v.selectedTextAttributes = ink == .labelColor ? [.backgroundColor: NSColor.selectedTextBackgroundColor] : [.backgroundColor: ink.withAlphaComponent(0.22)] }
    }
}

// MARK: - Glyphs

/// Which character belongs to which glyph, and the glyphs' names.
private struct GlyphMap: @unchecked Sendable {
    let font: CTFont, count: Int, letters: [CGGlyph: UnicodeScalar]
    static func of(_ face: FontFace) -> GlyphMap? {
        guard let d = FontRenderer.descriptor(face) else { return nil }
        let font = CTFontCreateWithFontDescriptor(d, 40, nil), set = CTFontCopyCharacterSet(font) as CharacterSet
        var letters: [CGGlyph: UnicodeScalar] = [:]
        for plane in 0...16 as ClosedRange<UInt8> where set.hasMember(inPlane: plane) {
            for value in UInt32(plane) << 16..<(UInt32(plane) + 1) << 16 {
                guard let s = UnicodeScalar(value), set.contains(s) else { continue }
                var units = Array(String(s).utf16), glyphs = [CGGlyph](repeating: 0, count: units.count)
                if CTFontGetGlyphsForCharacters(font, &units, &glyphs, units.count), glyphs[0] != 0, letters[glyphs[0]] == nil { letters[glyphs[0]] = s }
            }
            if Task.isCancelled { return nil }
        }
        return GlyphMap(font: font, count: CTFontGetGlyphCount(font), letters: letters)
    }
    func name(_ g: CGGlyph) -> String { CTFontCopyNameForGlyph(font, g) as String? ?? "" }
    /// A character, a code such as U+00E9, a number, or part of a glyph's name.
    func find(_ text: String) -> [CGGlyph] {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return (0..<count).map { CGGlyph($0) } }
        func by(_ s: UnicodeScalar?) -> [CGGlyph] { s.map { s in letters.filter { $0.value == s }.map(\.key) } ?? [] }
        if t.unicodeScalars.count == 1, !(t.first?.isNumber ?? false) { return by(t.unicodeScalars.first) }
        let low = t.lowercased()
        for start in ["u+", "0x", "\\u"] where low.hasPrefix(start) { return UInt32(low.dropFirst(2), radix: 16).map { by(UnicodeScalar($0)) } ?? [] }
        if let n = Int(t) { return (n < count ? [CGGlyph(n)] : []) + (t.count == 1 ? by(t.unicodeScalars.first) : []) }
        return (0..<count).map { CGGlyph($0) }.filter { name($0).lowercased().contains(low) }
    }
}

private struct GlyphsTab: View {
    let details: Details
    @AppStorage("glyphSize", store: Place.defaults) private var size = 38.0
    @State private var map: GlyphMap?
    @State private var text = ""
    @State private var shown: [CGGlyph] = []
    @State private var picked: CGGlyph?
    @State private var isReady = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                StylePicker(details: details)
                TextField("Letter, name or U+00E9", text: $text).textFieldStyle(.roundedBorder).multilineTextAlignment(.leading).frame(maxWidth: 230)
                SizeSlider(value: $size, range: 24...72).frame(width: 130)
                Spacer(minLength: 8)
                if map != nil { Text("\(shown.count) glyphs").foregroundStyle(.secondary).monospacedDigit() }
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
            Divider()
            if let map {
                if shown.isEmpty, isReady { Text("Nothing found").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } else { GlyphGrid(map: map, glyphs: shown, size: size, picked: $picked) }
                if let g = picked {
                    Divider()
                    HStack(spacing: 14) {
                        Text(verbatim: map.name(g)).textSelection(.enabled); Text("Number \(Int(g))").foregroundStyle(.secondary)
                        if let s = map.letters[g] {
                            Text(verbatim: String(format: "U+%04X", s.value)).foregroundStyle(.secondary).textSelection(.enabled); Text(verbatim: s.properties.name?.capitalized ?? "").foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 8)
                            Button("Copy Character") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(String(s), forType: .string) }.controlSize(.small)
                        } else { Spacer(minLength: 0) }
                    }
                    .font(.system(size: 12)).padding(.horizontal, 24).frame(height: 40)
                }
            } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: details.face?.id) {
            guard let face = details.face else { return }
            isReady = false; picked = nil
            let new = await Task.detached(priority: .userInitiated) { GlyphMap.of(face) }.value
            if !Task.isCancelled { map = new; await search() }
        }
        .task(id: text) { try? await Task.sleep(for: .milliseconds(150)); if !Task.isCancelled { await search() } }
    }
    private func search() async {
        guard let map else { return }
        let words = text, found = await Task.detached(priority: .userInitiated) { map.find(words) }.value
        if !Task.isCancelled { shown = found; isReady = true; if let p = picked, !found.contains(p) { picked = nil } }
    }
}

/// Draws only the glyphs in sight, however many a font has.
private struct GlyphGrid: NSViewRepresentable {
    let map: GlyphMap, glyphs: [CGGlyph], size: Double
    @Binding var picked: CGGlyph?
    @Environment(\.ink) private var ink
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(), view = Board()
        view.autoresizingMask = [.width]; scroll.documentView = view; scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.contentView.drawsBackground = false
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let v = scroll.documentView as! Board, binding = $picked
        v.pick = { binding.wrappedValue = $0 }
        v.set(map, glyphs, size, picked)
        v.ink = ink
    }

    final class Board: NSView {
        private var map: GlyphMap?, glyphs: [CGGlyph] = [], size = 38.0, picked: CGGlyph?
        var pick: ((CGGlyph?) -> Void)?
        var ink = NSColor.labelColor { didSet { if ink != oldValue { needsDisplay = true } } }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        func set(_ map: GlyphMap, _ glyphs: [CGGlyph], _ size: Double, _ picked: CGGlyph?) {
            let isNew = self.map?.font !== map.font || self.glyphs != glyphs
            guard isNew || size != self.size || picked != self.picked else { return }
            self.map = map; self.glyphs = glyphs; self.size = size; self.picked = picked
            fit(); needsDisplay = true
            if isNew { scroll(.zero) }
        }
        private let edge: CGFloat = 20
        private var cell: CGFloat { size * 1.7 + 12 }
        private var columns: Int { max(1, Int((bounds.width - edge * 2) / cell)) }
        private var wide: CGFloat { (bounds.width - edge * 2) / CGFloat(columns) }
        private func fit() {
            let high = max(ceil(CGFloat(glyphs.count) / CGFloat(columns)) * cell + edge * 2, enclosingScrollView?.contentSize.height ?? 0)
            if abs(frame.height - high) > 0.5 { super.setFrameSize(NSSize(width: frame.width, height: high)) }
        }
        override func setFrameSize(_ new: NSSize) { super.setFrameSize(new); fit(); needsDisplay = true }
        private func rect(_ i: Int) -> NSRect { NSRect(x: edge + CGFloat(i % columns) * wide, y: edge + CGFloat(i / columns) * cell, width: wide, height: cell) }
        override func draw(_ dirty: NSRect) {
            guard let map, !glyphs.isEmpty, let c = NSGraphicsContext.current?.cgContext else { return }
            let font = CTFontCreateCopyWithAttributes(map.font, size, nil, nil), first = max(0, Int((dirty.minY - edge) / cell)) * columns, last = min(glyphs.count, (Int((dirty.maxY - edge) / cell) + 1) * columns)
            guard first < last else { return }
            let up = CTFontGetAscent(font), down = CTFontGetDescent(font)
            for i in first..<last {
                var g = glyphs[i], r = rect(i).insetBy(dx: 3, dy: 3), way = CGSize.zero
                if g == picked { ink.withAlphaComponent(0.12).setFill(); NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill() }
                CTFontGetAdvancesForGlyphs(font, .horizontal, &g, &way, 1)
                r = r.insetBy(dx: 2, dy: 2)
                c.saveGState(); c.clip(to: r); c.textMatrix = .identity
                c.translateBy(x: r.midX - way.width / 2, y: r.midY + (up - down) / 2); c.scaleBy(x: 1, y: -1)
                c.setFillColor(ink.cgColor)
                var at = CGPoint.zero
                CTFontDrawGlyphs(font, &g, &at, 1, c)
                c.restoreGState()
            }
        }
        private func hit(_ e: NSEvent) -> Int? { let p = convert(e.locationInWindow, from: nil); guard p.x > edge, p.y > edge, p.x < bounds.width - edge else { return nil }; let i = Int((p.y - edge) / cell) * columns + min(columns - 1, Int((p.x - edge) / wide)); return glyphs.indices.contains(i) ? i : nil }
        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); pick?(hit(event).map { glyphs[$0] }) }
        override func keyDown(with event: NSEvent) {
            guard let p = picked, let at = glyphs.firstIndex(of: p), let step = [123: -1, 124: 1, 125: columns, 126: -columns][Int(event.keyCode)], glyphs.indices.contains(at + step) else { super.keyDown(with: event); return }
            pick?(glyphs[at + step]); scrollToVisible(rect(at + step))
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityLabel() -> String? { String(localized: "\(glyphs.count) glyphs") }
    }
}

// MARK: - Features and licence

private struct FeaturesTab: View {
    let details: Details
    @State private var features: [String] = []
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                StylePicker(details: details)
                if let f = details.face {
                    if !f.axes.isEmpty { part("Axes") { AxisFacts(axes: f.axes, width: 140) } }
                    if !features.isEmpty { part("Typography") { tags(features) } }
                    part("Scripts") { if f.scripts.isEmpty { none } else { tags(f.scripts.map(FilterWords.script)) } }
                    part("Tables in the File") { if f.tables.isEmpty { none } else { tags(f.tables) } }
                }
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task(id: details.face?.id) {
            guard let f = details.face else { return }
            let new = await Task.detached { () -> [String] in
                guard let d = FontRenderer.descriptor(f), let list = CTFontCopyFeatures(CTFontCreateWithFontDescriptor(d, 12, nil)) as? [[CFString: Any]] else { return [] }
                var seen = Set<String>()
                return list.compactMap { $0[kCTFontFeatureTypeNameKey] as? String }.filter { seen.insert($0).inserted }
            }.value
            if !Task.isCancelled { features = new }
        }
    }
    private var none: some View { Text("Nothing known").foregroundStyle(.secondary) }
    private func part(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View { VStack(alignment: .leading, spacing: 10) { Text(title).font(.system(size: 14, weight: .semibold)); content() }.font(.system(size: 12)) }
    private func tags(_ names: [String]) -> some View { Flow { ForEach(names, id: \.self) { Text(verbatim: $0).textSelection(.enabled).padding(.horizontal, 9).padding(.vertical, 4).background(.primary.opacity(0.07), in: .capsule) } } }
}

private struct LicenseTab: View {
    let details: Details
    struct Found: Sendable { let url: URL?, text: String }
    @State private var found: Found?
    @State private var isReady = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let found, let f = details.face {
                    LicenceFact(face: f, width: 0)
                    if let url = found.url { HStack(spacing: 10) { Text(verbatim: url.lastPathComponent).font(.system(size: 14, weight: .semibold)); Button("Open") { NSWorkspace.shared.open(url) }.controlSize(.small); Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.controlSize(.small) } } else { Text("From the font file").font(.system(size: 14, weight: .semibold)) }
                    Text(verbatim: found.text).font(.system(size: 12)).textSelection(.enabled).frame(maxWidth: 640, alignment: .leading)
                } else if isReady { Text("No license found").font(.system(size: 14, weight: .semibold)); Text("There is no license file beside the font and none in the font itself. Ask whoever you got it from what you may use it for.").foregroundStyle(.secondary); if let f = details.face { Button("Search the Web") { LicenceFact.search(f) } } }
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task(id: details.face?.id) {
            guard let f = details.face else { return }
            let root = Library.shared.document.sources.first { $0.id == f.sourceID }?.rootURL
            let new = await Task.detached(priority: .userInitiated) { Self.find(f, root) }.value
            if !Task.isCancelled { found = new; isReady = true }
        }
    }
    /// The nearest licence file, from the font's folder up to the one that was added. Otherwise what the font says itself.
    nonisolated static func find(_ face: FontFace, _ root: URL?) -> Found? {
        let names = ["LICENSE", "LICENCE", "OFL", "COPYING", "COPYRIGHT", "NOTICE", "EULA"], kinds = ["", "txt", "md", "rtf", "pdf", "html", "htm"], fm = FileManager.default
        var folder = face.url.deletingLastPathComponent().standardizedFileURL
        let top = root?.standardizedFileURL.path ?? folder.path
        while folder.path == top || folder.path.hasPrefix(top + "/") {
            let files = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
            for file in files where kinds.contains(file.pathExtension.lowercased()) && names.contains(where: { file.deletingPathExtension().lastPathComponent.uppercased().contains($0) }) {
                if let text = read(file), !text.isEmpty { return Found(url: file, text: text) }
            }
            if folder.path == top { break }
            folder.deleteLastPathComponent()
        }
        let d = face.details, own = [d.license, d.licenseURL, d.copyright].compactMap { $0 }.joined(separator: "\n\n")
        return own.isEmpty ? nil : Found(url: nil, text: own)
    }
    nonisolated private static func read(_ url: URL) -> String? {
        if url.pathExtension.lowercased() == "pdf" { return PDFDocument(url: url)?.string }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 2 << 20, let data = try? Data(contentsOf: url) else { return nil }
        if url.pathExtension.lowercased() == "rtf" { return NSAttributedString(rtf: data, documentAttributes: nil)?.string }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }
}
