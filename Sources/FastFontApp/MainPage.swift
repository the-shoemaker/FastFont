import FastFontCore
import SwiftUI

/// Everything beside the sidebar: the title, the controls, the fonts and the inspector.
struct MainPage: View {
    @ObservedObject var sidebar: SidebarState
    @State private var width: CGFloat = 900
    private var library: Library { .shared }
    private var browser: Browser { .shared }
    private var prefs: Prefs { .shared }
    static let bar: CGFloat = 52, inspectorRoom: CGFloat = 640

    var body: some View {
        VStack(spacing: 0) {
            title.zIndex(1)
            if browser.place == .playground { ComparePage() } else if browser.place == .finder { FinderPage() } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        if hasControls { VStack(spacing: 0) { Controls().padding(.bottom, 10); Notes() }.padding(.horizontal, GridView.edge).zIndex(1) }
                        list.padding(.top, reaches ? -SoftEdge.reach : 0)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    if prefs.showsInspector, width >= Self.inspectorRoom, hasControls { InspectorEdge(); Inspector().frame(width: min(prefs.inspectorWidth, width - 340)) }
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background { if let c = Stage.worn { c.paper.ignoresSafeArea() } }
        .overlay(alignment: .bottom) { Toast() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0; MainWindow.shared.fit($0, isOpen: sidebar.isOpen) }
        .onChange(of: sidebar.isOpen) { MainWindow.shared.fit(width, isOpen: sidebar.isOpen) }
        .modifier(TakesFiles(shows: true))
        .sheet(isPresented: Binding { MoveIn.now.sheet != nil } set: { if !$0 { MoveIn.now.sheet?.close() } }) { if let m = MoveIn.now.sheet { MoveInSheet(move: m) } }
        .sheet(isPresented: Binding { Merge.now.sheet != nil } set: { if !$0 { Merge.now.sheet?.close() } }) { if let m = Merge.now.sheet { MergeSheet(merge: m) } }
    }

    /// Before the first folder there is nothing to filter.
    private var hasControls: Bool { browser.isGoogle || !library.document.sources.isEmpty || !library.isLoaded }

    /// Level with the toolbar. Its buttons are on the right, so the title gives way to them.
    private var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(browser.title).font(.system(size: 15, weight: .bold)).accessibilityAddTraits(.isHeader)
            if let sub { Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit() }
        }
        .lineLimit(1)
        .frame(maxWidth: max(80, width - (sidebar.isOpen ? 0 : 118) - MainWindow.shared.taken), alignment: .leading)
        .frame(maxWidth: .infinity, minHeight: Self.bar, maxHeight: Self.bar, alignment: .leading)
        .padding(.leading, sidebar.isOpen ? GridView.edge : 130).allowsHitTesting(false)
    }
    private var sub: String? {
        if browser.place == .playground { return browser.compared.isEmpty ? nil : String(localized: "\(browser.compared.count) fonts") }
        if browser.place == .finder { return nil }
        if browser.isGoogle, GoogleFonts.shared.families.isEmpty { return GoogleFonts.shared.isLoading ? String(localized: "Loading…") : nil }
        guard browser.isReady, hasControls else { return nil }
        let n = browser.selection.count
        if n > 1 { return String(localized: "\(n) of \(browser.items.count) selected") }
        return prefs.byFamily || browser.isGoogle ? String(localized: "\(browser.items.count) families") : String(localized: "\(browser.items.count) styles")
    }

    /// Only the grid goes on behind the controls.
    private var reaches: Bool { library.isLoaded && hasControls && !browser.items.isEmpty && prefs.mode == .grid }
    @ViewBuilder private var list: some View {
        let google = GoogleFonts.shared
        if !library.isLoaded { Color.clear }
        else if !hasControls { FirstStart() }
        else if browser.items.isEmpty {
            if browser.isReady, !(browser.isGoogle && google.isLoading) { Nothing() } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        } else if prefs.mode == .grid {
            FontGrid(version: browser.version, turn: browser.turn, selection: browser.selection, size: prefs.size, text: prefs.text, active: library.active, favorites: library.document.favorites, busy: google.busy)
        } else {
            FontTable(version: browser.version, turn: browser.turn, selection: browser.selection, size: prefs.size, text: prefs.text, active: library.active, favorites: library.document.favorites, busy: google.busy, isGoogle: browser.isGoogle).id(browser.isGoogle)
        }
    }
}

