import AppKit
import FastFontCore
import SwiftUI

/// The one main window, with a toolbar that can be changed by right-clicking it.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    static let shared = MainWindow()
    private(set) var window: NSWindow?
    static var kind: NSWindow.Type = NSWindow.self, present: ((NSWindow) -> Void)?
    let sidebar = SidebarState(usual: 220, widths: 180...340, leastPage: 460, defaults: Place.defaults, key: "mainSidebar")
    private var filters: NSPopover?
    private var fieldWidth: NSLayoutConstraint?, room: CGFloat = 0
    /// How much of the title bar the buttons and the search field need.
    private(set) var taken: CGFloat = 460
    private weak var field: NSSearchField?
    private var items: [NSToolbarItem.Identifier: NSToolbarItem] = [:]

    func show() {
        let w = window ?? make()
        window = w
        if w.isMiniaturized { w.deminiaturize(nil) }
        if let present = Self.present { present(w); return }
        w.makeKeyAndOrderFront(nil)
    }

    private func make() -> NSWindow {
        let w = Self.kind.init(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "FastFont"; w.isReleasedWhenClosed = false; w.tabbingMode = .disallowed; w.identifier = NSUserInterfaceItemIdentifier("main")
        let bar = NSToolbar(identifier: "main-2")
        bar.delegate = self; bar.displayMode = .iconOnly; bar.allowsUserCustomization = true; bar.autosavesConfiguration = Place.test == nil
        w.toolbar = bar
        // New since 1.0. A toolbar that was changed before gets the button once, and keeps it only if nobody takes it out.
        if !Place.defaults.bool(forKey: "toolbarKnowsAdd") {
            Place.defaults.set(true, forKey: "toolbarKnowsAdd")
            if !bar.items.contains(where: { $0.itemIdentifier == ID.add }) { bar.insertItem(withItemIdentifier: ID.add, at: bar.items.firstIndex { $0.itemIdentifier == ID.search } ?? bar.items.count) }
        }
        SidebarState.prepare(w, sidebar)
        w.toolbarStyle = .unified
        let host = NSHostingView(rootView: MainRoot(sidebar: sidebar).frame(minWidth: 700, maxWidth: .infinity, minHeight: 440, maxHeight: .infinity))
        host.sizingOptions = [.minSize, .maxSize]
        w.contentView = host
        w.setContentSize(NSSize(width: 1180, height: 760)); w.center()
        if Place.test == nil { w.setFrameUsingName("main"); w.setFrameAutosaveName("main") }
        w.delegate = self
        w.initialFirstResponder = nil
        Browser.shared.focusSearch = { [weak self] in self?.search() }
        follow()
        return w
    }
    func windowWillClose(_ notification: Notification) { QuickLook.close() }

    /// Below this the title needs the room more. Adding fonts is also in the menu.
    private static let addRoom: CGFloat = 540
    /// The search field gives way in a small window, so that it never lies over the title or the sidebar.
    func fit(_ width: CGFloat, isOpen: Bool) {
        let hasInspector = width >= MainPage.inspectorRoom, hasAdd = width >= Self.addRoom, buttons: CGFloat = (hasInspector ? 262 : 212) + (hasAdd ? 44 : 0)
        let field = min(max(width - (isOpen ? 0 : 118) - buttons - 104, 130), 240)
        taken = field + buttons + 10
        room = width
        if fieldWidth?.constant != field { fieldWidth?.constant = field }
        items[ID.add]?.isHidden = !hasAdd
        items[ID.inspector]?.isHidden = !hasInspector || !Browser.shared.hasList
    }

    // MARK: Toolbar

    private enum ID {
        static let search = NSToolbarItem.Identifier("search"), filter = NSToolbarItem.Identifier("filter"), sort = NSToolbarItem.Identifier("sort"), mode = NSToolbarItem.Identifier("mode"), inspector = NSToolbarItem.Identifier("inspector")
        static let add = NSToolbarItem.Identifier("addFonts"), details = NSToolbarItem.Identifier("details"), compare = NSToolbarItem.Identifier("compare"), favorite = NSToolbarItem.Identifier("favorite"), reveal = NSToolbarItem.Identifier("reveal"), toggle = NSToolbarItem.Identifier("toggle"), folder = NSToolbarItem.Identifier("addFolder"), collection = NSToolbarItem.Identifier("newCollection"), scan = NSToolbarItem.Identifier("scan")
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, ID.add, ID.search, ID.filter, ID.sort, .space, ID.mode, .space, ID.inspector] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [ID.add, ID.search, ID.filter, ID.sort, ID.mode, ID.inspector, ID.toggle, ID.details, ID.compare, ID.favorite, ID.reveal, ID.folder, ID.collection, ID.scan, .flexibleSpace, .space] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar inserted: Bool) -> NSToolbarItem? {
        let item: NSToolbarItem
        switch id {
        case ID.search:
            let s = NSSearchToolbarItem(itemIdentifier: id)
            s.searchField.placeholderString = String(localized: "Search"); s.searchField.delegate = self; s.preferredWidthForSearchField = 210; s.resignsFirstResponderWithCancel = true
            s.label = String(localized: "Search"); s.paletteLabel = s.label
            if inserted { field = s.searchField; s.searchField.stringValue = Browser.shared.search; fieldWidth = s.searchField.widthAnchor.constraint(equalToConstant: 210); fieldWidth?.priority = .init(999); fieldWidth?.isActive = true }
            item = s
        case ID.sort:
            let m = NSMenuToolbarItem(itemIdentifier: id), menu = NSMenu()
            m.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: nil); m.showsIndicator = false; menu.delegate = self; m.menu = menu
            m.label = String(localized: "Sort"); m.paletteLabel = m.label; m.toolTip = String(localized: "Sort by"); m.isBordered = true
            item = m
        case ID.mode:
            let g = NSToolbarItemGroup(itemIdentifier: id, images: [NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: String(localized: "Grid"))!, NSImage(systemSymbolName: "list.bullet", accessibilityDescription: String(localized: "List"))!],
                                       selectionMode: .selectOne, labels: [String(localized: "Grid"), String(localized: "List")], target: self, action: #selector(mode(_:)))
            g.label = String(localized: "View"); g.paletteLabel = g.label; g.selectedIndex = Prefs.shared.mode == .grid ? 0 : 1; g.toolTip = String(localized: "Grid or list (⌘1, ⌘2)")
            item = g
        case ID.filter: item = button(id, String(localized: "Filter"), "line.3.horizontal.decrease", #selector(showFilters(_:)))
        case ID.inspector: item = button(id, String(localized: "Inspector"), "sidebar.right", #selector(AppMenu.toggleInspector(_:)), AppMenu.shared)
        case ID.details: item = button(id, String(localized: "Details"), "info.circle", #selector(AppMenu.showDetails(_:)), AppMenu.shared)
        case ID.compare: item = button(id, String(localized: "Compare"), "rectangle.split.1x2", #selector(AppMenu.compare(_:)), AppMenu.shared)
        case ID.favorite: item = button(id, String(localized: "Favorite"), "heart", #selector(AppMenu.favorite(_:)), AppMenu.shared)
        case ID.reveal: item = button(id, String(localized: "Show in Finder"), "folder", #selector(AppMenu.reveal(_:)), AppMenu.shared)
        case ID.toggle: item = button(id, String(localized: "Activate or Deactivate"), "checkmark.circle", #selector(AppMenu.toggleFonts(_:)), AppMenu.shared)
        case ID.add: item = button(id, String(localized: "Add Fonts"), "plus", #selector(AppMenu.addFonts(_:)), AppMenu.shared)
        case ID.folder: item = button(id, String(localized: "Add Folder"), "folder.badge.plus", #selector(AppMenu.addFolder(_:)), AppMenu.shared)
        case ID.collection: item = button(id, String(localized: "New Collection"), "rectangle.stack.badge.plus", #selector(AppMenu.newCollection(_:)), AppMenu.shared)
        case ID.scan: item = button(id, String(localized: "Look for Changes"), "arrow.clockwise", #selector(AppMenu.scan(_:)), AppMenu.shared)
        default: return nil
        }
        if inserted { items[id] = item }
        return item
    }
    private func button(_ id: NSToolbarItem.Identifier, _ title: String, _ symbol: String, _ action: Selector, _ target: AnyObject? = nil) -> NSToolbarItem {
        let i = NSToolbarItem(itemIdentifier: id)
        i.label = title; i.paletteLabel = title; i.toolTip = title; i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title); i.isBordered = true; i.target = target ?? self; i.action = action
        return i
    }

    /// Keeps the toolbar in step with what is shown.
    private func follow() {
        withObservationTracking {
            let b = Browser.shared, p = Prefs.shared
            if let field, field.stringValue != b.search { field.stringValue = b.search }
            field?.placeholderString = b.isGoogle ? String(localized: "Search Google Fonts") : String(localized: "Search")
            (items[ID.mode] as? NSToolbarItemGroup)?.selectedIndex = p.mode == .grid ? 0 : 1
            let n = b.filterCount, isLibrary = !b.isGoogle && b.hasList
            if let f = items[ID.filter] { f.badge = n > 0 && isLibrary ? .count(n) : nil; f.isEnabled = isLibrary; f.isHidden = !isLibrary }
            for id in [ID.sort, ID.mode] { items[id]?.isHidden = !b.hasList }
            items[ID.inspector]?.isHidden = !b.hasList || room > 0 && room < MainPage.inspectorRoom
            items[ID.search]?.isHidden = !b.hasList
        } onChange: { Task { @MainActor in MainWindow.shared.follow() } }
    }

    func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSSearchField { Browser.shared.search = f.stringValue } }
    /// Down and Return go on to the fonts that were found.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.moveDown(_:)) || selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        let b = Browser.shared
        if b.selection.isEmpty, let first = b.items.first { b.selection = [first.id] }
        b.focusList?()
        return true
    }
    func search() {
        if !Browser.shared.hasList { Browser.shared.go(.all) }
        if let s = items[ID.search] as? NSSearchToolbarItem, window?.toolbar?.items.contains(s) == true { s.beginSearchInteraction() }
    }
    @objc private func mode(_ sender: NSToolbarItemGroup) { Prefs.shared.mode = sender.selectedIndex == 0 ? .grid : .list }
    @objc func showFilters(_ sender: Any?) {
        if let filters, filters.isShown { filters.close(); return }
        guard let item = items[ID.filter], window?.toolbar?.items.contains(item) == true else { return }
        let p = NSPopover()
        let panel = NSHostingController(rootView: FilterPanel { [weak p] in p?.close() })
        // The popover has to know its size before it opens. Otherwise it's placed for another one and ends up away from the button, with its content moved.
        panel.sizingOptions = []; panel.view.frame.size = FilterPanel.size
        p.behavior = .transient; p.contentViewController = panel; p.contentSize = FilterPanel.size
        p.show(relativeTo: item); filters = p
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let b = Browser.shared
        if b.isGoogle {
            let names: [(Browser.GoogleSort, String)] = [(.popular, String(localized: "Popular")), (.trending, String(localized: "Trending")), (.newest, String(localized: "Newest")), (.name, String(localized: "Name"))]
            for (s, name) in names { menu.addItem(MenuAction(name, on: b.google.sort == s) { b.google.sort = s }) }
        } else {
            let names: [(FontQuery.Sort, String)] = [(.name, String(localized: "Name")), (.status, String(localized: "Active First")), (.added, String(localized: "Recently Added")), (.styles, String(localized: "Number of Styles")), (.copies, String(localized: "Number of Copies")), (.source, String(localized: "Folder"))]
            for (s, name) in names { menu.addItem(MenuAction(name, on: b.sort == s) { b.sort = s }) }
            menu.addItem(.separator()); menu.addItem(MenuAction(String(localized: "Reverse Order"), on: b.isReversed) { b.isReversed.toggle() })
        }
        // A toolbar menu shows its first entry only when it opens from a pull-down button.
    }
}

private struct MainRoot: View {
    let sidebar: SidebarState
    var body: some View { SidebarSplit(state: sidebar) { Sidebar() } page: { MainPage(sidebar: sidebar) }.modifier(WearsColours(colours: Stage.worn) { MainWindow.shared.window }) }
}
