import AppKit
import FastFontCore
import SwiftUI

/// A label and its value, both starting at the left, so a column of them reads like a table.
struct Fact: View {
    let label: LocalizedStringKey, value: String, width: CGFloat
    init(_ label: LocalizedStringKey, _ value: String, width: CGFloat = 92) { self.label = label; self.value = value; self.width = width }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).foregroundStyle(.secondary).frame(width: width, alignment: .leading)
            Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
        }
        .font(.system(size: 12)).accessibilityElement(children: .combine)
    }
}

struct Facts: View {
    let face: FontFace
    var all = false, width: CGFloat = 92
    var body: some View {
        let d = face.details
        VStack(alignment: .leading, spacing: 7) {
            Fact("Style", face.style, width: width)
            if all { Fact("Full Name", face.fullName, width: width) }
            if let n = face.postScriptName { Fact("PostScript", n, width: width) }
            Fact("Format", face.format + (face.isVariable ? ", " + String(localized: "Variable") : ""), width: width)
            if face.glyphCount > 0 { Fact("Glyphs", face.glyphCount.formatted(), width: width) }
            if !face.scripts.isEmpty { Fact("Scripts", face.scripts.map(FilterWords.script).joined(separator: ", "), width: width) }
            if let v = d.version { Fact("Version", v, width: width) }
            if let v = d.designer { Fact("Designer", v, width: width) }
            if let v = d.manufacturer { Fact("Maker", v, width: width) }
            LicenceFact(face: face, width: width)
            if all {
                if let v = d.about { Fact("About", v, width: width) }
                if let v = d.copyright { Fact("Copyright", v, width: width) }
                if let v = d.trademark { Fact("Trademark", v, width: width) }
                if let v = d.license { Fact("License Text", v, width: width) }
                link("Designer’s Page", d.designerURL); link("Maker’s Page", d.vendorURL); link("License Page", d.licenseURL)
            }
            if let day = face.added { Fact("Added", PartDate.day(day), width: width) }
        }
    }
    @ViewBuilder private func link(_ label: LocalizedStringKey, _ text: String?) -> some View {
        if let text, let url = URL(string: text.contains("://") ? text : "https://" + text), ["http", "https"].contains(url.scheme ?? "") {
            HStack(alignment: .firstTextBaseline, spacing: 10) { Text(label).foregroundStyle(.secondary).frame(width: width, alignment: .leading); Link(text, destination: url).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }.font(.system(size: 12))
        }
    }
}

/// Which kind of licence it is, and a way to find it when there is none.
struct LicenceFact: View {
    let face: FontFace, width: CGFloat
    @State private var kind: FontLicence?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if width > 0 { Text("License").foregroundStyle(.secondary).frame(width: width, alignment: .leading) }
            if let kind {
                Text(FilterWords.licence(kind)).fontWeight(width > 0 ? .regular : .semibold)
                if kind == .none { Button("Search the Web") { Self.search(face) }.buttonStyle(.link) }
            } else { Text(verbatim: " ") }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .task(id: face.id) { let f = face, new = await Task.detached(priority: .userInitiated) { f.licence }.value; if !Task.isCancelled { kind = new } }
    }
    static func search(_ face: FontFace) {
        var u = URLComponents(string: "https://www.google.com/search")!
        u.queryItems = [URLQueryItem(name: "q", value: "\(face.family) font license")]
        if let url = u.url { NSWorkspace.shared.open(url) }
    }
}

struct GoogleFacts: View {
    let family: GoogleFamily
    var width: CGFloat = 92
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Fact("Category", GoogleFonts.category(family.category), width: width)
            if !family.designers.isEmpty { Fact("Designer", family.designers.joined(separator: ", "), width: width) }
            Fact("Styles", "\(family.styles.count)", width: width)
            Fact("Scripts", family.scripts.filter { $0 != "menu" }.map(GoogleFonts.script).joined(separator: ", "), width: width)
            if family.popularity < 100_000 { Fact("Popularity", String(localized: "Number \(family.popularity) of \(GoogleFonts.shared.families.count)"), width: width) }
            if let day = PartDate.from(family.changed) { Fact("Changed", PartDate.day(day), width: width) }
        }
    }
}

/// What can be changed in a variable font, and how far.
struct AxisFacts: View {
    let axes: [FontAxisMetadata]
    var width: CGFloat = 92
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(axes, id: \.identifier) { a in
                Fact("\(Self.name(a))", String(localized: "\(Self.number(a.minimum)) to \(Self.number(a.maximum)), default \(Self.number(a.defaultValue))"), width: width).tip(Text(verbatim: a.tag))
            }
        }
    }
    static func number(_ n: Double) -> String { n.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
    /// Common axes in the user's language, others as the font calls them.
    static func name(_ a: FontAxisMetadata) -> String {
        switch a.tag { case "wght": String(localized: "Weight"); case "wdth": String(localized: "Width"); case "slnt": String(localized: "Slant"); case "ital": String(localized: "Italic"); case "opsz": String(localized: "Optical size"); default: a.name }
    }
}