/// The sample text, its size, and which fonts are shown.
private struct Controls: View {
    @Bindable private var prefs = Prefs.shared
    @Bindable private var browser = Browser.shared
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { SampleField(text: $prefs.text).frame(minWidth: 190); SizeSlider(value: $prefs.size, range: Prefs.sizes).frame(width: 130); pick }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) { SampleField(text: $prefs.text); SizeSlider(value: $prefs.size, range: Prefs.sizes).frame(width: 110) }
                if browser.isGoogle { GoogleBar(wraps: true) } else { pick }
            }
        }
    }
    @ViewBuilder private var pick: some View {
        if browser.isGoogle { GoogleBar() } else {
            HStack(spacing: 10) {
                if browser.place != .active {
                    Picker("Show", selection: $browser.criteria.activation) { Text("All").tag(SmartActivationState.any); Text("Active").tag(SmartActivationState.active); Text("Inactive").tag(SmartActivationState.inactive) }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Picker("Group", selection: Binding { prefs.byFamily } set: { prefs.byFamily = $0; browser.refresh(keepsPlace: false) }) { Text("Families").tag(true); Text("Styles").tag(false) }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().tip("One entry for each family, or for each style")
            }
        }
    }
}

struct SampleField: View {
    @Binding var text: String
    @State private var draft = ""
    @State private var naming = false
    @FocusState private var isOn: Bool
    private var prefs: Prefs { .shared }
    var body: some View {
        HStack(spacing: 4) {
            TextField("Sample text", text: $draft).textFieldStyle(.plain).multilineTextAlignment(.leading).focused($isOn).onSubmit { isOn = false; Browser.shared.focusList?() }
            Menu {
                ForEach(prefs.texts) { t in Toggle(t.name, isOn: Binding { text == t.text } set: { _ in draft = t.text; text = t.text }) }
                Divider()
                Button("Keep This Text…") { NameSheet.keep(text) }.disabled(text.isEmpty || prefs.texts.contains { $0.text == text })
                if !prefs.ownTexts.isEmpty { Menu("Remove") { ForEach(prefs.ownTexts.keys.sorted(), id: \.self) { name in Button(name) { prefs.ownTexts[name] = nil } } } }
            } label: { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 26, height: 24).contentShape(.rect) }
                .menuStyle(.button).buttonStyle(Felt()).menuIndicator(.hidden).fixedSize().tip("Sample texts").accessibilityLabel("Sample texts")
        }
        .padding(.leading, 10).padding(.trailing, 2).frame(height: 28).contentShape(.rect).onTapGesture { isOn = true }
        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(isOn ? 0.3 : 0.09)) }
        .onAppear { draft = text }
        // With every letter. An empty field shows the first sample text, but stays empty while somebody is typing in it.
        .onChange(of: draft) { let new = draft.isEmpty ? SampleText.builtIn[0].text : draft; if new != text { text = new } }
        .onChange(of: text) { if draft != text, !(draft.isEmpty && isOn) { draft = text } }
        .onChange(of: isOn) { if !isOn, draft.isEmpty { draft = text } }
    }
}
/// A small button of only a symbol: it answers the pointer, and its whole square can be clicked.
struct Felt: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Ground(isPressed: configuration.isPressed) { configuration.label } }
    private struct Ground<Label: View>: View {
        let isPressed: Bool
        @ViewBuilder var label: Label
        @State private var isOver = false
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            label.background(Color.primary.opacity(!isEnabled ? 0 : isPressed ? 0.14 : isOver ? 0.07 : 0), in: .rect(cornerRadius: 7, style: .continuous))
                .opacity(isEnabled ? 1 : 0.4).onHover { isOver = $0 }
        }
    }
}
struct SizeSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "textformat.size.smaller").font(.system(size: 11)).foregroundStyle(.secondary)
            Slider(value: Binding { value } set: { let v = $0.rounded(); if v != value { value = v } }, in: range) { Text("Preview size") }.labelsHidden().controlSize(.small).accessibilityValue("\(Int(value)) points")
            Image(systemName: "textformat.size.larger").font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .tip("Preview size: \(Int(value)) points")
    }
}

