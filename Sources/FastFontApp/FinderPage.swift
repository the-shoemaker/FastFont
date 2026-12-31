import AppKit
import FastFontCore
import SwiftUI
import UniformTypeIdentifiers

/// The page that finds the font in a picture.
struct FinderPage: View {
    private var finder: FontFinder { .shared }
    @State private var width: CGFloat = 900
    static let wide: CGFloat = 760

    var body: some View {
        Group {
            if finder.picture == nil { if finder.isReading { waiting } else { FinderStart() } }
            else if width >= Self.wide {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 14) { PicturePanel(most: nil).layoutPriority(1); FinderFoot(); Spacer(minLength: 0) }.padding(.leading, GridView.edge).padding(.bottom, 20).frame(width: (width * 0.42).rounded())
                    ScrollView { FinderResults().padding(.horizontal, GridView.edge).padding(.bottom, 28) }.softTop()
                }
            } else {
                ScrollView { VStack(alignment: .leading, spacing: 18) { PicturePanel(most: 240); FinderFoot(); FinderResults() }.padding(.horizontal, GridView.edge).padding(.bottom, 28) }.softTop()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { finder.open() }.onChange(of: Library.shared.fonts.faces.count) { finder.open() }
        .sheet(isPresented: CameraSheet.isOpen) { CameraSheet() }
    }
    private var waiting: some View { PartStatus("Looking for text…", .busy).font(.system(size: 12)).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, MainPage.bar) }
}

// MARK: - Getting a picture

/// Every way to get a picture, for the page and the menus.
@MainActor
enum PictureSource {
    static func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]; panel.allowsMultipleSelection = false; panel.prompt = String(localized: "Open")
        panel.message = String(localized: "Choose a picture with text in it.")
        if panel.runModal() == .OK, let url = panel.url { MainWindow.shared.show(); FontFinder.shared.take(url) }
    }
    static var canPaste: Bool { NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil) || pasted != nil }
    private static var pasted: URL? { (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first(where: FontFinder.isPicture) }
    /// True if there was a picture.
    @discardableResult static func paste(_ board: NSPasteboard = .general) -> Bool {
        if board === NSPasteboard.general, let pasted { FontFinder.shared.take(pasted); return true }
        guard let image = NSImage(pasteboard: board) else { return false }
        FontFinder.shared.take(image)
        return true
    }
    /// The system's cross to draw a frame on the screen. FastFont steps aside for it.
    static func screen() {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            Ask.tell(String(localized: "FastFont may not see the screen yet"), String(localized: "Allow it in System Settings under Privacy & Security, Screen & System Audio Recording, and open FastFont again. Or press Control, Shift, Command and 4, draw a frame, and paste the picture here."))
            return
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fastfont-\(UUID().uuidString).png")
        NSApp.hide(nil)
        Task {
            // Until the windows are gone.
            try? await Task.sleep(for: .milliseconds(350))
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-i", "-x", "-o", file.path]
                p.terminationHandler = { _ in done.resume() }
                do { try p.run() } catch { p.terminationHandler = nil; done.resume() }
            }
            NSApp.unhide(nil); NSApp.activate(); MainWindow.shared.show()
            guard let image = NSImage(contentsOf: file) else { return } // Escape: nothing was drawn.
            FontFinder.shared.take(image); try? FileManager.default.removeItem(at: file)
        }
    }
}

private struct FinderStart: View {
    private var finder: FontFinder { .shared }
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "text.viewfinder").font(.system(size: 42, weight: .light)).foregroundStyle(.secondary)
            Text("Which font is this?").font(.title2.bold())
            Text("Drop a picture with text here, or paste one. FastFont looks for its font in your library, in all of Google Fonts and among 2,400 fonts from other shops, right on this Mac.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
            if let problem = finder.problem { PartStatus(problem, .problem).font(.system(size: 12)) }
            HStack(spacing: 10) {
                Button("Choose Picture…", systemImage: "photo") { PictureSource.choose() }.buttonStyle(.borderedProminent)
                Button("Part of the Screen", systemImage: "rectangle.dashed") { PictureSource.screen() }
                Button("Camera", systemImage: "camera") { CameraSheet.isOpen.wrappedValue = true }
                Button("Paste", systemImage: "doc.on.clipboard") { if !PictureSource.paste() { finder.problem = String(localized: "There’s no picture on the clipboard.") } }
            }
            .controlSize(.large).padding(.top, 6)
            Learning().padding(.top, 10)
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.14), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6])).padding(.horizontal, GridView.edge).padding(.bottom, 20) }
    }
}