/// Where the files are. A click shows them in the Finder.
struct Places: View {
    let faces: [FontFace]
    var details = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(faces) { f in
                Button { Library.shared.reveal([f]) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: f.health == .missing ? "questionmark.folder" : "folder").foregroundStyle(.secondary).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: (f.path as NSString).abbreviatingWithTildeInPath).multilineTextAlignment(.leading).lineLimit(details ? nil : 3).truncationMode(.middle)
                            if details { Text(verbatim: [Library.shared.isOn(f) ? String(localized: "Active") : nil, f.size > 0 ? ByteCountFormatter.string(fromByteCount: f.size, countStyle: .file) : nil, f.modified > 0 ? PartDate.day(Date(timeIntervalSinceReferenceDate: f.modified)) : nil].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 12)).contentShape(.rect)
                }
                .buttonStyle(.plain).tip("Show in Finder").contextMenu { Button("Show in Finder") { Library.shared.reveal([f]) }; Button("Copy Path") { Library.shared.copyPath([f]) } }
            }
        }
    }
}

/// On or off, for some fonts together.
struct OnSwitch: View {
    let faces: [FontFace], name: String
    var small = true
    var body: some View {
        let state = Library.shared.state(faces)
        Toggle(isOn: Binding { state == .on } set: { on in Trials.shared.kept(faces) { Library.shared.setOn(on, $0) } }) { Text("\(name) active") }.toggleStyle(.switch).controlSize(small ? .mini : .small).labelsHidden()
    }
}

/// The part of the window that tells more about the chosen fonts.
struct Inspector: View {
    private var browser: Browser { .shared }
    private var library: Library { .shared }