private struct GoogleBar: View {
    var wraps = false
    @Bindable private var browser = Browser.shared
    var body: some View { if wraps { Flow(gap: 8) { parts } } else { HStack(spacing: 8) { parts }.fixedSize() } }
    private var parts: some View {
        Group {
            Menu { Picker("Category", selection: $browser.google.category) { Text("All Categories").tag(String?.none); ForEach(GoogleFonts.categories, id: \.0) { Text(String(localized: $0.1)).tag(Optional($0.0)) } }.pickerStyle(.inline).labelsHidden() }
                label: { Text(browser.google.category.map(GoogleFonts.category) ?? String(localized: "All Categories")) }.accessibilityLabel("Category")
            Menu { Picker("Language", selection: $browser.google.script) { Text("All Scripts").tag(String?.none); ForEach(GoogleFonts.commonScripts, id: \.self) { Text(GoogleFonts.script($0)).tag(Optional($0)) } }.pickerStyle(.inline).labelsHidden() }
                label: { Text(browser.google.script.map(GoogleFonts.script) ?? String(localized: "All Scripts")) }.accessibilityLabel("Script")
            Toggle("Variable", isOn: $browser.google.variable).toggleStyle(.button).tip("Only variable fonts")
            Toggle("Downloaded", isOn: $browser.google.downloaded).toggleStyle(.button).tip("Only families that are on this Mac")
        }
        .fixedSize()
    }
}

/// Short lines above the list: what is filtered, what Google has as well, what is out of reach.
private struct Notes: View {
    private var browser: Browser { .shared }
    private var library: Library { .shared }
    private var google: GoogleFonts { .shared }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let id = browser.editing, let f = library.document.smartFilters.first(where: { $0.id == id }) {
                line("line.3.horizontal.decrease.circle", Text("Changing the rules of “\(f.name)”")) { Button("Save") { browser.finishEditing(saves: true) }; Button("Cancel") { browser.finishEditing(saves: false) } }
            } else if browser.filterCount > 0, !browser.isGoogle {
                line("line.3.horizontal.decrease.circle", Text("\(browser.filterCount) filters: \(FilterWords.list(browser.criteria))")) { Button("Save as Smart Filter…") { NameSheet.newFilter(browser.wanted) }; Button("Clear") { browser.clearFilters() } }
            }
            if browser.googleHits > 0, !browser.isGoogle, !browser.items.isEmpty { line("globe", Text("\(browser.googleHits) matches on Google Fonts")) { Button("Show") { browser.searchGoogle() } } }
            if browser.isGoogle, !google.updates.isEmpty {
                line("arrow.down.circle", Text("\(google.updates.count) of your families have a newer version")) { Button("Update All") { google.update(google.updates) }.disabled(!google.busy.isEmpty) }
            }
            if showsCopies { line("square.on.square", Text("\(library.fonts.duplicateCount) styles are in more than one file")) { Button("Clean Up…") { Merge.start() } } }
            if showsUnused { line("trash", Text("\(google.unused.count) unused downloads, \(google.size(google.unused))")) { Button("Remove") { google.remove(google.unused) } } }
            if browser.isGoogle, let problem = google.problem, !google.families.isEmpty { line("wifi.slash", Text("The catalog couldn’t be refreshed. \(problem)")) { Button("Try Again") { Task { await google.refresh(); browser.refresh() } } } }
            if case .source(let id) = browser.place, library.away.contains(id) { line("externaldrive.badge.questionmark", Text("This folder can’t be reached right now. Active fonts stay on.")) { Button("Try Again") { Task { await library.scan(id) } } } }
        }
        .padding(.bottom, isEmpty ? 0 : 10)
    }
    private var showsUnused: Bool { browser.isGoogle && browser.google.downloaded && !google.unused.isEmpty }
    private var showsCopies: Bool { browser.place == .duplicates && library.fonts.duplicateCount > 0 }
    private var isEmpty: Bool {
        if showsUnused || showsCopies { return false }
        if browser.editing != nil || browser.filterCount > 0 && !browser.isGoogle { return false }
        if browser.googleHits > 0, !browser.isGoogle, !browser.items.isEmpty { return false }
        if browser.isGoogle, !google.updates.isEmpty || google.problem != nil && !google.families.isEmpty { return false }
        if case .source(let id) = browser.place, library.away.contains(id) { return false }
        return true
    }
    private func line(_ symbol: String, _ text: Text, @ViewBuilder _ buttons: () -> some View) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
            text.lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            HStack(spacing: 8) { buttons() }.controlSize(.small).fixedSize()
        }
        .font(.system(size: 12)).padding(.leading, 10).padding(.trailing, 7).frame(height: 32)
        .partCard()
    }
}

