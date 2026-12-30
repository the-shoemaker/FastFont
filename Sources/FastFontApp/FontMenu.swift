import AppKit
import FastFontCore

final class MenuAction: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ symbol: String? = nil, on: Bool = false, enabled: Bool = true, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(go), keyEquivalent: "")
        target = self; isEnabled = enabled; state = on ? .on : .off
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }
    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func go() { run() }
}

/// The menu of chosen fonts, the same in the grid, the list and the inspector.
@MainActor
enum FontMenu {
    static func make(_ items: [BrowserItem]) -> NSMenu {
        let menu = NSMenu(), browser = Browser.shared, library = Library.shared, faces = items.flatMap(\.faces)
        menu.autoenablesItems = false
        guard !items.isEmpty else { return menu }
        let toFetch = items.contains { if case .google(let f) = $0 { !GoogleFonts.shared.has(f) } else { false } }, state = toFetch ? .off : library.state(faces)
        if state != .on { menu.addItem(MenuAction(String(localized: "Activate"), "checkmark.circle") { browser.setOn(true, items) }) }
        if state != .off { menu.addItem(MenuAction(String(localized: "Deactivate"), "circle.slash") { browser.setOn(false, items) }) }
        if toFetch {
            menu.addItem(MenuAction(String(localized: "Download Only"), "arrow.down.circle") { GoogleFonts.shared.download(items.compactMap { if case .google(let f) = $0 { f } else { nil } }) })
        }
        menu.addItem(.separator())
        menu.addItem(MenuAction(String(localized: "Show Details"), "info.circle", enabled: items.count == 1) { DetailsWindow.show(items[0]) })
        menu.addItem(MenuAction(String(localized: "Compare"), "rectangle.split.1x2") { browser.compare(items) })
        let isFavorite = !toFetch && library.isFavorite(faces)
        menu.addItem(MenuAction(isFavorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites"), isFavorite ? "heart.slash" : "heart") { browser.with(items) { library.toggleFavorite($0) } })
        menu.addItem(collections(items))
        if case .collection(let id) = browser.place { menu.addItem(MenuAction(String(localized: "Remove from This Collection"), "minus.circle") { library.remove(faces, from: id) }) }
        menu.addItem(.separator())
        let there = !faces.isEmpty
        menu.addItem(MenuAction(String(localized: "Show in Finder"), "folder", enabled: there) { library.reveal(faces) })
        menu.addItem(MenuAction(String(localized: "Copy Path"), "doc.on.doc", enabled: there) { library.copyPath(faces) })
        menu.addItem(MenuAction(String(localized: "Copy Files to Downloads"), "square.and.arrow.down", enabled: there) { library.copyFiles(faces) })
        if items.count == 1, case .google(let f) = items[0], let url = page(f) { menu.addItem(MenuAction(String(localized: "Open on Google Fonts"), "safari") { NSWorkspace.shared.open(url) }) }
        let downloads = Set(faces.compactMap(GoogleFonts.download))
        if !downloads.isEmpty { menu.addItem(.separator()); menu.addItem(MenuAction(String(localized: "Remove Download"), "trash", enabled: GoogleFonts.shared.busy.isEmpty) { GoogleFonts.shared.remove(downloads) }) }
        return menu
    }
    static func page(_ f: GoogleFamily) -> URL? { URL(string: "https://fonts.google.com/specimen/" + f.name.replacingOccurrences(of: " ", with: "+")) }

    static func collections(_ items: [BrowserItem]) -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Add to Collection"), action: nil, keyEquivalent: ""), menu = NSMenu(), browser = Browser.shared
        item.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: nil)
        menu.autoenablesItems = false
        for c in Library.shared.document.collections { menu.addItem(MenuAction(c.name, "square.stack") { browser.with(items) { Library.shared.add($0, to: c.id) } }) }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        menu.addItem(MenuAction(String(localized: "New Collection…"), "plus") { browser.with(items) { faces in NameSheet.newCollection(with: Set(faces.map(\.id))) } })
        item.submenu = menu
        return item
    }
}
