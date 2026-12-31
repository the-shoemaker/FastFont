import FastFontCore
import SwiftUI

/// What the sidebar tells about a place while the pointer is on it: a few of its fonts, how many there are, and what can be done.
struct PlaceCard: View {
    let place: LibraryLocation, title: String, symbol: String
    var isAway = false
    private var library: Library { .shared }
    private var google: GoogleFonts { .shared }

    struct Line: Identifiable, Sendable { let id: String, name: String, sample: FontSample }
    struct Found: Sendable { var lines: [Line] = [], styles = 0, files = 0, size: Int64 = 0 }
    @State private var found: Found?

    var body: some View {
        let count = library.counts.places[place], shown = expected(count)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: isAway ? "externaldrive.badge.questionmark" : symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.system(size: 14, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text(kind).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            // Its room is there from the start, so the card doesn't grow while one looks at it.
            if shown > 0 {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(0..<shown, id: \.self) { i in
                        Group { if let line = found?.lines.dropFirst(i).first { FontLine(sample: line.sample, text: line.name, size: 20) } else { Color.clear } }.frame(height: 28)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10, style: .continuous))
            }
            if isAway { PartStatus("This folder can’t be reached right now. Active fonts stay on.", .problem).font(.system(size: 12)) }
            VStack(alignment: .leading, spacing: 6) { facts(count) }
            if let hint { Text(hint).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(16).frame(width: 292, alignment: .leading)
        .task(id: place) { found = await Self.find(place) }
    }

    private func expected(_ count: Library.Counts.One?) -> Int {
        switch place {
        case Browser.googlePlace: google.families.isEmpty ? 0 : 3
        case .playground: min(3, Browser.shared.compared.count)
        case .finder: 0
        default: min(3, count?.all ?? 0)
        }
    }

    @ViewBuilder private func facts(_ count: Library.Counts.One?) -> some View {
        switch place {
        case Browser.googlePlace:
            if !google.families.isEmpty { Fact("Families", google.families.count.formatted()) }
            Fact("Downloaded", google.downloaded.isEmpty ? String(localized: "None") : "\(google.downloaded.count), \(google.size(google.downloaded))")
            if !google.updates.isEmpty { Fact("Newer", String(localized: "\(google.updates.count) families")) }
            if let day = google.fetched { Fact("Last loaded", PartDate.recent(day)) }
        case .playground:
            Fact("Fonts", Browser.shared.compared.count.formatted())
        case .finder: EmptyView()
        default:
            Fact("Families", (count?.all ?? 0).formatted())
            if let count, count.all > 0 {
                Fact("Styles", found.map { $0.styles.formatted() } ?? " ")
                Fact("Active", count.on == 0 ? String(localized: "None") : count.on == found?.styles ? String(localized: "All") : String(localized: "\(count.on) styles"))
                Fact("Files", found.map { "\($0.files.formatted()), \($0.size.formatted(.byteCount(style: .file)))" } ?? " ")
            }
            if case .smartFilter(let id) = place, let f = library.document.smartFilters.first(where: { $0.id == id }) { Fact("Rules", FilterWords.list(f.criteria)) }
            if let path { Fact("Folder", path) }
            if library.isAutomatic(place) { Fact("New fonts", String(localized: "Activated automatically")) }
            if case .source(let id) = place, let day = library.document.sources.first(where: { $0.id == id })?.lastScan { Fact("Last read", PartDate.recent(day)) }
        }
    }
    private var path: String? {
        switch place {
        case .source(let id): library.document.sources.first { $0.id == id }.map { ($0.rootURL.path as NSString).abbreviatingWithTildeInPath }
        case .folder(let id, let path): library.document.sources.first { $0.id == id }.map { ($0.rootURL.appendingPathComponent(path).path as NSString).abbreviatingWithTildeInPath }
        default: nil
        }
    }
    private var kind: LocalizedStringKey {
        switch place {
        case .collection: "Collection"
        case .smartFilter: "Smart Filter"
        case .source, .folder: "Folder"
        case .playground: "Below each other, with the same text"
        case .finder: "From a picture, the screen or the camera"
        case Browser.googlePlace: "Free fonts to try and download"
        case .active: "On for every app on this Mac"
        case .recentlyAdded: "From the last 30 days"
        case .duplicates: "Styles that are in more than one file"
        case .issues: "Damaged and missing files"
        case .favorites: "The ones you like most"
        default: "Everything in your folders"
        }
    }
    private var hint: LocalizedStringKey? {
        switch place {
        case .active: "They stay on when FastFont is closed."
        case .favorites: "Drag fonts here to add them."
        case .playground: "Drag fonts here to compare them."
        case .finder: "Drop a picture with text here. FastFont looks for its font in your library and in Google Fonts."
        case .collection: library.isGroupOn(place) ? "The switch turns all of it off again. Drag fonts here to add them." : "The switch turns on all of it. Drag fonts here to add them."
        case .source, .folder, .smartFilter: library.isGroupOn(place) ? "The switch turns all of it off again." : "The switch turns on all of it."
        case Browser.googlePlace: "Double-click a family to try all of it. It’s only kept if you download it, switch it on or put it somewhere."
        default: nil
        }
    }

    private static func find(_ place: LibraryLocation) async -> Found {
        let library = Library.shared
        switch place {
        case Browser.googlePlace: return Found(lines: ["Sans Serif", "Serif", "Handwriting"].compactMap { kind in GoogleFonts.shared.families.filter { $0.category == kind }.min { $0.popularity < $1.popularity } }.map { Line(id: $0.id, name: $0.name, sample: .google($0)) })
        case .playground: return Found(lines: Browser.shared.compared.prefix(3).map { Line(id: $0.id, name: $0.family, sample: .face($0)) })
        case .finder: return Found(lines: [])
        default: break
        }
        let fonts = library.fonts, document = library.document, active = library.active
        return await Task.detached(priority: .userInitiated) {
            let faces = FontQuery.fonts(at: place, library: fonts, document: document, active: active)
            var sizes: [String: Int64] = [:], best: [String: FontFace] = [:], order: [String] = []
            func distance(_ f: FontFace) -> Int { abs(f.weight - 400) + (f.traits.contains(.italic) ? 1000 : 0) }
            for f in faces {
                sizes[f.fileID] = f.size
                guard f.health == .valid, !f.family.hasPrefix(".") else { continue }
                if let old = best[f.familyKey] { if distance(f) < distance(old) { best[f.familyKey] = f } } else { best[f.familyKey] = f; order.append(f.familyKey) }
            }
            // A collection knows no order of its own.
            order.sort()
            // From the beginning, the middle and further on, so that it isn't three relatives.
            let picks = order.count <= 3 ? Array(order.indices) : [order.count / 8, order.count / 2, order.count * 7 / 8]
            let lines = picks.compactMap { best[order[$0]] }.map { Line(id: $0.id, name: $0.family, sample: .face($0)) }
            return Found(lines: lines, styles: faces.count, files: sizes.count, size: sizes.values.reduce(0, +))
        }.value
    }
}