/// Before the first folder.
private struct FirstStart: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "textformat").font(.system(size: 38)).foregroundStyle(.tertiary)
            Text("Where are your fonts?").font(.title2.bold())
            Text("Choose the folder with your font files. FastFont only reads it and never changes your files. Or start with the free fonts from Google.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            Text("You can also drop fonts or a ZIP here.").font(.callout).foregroundStyle(.tertiary)
            HStack(spacing: 10) {
                if MoveIn.isThere(.fontBase) { Button("Import from FontBase…") { MoveIn.start(.fontBase) }.buttonStyle(.borderedProminent); Button("Add Folder…") { AppMenu.addFolder() } } else { Button("Add Folder…") { AppMenu.addFolder() }.buttonStyle(.borderedProminent) }
                Button("Browse Google Fonts") { Browser.shared.go(Browser.googlePlace) }
            }
            .controlSize(.large).padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, MainPage.bar)
    }
}

private struct Nothing: View {
    private var browser: Browser { .shared }
    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.title3.bold())
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            HStack(spacing: 10) {
                if browser.isGoogle, GoogleFonts.shared.families.isEmpty { Button("Try Again") { Task { await GoogleFonts.shared.refresh(); browser.refresh() } } }
                else {
                    if browser.googleHits > 0 { Button("\(browser.googleHits) matches on Google Fonts") { browser.searchGoogle() }.buttonStyle(.borderedProminent) }
                    if browser.filterCount > 0 || browser.criteria.activation != .any || browser.isGoogle && !browser.google.isPlain { Button("Clear Filters") { browser.clearFilters(); browser.criteria.activation = .any } }
                    if case .collection = browser.place, browser.search.isEmpty { Button("Show All Fonts") { browser.go(.all) } }
                }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, MainPage.bar)
    }
    private var isSearch: Bool { !browser.search.isEmpty || browser.filterCount > 0 || browser.criteria.activation != .any || browser.isGoogle && !browser.google.isPlain }
    private var title: LocalizedStringKey {
        if browser.isGoogle, GoogleFonts.shared.families.isEmpty { return "Google Fonts can’t be reached" }
        if isSearch { return "Nothing found" }
        switch browser.place {
        case .active: return "No active fonts"
        case .favorites: return "No favorites yet"
        case .collection: return "This collection is empty"
        case .recentlyAdded: return "Nothing new"
        case .issues: return "No problems"
        case .duplicates: return "No duplicates"
        default: return "No fonts here"
        }
    }
    private var text: LocalizedStringKey {
        if browser.isGoogle, GoogleFonts.shared.families.isEmpty { return "\(GoogleFonts.shared.problem ?? "")" }
        if isSearch { return "No font fits your search and filters." }
        switch browser.place {
        case .active: return "Switch a font on and every app on this Mac can use it."
        case .favorites: return "Right-click a font and choose Add to Favorites, or drag it onto Favorites."
        case .collection: return "Drag fonts onto it in the sidebar."
        case .recentlyAdded: return "Fonts from the last 30 days show up here."
        case .issues: return "Damaged and missing files show up here."
        case .duplicates: return "Styles that are in more than one file show up here."
        default: return "There are no font files in this folder."
        }
    }
}

/// A short word about what just happened, with a way back.
private struct Toast: View {
    private var library: Library { .shared }
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Group {
            if let notice = library.notice {
                HStack(spacing: 10) {
                    Image(systemName: notice.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(notice.isProblem ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    Text(notice.text).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    if notice.canUndo { Button("Undo") { library.notice = nil; library.undo.undo() }.buttonStyle(.plain).fontWeight(.semibold) }
                    if notice.isProblem { Button { library.notice = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close") }
                }
                .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 38)
                .glassEffect(.regular, in: .rect(cornerRadius: 19))
                .frame(maxWidth: 520).padding(20)
                .transition(still ? .opacity : .move(edge: .bottom).combined(with: .opacity)).id(notice.id)
                .task(id: notice.id) {
                    AccessibilityNotification.Announcement(notice.text).post()
                    try? await Task.sleep(for: .seconds(notice.isProblem ? 12 : notice.canUndo ? 6 : 3.5))
                    if !Task.isCancelled, library.notice == notice { library.notice = nil }
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: library.notice)
    }
}