    var body: some View {
        let items = browser.selected
        Group {
            if items.count == 1 { one(items[0]) } else if items.isEmpty { empty } else { many(items) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nothing selected").font(.system(size: 15, weight: .semibold))
            Text("Click a font to see its styles, information and files. The space bar shows it large.").foregroundStyle(.secondary)
        }
        .font(.system(size: 12)).padding(18)
    }

    private func one(_ item: BrowserItem) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    head(item)
                    FontText(sample: item.sample, text: item.text("Aa Bb Cc Dd Ee Ff Gg Hh Ii Jj Kk Ll Mm Nn Oo Pp Qq Rr Ss Tt Uu Vv Ww Xx Yy Zz 0123456789"), size: 24, lines: 7)
                    let axes = Self.axes(item)
                    if !axes.isEmpty { section("Axes", action: ("Try It", { DetailsWindow.show(item, tab: .text) })) { AxisFacts(axes: axes) } }
                    switch item {
                    case .fonts(let e): own(e)
                    case .google(let f): if item.faces.isEmpty { section("Information") { GoogleFacts(family: f) } } else { styles(item.faces, of: item); section("Information") { GoogleFacts(family: f) }; section("Files") { Places(faces: files(item.faces)) } }
                    }
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .softTop().id(item.id)
            foot([item])
        }
    }
    /// Of the files on this Mac, as they know the names. Otherwise what Google says.
    static func axes(_ item: BrowserItem) -> [FontAxisMetadata] {
        let own = FontAxisMetadata.together(item.faces.lazy.map(\.axes))
        if own.isEmpty, case .google(let f) = item { return f.axes.map(FontAxisMetadata.init) }
        return own
    }
    private func head(_ item: BrowserItem) -> some View {
        let faces = item.faces, info = FontListCoordinator.note(item), groups = library.groups(holding: faces)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.name).font(.system(size: 17, weight: .bold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Group { if info.isProblem { PartStatus(info.text, .problem) } else { Text(info.text).foregroundStyle(.secondary) } }.font(.system(size: 12))
            }
            HStack(spacing: 8) {
                if FontListCoordinator.isBusy(item) {
                    ProgressView().controlSize(.small)
                    if case .google(let f) = item { Button("Stop") { GoogleFonts.shared.stop(f) }.controlSize(.small) }
                } else {
                    Toggle(isOn: Binding { FontListCoordinator.state(item) == .on } set: { browser.setOn($0, [item]) }) { Text("Active") }.toggleStyle(.switch).controlSize(.small)
                    if case .google(let f) = item, !GoogleFonts.shared.has(f) { Text("Downloads it first").foregroundStyle(.secondary) }
                }
            }
            .font(.system(size: 12))
            if !groups.isEmpty { Text("On because of \(groups.formatted(.list(type: .and)))").font(.system(size: 12)).foregroundStyle(.secondary) }
        }
    }
    @ViewBuilder private func own(_ e: FontEntry) -> some View {
        let all = e.family.styles.map { $0.best(library.active) }
        if all.count > 1 { styles(all, of: .fonts(e)) }
        section("Information") { Facts(face: e.sample) }
        section("Files") { Places(faces: files(e.faces.flatMap { library.fonts.occurrences(of: $0) })) }
    }
    /// One line for each file, and not hundreds.
    private func files(_ faces: [FontFace]) -> [FontFace] { var seen = Set<String>(); return Array(faces.filter { seen.insert($0.fileID).inserted }.prefix(12)) }

    private func styles(_ faces: [FontFace], of item: BrowserItem) -> some View {
        section("Styles") {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(faces.prefix(14)) { f in
                    StyleRow(face: f) { DetailsWindow.show(item, tab: .text, style: f.styleKey) }
                }
                if faces.count > 14 { Button("All \(faces.count) styles…") { DetailsWindow.show(item) }.buttonStyle(.link).font(.system(size: 12)).padding(.top, 4) }
            }
        }
    }
    private func section(_ title: LocalizedStringKey, action: (name: LocalizedStringKey, run: () -> Void)? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let action { Button(action.name, action: action.run).controlSize(.small) }
            }
            content()
        }
    }

    private func many(_ items: [BrowserItem]) -> some View {
        let faces = items.flatMap(\.faces)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(items.count) selected").font(.system(size: 17, weight: .bold))
                    Text("\(faces.count) styles, \(faces.filter(library.isOn).count) active").foregroundStyle(.secondary)
                    HStack(spacing: 8) { Button("Activate") { browser.setOn(true, items) }; Button("Deactivate") { browser.setOn(false, items) }.disabled(library.state(faces) == .off) }
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(items.prefix(8)) { i in VStack(alignment: .leading, spacing: 1) { FontLine(sample: i.sample, text: i.name, size: 20).frame(height: 32); Text(verbatim: i.name).foregroundStyle(.secondary) } }
                        if items.count > 8 { Text("and \(items.count - 8) more").foregroundStyle(.secondary) }
                    }
                }
                .font(.system(size: 12)).padding(18).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            foot(items)
        }
    }

    private func foot(_ items: [BrowserItem]) -> some View {
        let faces = items.flatMap(\.faces), loved = library.isFavorite(faces)
        return HStack(spacing: 6) {
            Button("Details") { DetailsWindow.show(items[0]) }.disabled(items.count != 1).tip("Styles, glyphs, features and license", "↩")
            Spacer(minLength: 0)
            icon(loved ? "heart.fill" : "heart", loved ? "Remove from Favorites" : "Add to Favorites") { browser.with(items) { library.toggleFavorite($0) } }
            icon("rectangle.split.1x2", "Compare") { browser.compare(items) }
            icon("folder", "Show in Finder") { library.reveal(faces) }.disabled(faces.isEmpty)
        }
        .padding(.horizontal, 18).padding(.vertical, 10).overlay(alignment: .top) { Divider() }
    }
    private func icon(_ symbol: String, _ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13)).frame(width: 30, height: 28).contentShape(.rect) }.buttonStyle(Felt()).foregroundStyle(.secondary).tip(title).accessibilityLabel(title)
    }
}

/// A style in the inspector: its name leads to where it can be tried out, the switch turns it on.
private struct StyleRow: View {
    let face: FontFace, open: () -> Void
    @State private var isOver = false
    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) { HStack(spacing: 6) { Text(verbatim: face.style).lineLimit(1); Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary).opacity(isOver ? 1 : 0); Spacer(minLength: 0) }.frame(maxHeight: .infinity).contentShape(.rect) }.buttonStyle(.plain).accessibilityHint("Try It")
            OnSwitch(faces: [face], name: face.style)
        }
        .font(.system(size: 12)).frame(height: 28).padding(.horizontal, 8)
        .background(Color.primary.opacity(isOver ? 0.045 : 0), in: .rect(cornerRadius: 7, style: .continuous)).padding(.horizontal, -8)
        .onHover { isOver = $0 }
    }
}

/// Drag to make the inspector wider or narrower.
struct InspectorEdge: View {
    @State private var start: Double?
    var body: some View {
        Rectangle().fill(.separator).frame(width: 1)
            .overlay {
                Color.clear.frame(width: 9).contentShape(.rect).pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged(drag).onEnded { _ in start = nil })
                    .onTapGesture(count: 2) { Prefs.shared.inspectorWidth = 310 }
            }
            .accessibilityHidden(true)
    }
    private func drag(_ g: DragGesture.Value) {
        let from = start ?? Prefs.shared.inspectorWidth
        start = from; Prefs.shared.inspectorWidth = min(max(from - Double(g.translation.width), 240), 480)
    }
}