/// The first time it reads the letters of every font of the library.
private struct Learning: View {
    var body: some View {
        if let part = FontFinder.shared.learning {
            HStack(spacing: 10) { ProgressView(value: part).progressViewStyle(.linear).controlSize(.small).frame(width: 90); Text("Getting to know your fonts. You can already start.") }.font(.system(size: 11.5)).foregroundStyle(.secondary).accessibilityElement(children: .combine)
        }
    }
}

// MARK: - The picture

/// The picture with its lines of text. A click chooses one, and a frame drawn over it works where nothing was found.
private struct PicturePanel: View {
    let most: CGFloat?
    private var finder: FontFinder { .shared }
    @State private var drawn: CGRect?
    @State private var over: Int?

    var body: some View {
        if let p = finder.picture {
            let ratio = CGFloat(p.image.width) / CGFloat(p.image.height), shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            Image(decorative: p.image, scale: 1).resizable().interpolation(.high).aspectRatio(ratio, contentMode: .fit)
                .overlay { GeometryReader { g in lines(g.size.width / CGFloat(p.image.width)) } }
                .clipShape(shape).overlay { shape.strokeBorder(Color.primary.opacity(0.12)).allowsHitTesting(false) }
                .frame(maxWidth: .infinity, maxHeight: most, alignment: .top)
                .accessibilityElement(children: .contain).accessibilityLabel("Picture")
        }
    }
    private func lines(_ s: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            // Everything but the chosen line steps back a little.
            if let c = finder.chosen { Path { p in p.addRect(CGRect(x: -10, y: -10, width: 9000, height: 9000)); p.addPath(outline(c.corners, s, 4)) }.fill(.black.opacity(0.26), style: FillStyle(eoFill: true)) }
            ForEach(Array(finder.lines.enumerated()), id: \.offset) { i, l in
                let isChosen = finder.chosen?.corners == l.corners
                if !isChosen {
                    outline(l.corners, s, 3).fill(.white.opacity(over == i ? 0.22 : 0.001)).stroke(.white.opacity(over == i ? 0.95 : 0.6), lineWidth: 1.2)
                        .contentShape(outline(l.corners, s, 3)).onHover { over = $0 ? i : nil }.onTapGesture { finder.choose(l) }
                        .accessibilityElement().accessibilityLabel(l.text).accessibilityAddTraits(.isButton).accessibilityAction { finder.choose(l) }
                }
            }
            if let c = finder.chosen { outline(c.corners, s, 4).stroke(.white, lineWidth: 2).shadow(color: .black.opacity(0.5), radius: 2).allowsHitTesting(false) }
            if let d = drawn { Rectangle().fill(.white.opacity(0.14)).overlay { Rectangle().stroke(.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])) }.frame(width: d.width, height: d.height).offset(x: d.minX, y: d.minY).allowsHitTesting(false) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 5).onChanged { drawn = rect($0) }.onEnded { g in drawn = nil; let r = rect(g); finder.frame(CGRect(x: r.minX / s, y: r.minY / s, width: r.width / s, height: r.height / s)) })
        .pointerStyle(over == nil ? .rectSelection : .link)
    }
    private func rect(_ g: DragGesture.Value) -> CGRect { CGRect(x: min(g.startLocation.x, g.location.x), y: min(g.startLocation.y, g.location.y), width: abs(g.translation.width), height: abs(g.translation.height)) }
    private func outline(_ c: Corners, _ s: CGFloat, _ room: CGFloat) -> Path {
        let m = CGPoint(x: (c.a.x + c.c.x) / 2 * s, y: (c.a.y + c.c.y) / 2 * s)
        return Path { p in p.addLines([c.a, c.b, c.c, c.d].map { q in let x = q.x * s, y = q.y * s; return CGPoint(x: x + (x < m.x ? -room : room), y: y + (y < m.y ? -room : room)) }); p.closeSubpath() }
    }
}

