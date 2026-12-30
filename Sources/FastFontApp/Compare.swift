import FastFontCore
import SwiftUI

/// Several fonts below each other with the same text.
struct ComparePage: View {
    @Bindable private var browser = Browser.shared
    @Bindable private var prefs = Prefs.shared
    @AppStorage("compareSize", store: Place.defaults) private var size = 48.0
    @State private var adding = false
    private var library: Library { .shared }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                SampleField(text: $prefs.text).frame(minWidth: 160)
                SizeSlider(value: $size, range: 12...160).frame(width: 150)
                Button("Add Font…", systemImage: "plus") { adding = true }.popover(isPresented: $adding, arrowEdge: .bottom) { FontPicker { browser.compared.append($0) } }
                Button("Remove All") { browser.compared = [] }.disabled(browser.compared.isEmpty)
            }
            .padding(.horizontal, GridView.edge).padding(.bottom, 12).zIndex(1)
            if browser.compared.isEmpty, !Trials.shared.loading.isEmpty { PartStatus("Getting the fonts from Google…", .busy).font(.system(size: 12)).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, MainPage.bar) }
            else if browser.compared.isEmpty {
                VStack(spacing: 10) {
                    Text("Compare fonts").font(.title3.bold())
                    Text("Put fonts below each other with the same text. Add them here, drag them onto Compare in the sidebar, or right-click a font.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, MainPage.bar)
            } else {
                ScrollView {
                    if !Trials.shared.loading.isEmpty { PartStatus("Getting the fonts from Google…", .busy).font(.system(size: 12)).padding(8) }
                    LazyVStack(spacing: 12) { ForEach(browser.compared) { row($0) } }.padding(.horizontal, GridView.edge).padding(.bottom, 24)
                }
                .softTop()
            }
        }
    }

    private func row(_ face: FontFace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(verbatim: face.family).font(.system(size: 13, weight: .medium)).lineLimit(1)
                let styles = Trials.shared.family(of: face).flatMap { Trials.shared.faces[$0.id] } ?? library.fonts.byFamily[face.familyKey]?.styles.map { $0.best(library.active) } ?? [face]
                if styles.count > 1 {
                    Menu(face.style) { ForEach(styles) { s in Toggle(s.style, isOn: Binding { s.styleKey == face.styleKey } set: { _ in swap(face, s) }) } }.menuStyle(.button).controlSize(.small).fixedSize().accessibilityLabel("Style")
                } else { Text(verbatim: face.style).font(.system(size: 12)).foregroundStyle(.secondary) }
                Spacer(minLength: 8)
                OnSwitch(faces: [face], name: face.fullName)
                Button { browser.compared.removeAll { $0 == face } } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 26, height: 26).contentShape(.rect) }.buttonStyle(Felt()).tip("Remove").accessibilityLabel("Remove \(face.fullName)")
            }
            FontText(sample: .face(face), text: prefs.text, size: size, lines: 6)
        }
        .padding(16).partCard()
        .contextMenu { Button("Move Up") { move(face, -1) }.disabled(browser.compared.first == face); Button("Move Down") { move(face, 1) }.disabled(browser.compared.last == face); Divider(); Button("Show in Finder") { library.reveal([face]) }; Button("Remove") { browser.compared.removeAll { $0 == face } } }
    }
    private func swap(_ old: FontFace, _ new: FontFace) { if let i = browser.compared.firstIndex(of: old) { if browser.compared.contains(new) { browser.compared.remove(at: i) } else { browser.compared[i] = new } } }
    private func move(_ face: FontFace, _ by: Int) { if let i = browser.compared.firstIndex(of: face), browser.compared.indices.contains(i + by) { browser.compared.swapAt(i, i + by) } }
}

/// A small search for one font of the library.
private struct FontPicker: View {
    let pick: (FontFace) -> Void
    @State private var text = ""
    @FocusState private var isOn: Bool
    var body: some View {
        let words = FontSearch(text), found = Library.shared.fonts.families.lazy.filter { words.isEmpty || words.matches(Array($0.id.utf8)) }.prefix(40)
        VStack(spacing: 8) {
            TextField("Search your fonts", text: $text).textFieldStyle(.roundedBorder).multilineTextAlignment(.leading).focused($isOn).onSubmit { if let f = found.first { add(f) } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(found)) { f in
                        Button { add(f) } label: { VStack(alignment: .leading, spacing: 0) { FontLine(sample: .face(f.styles[0].copies[0]), text: f.name, size: 17).frame(height: 26); Text(verbatim: f.name).font(.system(size: 11)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).contentShape(.rect) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14).frame(width: 300, height: 380).onAppear { isOn = true }
    }
    private func add(_ f: FontFamily) {
        let styles = f.styles.map { $0.best(Library.shared.active) }, there = Browser.shared.compared
        if let s = styles.sorted(by: { abs($0.weight - 400) < abs($1.weight - 400) }).first(where: { !there.contains($0) }) { pick(s) }
    }
}
