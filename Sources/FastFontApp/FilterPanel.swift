import FastFontCore
import SwiftUI

/// The filters in words, for buttons and the line above the list.
enum FilterWords {
    static let formats = ["OTF", "TTF", "TTC", "OTC"]
    static let scripts = ["Latin", "Greek", "Cyrillic", "Arabic", "Hebrew", "Devanagari", "Thai", "Japanese", "Korean", "CJK"]
    static let tables: [(tag: String, name: LocalizedStringResource)] = [("GSUB", "Ligatures and alternates"), ("GPOS", "Fine kerning"), ("kern", "Simple kerning"), ("COLR", "Color"), ("SVG ", "SVG color"), ("fvar", "Axes")]
    static func trait(_ name: String) -> String {
        switch name {
        case "Upright": String(localized: "Upright"); case "Italic": String(localized: "Italic"); case "Bold": String(localized: "Bold"); case "Light": String(localized: "Light")
        case "Condensed": String(localized: "Condensed"); case "Expanded": String(localized: "Expanded"); case "Monospaced": String(localized: "Monospaced"); default: name
        }
    }
    static func script(_ name: String) -> String {
        let codes = ["Latin": "Latn", "Greek": "Grek", "Cyrillic": "Cyrl", "Arabic": "Arab", "Hebrew": "Hebr", "Devanagari": "Deva", "Thai": "Thai", "Japanese": "Jpan", "Korean": "Kore", "CJK": "Hani"]
        return codes[name].flatMap { Locale.current.localizedString(forScriptCode: $0) } ?? name
    }
    static func table(_ tag: String) -> String { tables.first { $0.tag.trimmingCharacters(in: .whitespaces) == tag.trimmingCharacters(in: .whitespaces) }.map { String(localized: $0.name) } ?? tag }

    static func licence(_ l: FontLicence) -> String {
        switch l {
        case .open: String(localized: "Open Font License"); case .free: String(localized: "Other free license"); case .personal: String(localized: "Personal use or trial")
        case .own: String(localized: "Own terms"); case .none: String(localized: "No license found")
        }
    }

    @MainActor static func list(_ c: SmartFilterCriteria) -> String {
        var words = c.formats.sorted() + StyleTraits.names.map(\.0).filter(c.styleTraits.contains).map(trait) + c.requiredTableTags.sorted().map(table) + scripts.filter(c.scripts.contains).map(script) + FontLicence.allCases.filter { c.licences?.contains($0) == true }.map(licence)
        if c.variableOnly { words.append(String(localized: "Variable")) }
        if c.favoritesOnly { words.append(String(localized: "Favorites")) }
        words += Library.shared.document.sources.filter { c.sourceIDs.contains($0.id) }.map(\.name)
        if let n = c.minimumStyles { words.append(String(localized: "at least \(n) styles")) }
        if let n = c.maximumStyles { words.append(String(localized: "at most \(n) styles")) }
        return words.joined(separator: ", ")
    }
}

/// All filters for the library. They count at once.
struct FilterPanel: View {
    @Bindable private var browser = Browser.shared
    private var library: Library { .shared }
    let close: () -> Void
    static var size: CGSize { CGSize(width: 340, height: Library.shared.document.sources.count > 1 ? 560 : 490) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    part("Format") { chips(FilterWords.formats, \.formats) { $0 } }
                    part("Style") { chips(StyleTraits.names.map(\.0), \.styleTraits, FilterWords.trait) }
                    part("License") {
                        Flow { ForEach(FontLicence.allCases, id: \.self) { l in chip(FilterWords.licence(l), Binding { browser.criteria.licences?.contains(l) == true } set: { on in
                            var all = browser.criteria.licences ?? []; if on { all.insert(l) } else { all.remove(l) }; browser.criteria.licences = all.isEmpty ? nil : all }) } }
                    }
                    part("Only") {
                        Flow { chip(String(localized: "Variable"), $browser.criteria.variableOnly); chip(String(localized: "Favorites"), $browser.criteria.favoritesOnly) }
                    }
                    part("Number of Styles") {
                        HStack(spacing: 8) { number("At least", $browser.criteria.minimumStyles); number("At most", $browser.criteria.maximumStyles) }
                    }
                    part("Scripts") { chips(FilterWords.scripts, \.scripts, FilterWords.script) }
                    part("OpenType") { chips(FilterWords.tables.map(\.tag), \.requiredTableTags, FilterWords.table) }
                    if library.document.sources.count > 1 {
                        part("Folders") { Flow { ForEach(library.document.sources) { s in chip(s.name, Binding { browser.criteria.sourceIDs.contains(s.id) } set: { on in if on { browser.criteria.sourceIDs.insert(s.id) } else { browser.criteria.sourceIDs.remove(s.id) } }) } } }
                    }
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Clear") { browser.clearFilters() }.disabled(browser.filterCount == 0)
                Spacer()
                Button("Save as Smart Filter…") { close(); NameSheet.newFilter(browser.wanted) }.disabled(browser.filterCount == 0 && browser.search.isEmpty)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func part(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader); content() }
    }
    private func chips(_ names: [String], _ path: WritableKeyPath<SmartFilterCriteria, Set<String>>, _ say: @escaping (String) -> String) -> some View {
        Flow { ForEach(names, id: \.self) { n in chip(say(n), Binding { browser.criteria[keyPath: path].contains(n) } set: { on in if on { browser.criteria[keyPath: path].insert(n) } else { browser.criteria[keyPath: path].remove(n) } }) } }
    }
    private func chip(_ title: String, _ on: Binding<Bool>) -> some View { Chip(title: title, isOn: on) }
    private func number(_ title: LocalizedStringKey, _ value: Binding<Int?>) -> some View {
        HStack(spacing: 6) { Text(title); TextField("Any", value: Binding { value.wrappedValue } set: { value.wrappedValue = $0.map { max(1, $0) } }, format: .number).textFieldStyle(.roundedBorder).multilineTextAlignment(.leading).frame(width: 56) }
    }
}

struct Chip: View {
    let title: String
    @Binding var isOn: Bool
    var body: some View {
        Button { isOn.toggle() } label: {
            Text(title).font(.system(size: 12, weight: isOn ? .semibold : .regular)).lineLimit(1).padding(.horizontal, 11).frame(height: 26)
                .foregroundStyle(isOn ? Color(nsColor: .windowBackgroundColor) : .primary)
                .background(Color.primary.opacity(isOn ? 0.85 : 0.07), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Side by side from the left, and on to the next line when it is full.
struct Flow: Layout {
    var gap: CGFloat = 6
    private func rows(_ subviews: Subviews, _ width: CGFloat) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, high: CGFloat = 0, most: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + s.width > width { x = 0; y += high + gap; high = 0 }
            places.append(CGPoint(x: x, y: y)); x += s.width + gap; high = max(high, s.height); most = max(most, x - gap)
        }
        return (places, CGSize(width: most, height: y + high))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(subviews, proposal.width ?? .infinity).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, rows(subviews, bounds.width).places) { v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: nil)) }
    }
}