/// What to do with the picture, and a hint.
private struct FinderFoot: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(FontFinder.shared.lines.isEmpty ? "No text was found by itself. Draw a frame around it and type what it says." : "Click the line you mean, or draw a frame around it.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Menu("New Picture", systemImage: "photo") {
                    Button("Choose Picture…", systemImage: "photo") { PictureSource.choose() }
                    Button("Part of the Screen", systemImage: "rectangle.dashed") { PictureSource.screen() }
                    Button("Camera", systemImage: "camera") { CameraSheet.isOpen.wrappedValue = true }
                    Button("Paste", systemImage: "doc.on.clipboard") { PictureSource.paste() }.disabled(!PictureSource.canPaste)
                }
                .menuStyle(.button).fixedSize()
                Button("Remove") { FontFinder.shared.clear() }
                Spacer(minLength: 0)
            }
            Learning()
        }
    }
}

// MARK: - What was found

private struct FinderResults: View {
    @Bindable private var finder = FontFinder.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                CutOut()
                HStack(spacing: 8) {
                    Image(systemName: "character.cursor.ibeam").foregroundStyle(.secondary)
                    TextField("What does it say?", text: $finder.text).textFieldStyle(.plain).multilineTextAlignment(.leading).font(.system(size: 13)).onSubmit { finder.search() }
                    if finder.isSearching || finder.isReading { ProgressView().controlSize(.small) }
                }
                .padding(.horizontal, 12).frame(height: 32).background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 9, style: .continuous))
                .tip("Correct the text if a letter was read wrongly")
            }
            if let found = finder.found {
                if found.isEmpty { Text("These letters can’t be made out. A larger or sharper picture helps, or a frame closer around the text.").foregroundStyle(.secondary) }
                else { results(found) }
                Elsewhere()
            } else if finder.isSearching { PartStatus("Comparing with every font…", .busy).font(.system(size: 12)) }
            else if finder.chosen != nil, finder.text.isEmpty, !finder.isReading { Text("Type what it says, and FastFont looks for the font.").foregroundStyle(.secondary) }
        }
        .font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.18), value: finder.found?.reading?.text)
    }

    @ViewBuilder private func results(_ found: FontSpotter.Found) -> some View {
        let own = found.own.filter { $0.closeness < .similar }, google = found.google.filter { $0.closeness < .similar }, offers = found.elsewhere.filter { $0.closeness < .similar }, isSure = finder.isSure
        VStack(alignment: .leading, spacing: 4) {
            Text(verdict).font(.system(size: 19, weight: .bold)).textSelection(.enabled).accessibilityAddTraits(.isHeader)
            Text(explanation).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        // The one that fits best goes first, wherever it is.
        let away = offers.first.map { o in o.distance < (own + google).map(\.distance).min() ?? .infinity } ?? false
        if away { shops(offers) }
        if !own.isEmpty { part("On Your Mac", Array(own.prefix(4)), leads: !away) }
        if !google.isEmpty { part("Google Fonts", Array(google.prefix(4)), leads: own.isEmpty && !away) }
        if !offers.isEmpty, !away { shops(offers) }
        let rest = Array((found.own.filter { $0.closeness == .similar }.prefix(6) + found.google.filter { $0.closeness == .similar }.prefix(6)).sorted { $0.distance < $1.distance }.prefix(own.isEmpty && google.isEmpty ? 8 : 5)), none = own.isEmpty && google.isEmpty
        if !rest.isEmpty { Similar(matches: rest, isOpen: !isSure || none).id(finder.found?.reading?.text) }
    }
    private var verdict: String {
        guard let first = finder.best.min(by: { $0.distance < $1.distance }) else { return String(localized: "No exact match") }
        let name = FinderRow.name(first.font)
        return first.closeness == .same ? String(localized: "This is \(name)") : String(localized: "Probably \(name)")
    }
    private var explanation: String {
        if finder.best.isEmpty { return String(localized: "These fonts come closest. The right one may be among them, because letters in photos never look quite the same. Below you can look further.") }
        if case .offer(let o)? = finder.best.min(by: { $0.distance < $1.distance })?.font { return String(localized: "It’s neither in your library nor at Google, but you can get it from \(o.shop). The fonts below look similar.") }
        return finder.isSure ? String(localized: "Move the pointer over a font to lay it over the picture.") : String(localized: "Some letters are a little different. Move the pointer over a font to lay it over the picture.")
    }
    private func shops(_ offers: [FontSpotter.Match]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Somewhere Else").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            ForEach(offers.prefix(3)) { m in if case .offer(let o) = m.font { OfferRow(offer: o, isBig: true, isSame: m.closeness == .same).partCard() } }
        }
    }
    private func part(_ title: LocalizedStringKey, _ matches: [FontSpotter.Match], leads: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            ForEach(Array(matches.enumerated()), id: \.element.id) { i, m in FinderRow(match: m, isBig: leads && i == 0) }
        }
    }
}
private struct Similar: View {
    let matches: [FontSpotter.Match]
    @State var isOpen: Bool
    @State private var showsAll = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.smooth(duration: 0.22)) { isOpen.toggle() } } label: {
                HStack(spacing: 5) { Text("Similar Fonts").font(.system(size: 13, weight: .semibold)); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 90 : 0)) }.contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityAddTraits(.isHeader).accessibilityValue(isOpen ? Text("Unfolded") : Text("Folded"))
            if isOpen {
                ForEach(showsAll ? matches : Array(matches.prefix(4))) { FinderRow(match: $0, isBig: false) }
                if !showsAll, matches.count > 4 { Button("Show More") { withAnimation(.smooth(duration: 0.22)) { showsAll = true } }.buttonStyle(.link).font(.system(size: 12)) }
            }
        }
    }
}

/// The line from the picture, and over it the font the pointer is on. It can be dragged out as a file.
private struct CutOut: View {
    private var finder: FontFinder { .shared }
    var body: some View {
        if let cut = finder.cut {
            let ratio = CGFloat(cut.width) / CGFloat(max(cut.height, 1)), shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            Image(decorative: cut, scale: 1).resizable().interpolation(.high).aspectRatio(ratio, contentMode: .fit)
                .overlay {
                    if let over = finder.over {
                        GeometryReader { g in
                            let s = g.size.width / CGFloat(cut.width), p = Path(over.path).applying(CGAffineTransform(scaleX: s, y: s))
                            ZStack { Color.black.opacity(0.28); p.fill(Color(red: 1, green: 0.27, blue: 0.42).opacity(0.72)); p.stroke(.white, lineWidth: 1) }
                        }
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.12), value: finder.over?.font)
                .clipShape(shape).overlay { shape.strokeBorder(Color.primary.opacity(0.12)) }
                .frame(maxWidth: .infinity, maxHeight: 130, alignment: .leading)
                .onDrag { finder.file().flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
                .contextMenu { Button("Copy Picture") { Elsewhere.copy() } }
                .accessibilityLabel("The text from the picture")
        }
    }
}

struct FinderRow: View {
    let match: FontSpotter.Match, isBig: Bool
    private var finder: FontFinder { .shared }
    @State private var isOver = false

    static func name(_ f: FontSpotter.Font) -> String { switch f { case .own(let f): f.family; case .google(let n, _): n; case .offer(let o): o.name } }
    /// "700i" in words.
    static func style(_ s: String) -> String {
        let names = ["100": "Thin", "200": "ExtraLight", "300": "Light", "400": "Regular", "500": "Medium", "600": "SemiBold", "700": "Bold", "800": "ExtraBold", "900": "Black"], w = s.filter(\.isNumber), name = names[w] ?? w
        return s.hasSuffix("i") ? (w == "400" ? "Italic" : name + " Italic") : name
    }
    private var sample: FontSample? {
        switch match.font {
        case .own(let f): .face(f)
        case .google(let name, let style): GoogleFonts.shared.byName[name].map { .googleStyle($0, style) }
        case .offer: nil
        }
    }
    private var about: String {
        switch match.font {
        case .own(let f): [f.style, FontFinder.isSystem(f) ? String(localized: "comes with macOS") : Library.shared.document.sources.first { $0.id == f.sourceID }?.name].compactMap { $0 }.joined(separator: " · ")
        case .google(let name, let style): [Self.style(style), GoogleFonts.shared.byName[name].map { GoogleFonts.category($0.category) } ?? "", "Google Fonts"].filter { !$0.isEmpty }.joined(separator: " · ")
        case .offer(let o): o.shop
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: isBig ? 10 : 7) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: Self.name(match.font)).font(.system(size: isBig ? 15 : 13, weight: .semibold)).lineLimit(1)
                    Text(verbatim: about).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                if match.closeness == .same { Label("Same letters", systemImage: "checkmark.circle.fill").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.green).labelStyle(.titleAndIcon).fixedSize() }
                actions
            }
            if let sample { FontLine(sample: sample, text: finder.text, size: isBig ? 42 : 30).frame(height: isBig ? 62 : 44) }
        }
        .padding(.horizontal, 14).padding(.vertical, isBig ? 14 : 11).partCard().background(Color.primary.opacity(isOver ? 0.03 : 0), in: .rect(cornerRadius: PartStyle.radius, style: .continuous))
        .contentShape(.rect)
        .onTapGesture(count: 2) { if let item { if Prefs.shared.doubleClick == .details { show(item) } else { Browser.shared.doubleClicked(item) } } }
        .onHover { isOver = $0; finder.lay($0 ? match.font : nil) }
        .contextMenu { if let item { FinderMenu(item: item) } }
        .accessibilityElement(children: .contain).accessibilityLabel(Self.name(match.font))
    }
    private var item: BrowserItem? { finder.item(match.font) }
    private func show(_ item: BrowserItem) { if case .own(let f) = match.font { DetailsWindow.show(item, tab: .text, style: f.styleKey) } else { DetailsWindow.show(item) } }
    @ViewBuilder private var actions: some View {
        if let item {
            HStack(spacing: 2) {
                icon("info.circle", "Show Details") { show(item) }
                icon("rectangle.split.1x2", "Compare") { if case .own(let f) = match.font { Browser.shared.compare([f]) } else { Browser.shared.compare([item]) } }
                Group {
                    if FontListCoordinator.isBusy(item) { ProgressView().controlSize(.small) }
                    else if case .own(let f) = match.font { OnSwitch(faces: [f], name: f.fullName) }
                    else { Toggle(isOn: Binding { FontListCoordinator.state(item) == .on } set: { Browser.shared.setOn($0, [item]) }) { Text("\(item.name) active") }.toggleStyle(.switch).controlSize(.mini).labelsHidden().tip(item.faces.isEmpty ? "Download and activate" : "Activate or Deactivate") }
                }
                .frame(minWidth: 34).padding(.leading, 6)
            }
        } else if case .own(let f) = match.font, FontFinder.isSystem(f) {
            Text("Always active").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize()
        }
    }
    private func icon(_ symbol: String, _ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13)).frame(width: 28, height: 26).contentShape(.rect) }.buttonStyle(Felt()).foregroundStyle(.secondary).tip(title).accessibilityLabel(title)
    }
}
private struct FinderMenu: View {
    let item: BrowserItem
    var body: some View {
        Button("Show Details", systemImage: "info.circle") { DetailsWindow.show(item) }
        Button("Compare", systemImage: "rectangle.split.1x2") { Browser.shared.compare([item]) }
        Button("Add to Favorites", systemImage: "heart") { Browser.shared.with([item]) { if !Library.shared.isFavorite($0) { Library.shared.toggleFavorite($0) } } }
        if case .google(let f) = item, let url = FontMenu.page(f) { Button("Open on Google Fonts", systemImage: "safari") { NSWorkspace.shared.open(url) } }
        else { Button("Show in Finder", systemImage: "folder") { Library.shared.reveal(item.faces) } }
    }
}
