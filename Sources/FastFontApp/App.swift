import AppKit
import FastFontCore
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, @preconcurrency NSServicesMenuRequestor {
    static let shared = AppDelegate()
    static func main() {
        let app = NSApplication.shared
        app.delegate = shared
        app.run()
    }
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.mainMenu = AppMenu.shared.make()
        Prefs.shared.applyLook()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Browser.shared.start()
        Trials.clear(); AddFonts.clear()
        #if DEV
        if DevTools.start() { return }
        #endif
        let isNew = !Screens.usedBefore
        _ = Updater.shared // before the welcome, which asks about it
        // Opened by macOS after logging in: nobody asked for a window yet. It comes with a click in the Dock.
        if isNew || !isLogin { MainWindow.shared.show(); NSApp.activate() }
        Screens.shared.start(isNewUser: isNew)
        Task { await Library.shared.open(); await GoogleFonts.shared.open(); Self.tidy() }
    }
    private var isLogin: Bool {
        guard let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == kAEOpenApplication else { return false }
        return e.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
    /// Pictures of previews from before version 1. They only take up space.
    private static func tidy() {
        guard Place.test == nil else { return }
        let old = Place.cache.appendingPathComponent("Previews-v1")
        Task.detached(priority: .background) { try? FileManager.default.removeItem(at: old) }
    }
    /// Once a day at most, and only if looking for updates is on.
    func applicationDidBecomeActive(_ notification: Notification) { if MainWindow.shared.window?.isVisible == true { Screens.shared.check() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { Prefs.shared.quitsWithWindow }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { MainWindow.shared.show(); return true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    func application(_ application: NSApplication, open urls: [URL]) {
        MainWindow.shared.show()
        Task {
            while !Library.shared.isLoaded { try? await Task.sleep(for: .milliseconds(50)) }
            FileDrop.take(urls)
        }
    }
    /// Edit, Paste on the page that finds fonts. Whoever is typing gets it first.
    @objc func paste(_ sender: Any?) { PictureSource.paste() }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { i.action != #selector(paste(_:)) || Browser.shared.place == .finder && PictureSource.canPaste }
    /// Take a photo with an iPhone, from the system's own menu for it.
    @objc func validRequestor(forSendType send: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        returnType.map { NSImage.imageTypes.contains($0.rawValue) } == true ? self : nil
    }
    func readSelection(from board: NSPasteboard) -> Bool { MainWindow.shared.show(); return PictureSource.paste(board) }
    func writeSelection(to board: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard Library.shared.isLoaded else { return .terminateNow }
        Task { await Library.shared.finish(); Trials.clear(); AddFonts.clear(); NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

/// The menu bar. What can't be done right now is grey.
@MainActor
final class AppMenu: NSObject, NSMenuItemValidation, NSToolbarItemValidation {
    static let shared = AppMenu()
    private var library: Library { .shared }
    private var browser: Browser { .shared }

    static func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true; panel.prompt = String(localized: "Add")
        panel.message = String(localized: "Choose folders with fonts. The files stay where they are.")
        if panel.runModal() == .OK { MainWindow.shared.show(); Library.shared.addFolders(panel.urls) }
    }

    func make() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ fill: (NSMenu) -> Void) { let i = NSMenuItem(), m = NSMenu(title: title); fill(m); i.submenu = m; bar.addItem(i) }
        func own(_ m: NSMenu, _ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, _ symbol: String? = nil) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods; i.target = self
            if let symbol { i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            m.addItem(i)
        }
        func system(_ m: NSMenu, _ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) { let i = m.addItem(withTitle: title, action: action, keyEquivalent: key); i.keyEquivalentModifierMask = mods }

        menu("FastFont") { m in
            own(m, String(localized: "About FastFont"), #selector(about(_:)))
            if Updater.shared.isThere { own(m, String(localized: "Check for Updates…"), #selector(updates(_:))) }
            m.addItem(.separator())
            own(m, String(localized: "Settings…"), #selector(settings(_:)), ",")
            m.addItem(.separator())
            let services = NSMenu(title: String(localized: "Services")), i = m.addItem(withTitle: services.title, action: nil, keyEquivalent: ""); i.submenu = services; NSApp.servicesMenu = services
            m.addItem(.separator())
            system(m, String(localized: "Hide FastFont"), #selector(NSApplication.hide(_:)), "h")
            system(m, String(localized: "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
            system(m, String(localized: "Show All"), #selector(NSApplication.unhideAllApplications(_:)))
            m.addItem(.separator())
            system(m, String(localized: "Quit FastFont"), #selector(NSApplication.terminate(_:)), "q")
        }
        menu(String(localized: "File")) { m in
            own(m, String(localized: "Add Fonts…"), #selector(addFonts(_:)), "o", .command, "plus")
            own(m, String(localized: "Add Folder…"), #selector(addFolder(_:)), "o", [.command, .shift], "folder.badge.plus")
            own(m, String(localized: "New Collection…"), #selector(newCollection(_:)), "n", [.command, .option], "rectangle.stack.badge.plus")
            for app in MoveIn.App.allCases where MoveIn.isThere(app) { let i = MenuAction(String(localized: "Import from \(app.name)…"), on: false) { MoveIn.start(app) }; i.image = NSImage(systemSymbolName: "square.and.arrow.down.on.square", accessibilityDescription: nil); m.addItem(i) }
            own(m, String(localized: "Save as Smart Filter…"), #selector(newFilter(_:)), "", .command, "line.3.horizontal.decrease.circle")
            m.addItem(.separator())
            let picture = NSMenuItem(title: String(localized: "Find a Font in a Picture"), action: nil, keyEquivalent: ""), ways = NSMenu(title: picture.title)
            own(ways, String(localized: "Choose Picture…"), #selector(choosePicture(_:)), "p", [.command, .shift], "photo"); own(ways, String(localized: "Part of the Screen"), #selector(screenPicture(_:)), "4", [.command, .option], "rectangle.dashed")
            own(ways, String(localized: "Camera"), #selector(cameraPicture(_:)), "", .command, "camera"); own(ways, String(localized: "Paste Picture"), #selector(pastePicture(_:)), "v", [.command, .shift], "doc.on.clipboard")
            // macOS fills this one with the iPhones and iPads that are near.
            let phone = NSMenuItem(title: String(localized: "Import from iPhone"), action: nil, keyEquivalent: ""); phone.identifier = NSMenuItem.importFromDeviceIdentifier; ways.addItem(phone)
            picture.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: nil); picture.submenu = ways; m.addItem(picture)
            m.addItem(.separator())
            own(m, String(localized: "Look for Changes"), #selector(scan(_:)), "r", [.command, .shift], "arrow.clockwise")
            own(m, String(localized: "Clean Up Duplicates…"), #selector(cleanUp(_:)), "", .command, "square.on.square")
            own(m, String(localized: "Export Library…"), #selector(export(_:)), "e", [.command, .shift], "square.and.arrow.up")
            m.addItem(.separator())
            system(m, String(localized: "Close"), #selector(NSWindow.performClose(_:)), "w")
        }
        menu(String(localized: "Edit")) { m in
            own(m, String(localized: "Undo"), #selector(undo(_:)), "z"); own(m, String(localized: "Redo"), #selector(redo(_:)), "z", [.command, .shift])
            m.addItem(.separator())
            system(m, String(localized: "Cut"), #selector(NSText.cut(_:)), "x"); system(m, String(localized: "Copy"), #selector(NSText.copy(_:)), "c"); system(m, String(localized: "Paste"), #selector(NSText.paste(_:)), "v"); system(m, String(localized: "Select All"), #selector(NSResponder.selectAll(_:)), "a")
            m.addItem(.separator())
            own(m, String(localized: "Find"), #selector(find(_:)), "f", .command, "magnifyingglass")
        }
        menu(String(localized: "View")) { m in
            own(m, String(localized: "Grid"), #selector(grid(_:)), "1", .command, "square.grid.2x2"); own(m, String(localized: "List"), #selector(list(_:)), "2", .command, "list.bullet")
            m.addItem(.separator())
            own(m, String(localized: "Larger Previews"), #selector(larger(_:)), "+"); own(m, String(localized: "Smaller Previews"), #selector(smaller(_:)), "-")
            m.addItem(.separator())
            own(m, String(localized: "Filters…"), #selector(filters(_:)), "f", [.command, .option], "line.3.horizontal.decrease")
            own(m, String(localized: "Show Sidebar"), #selector(sidebar(_:)), "s", [.command, .control], "sidebar.left"); own(m, String(localized: "Show Inspector"), #selector(toggleInspector(_:)), "i", [.command, .option], "sidebar.right")
            m.addItem(.separator())
            system(m, String(localized: "Customize Toolbar…"), #selector(NSWindow.runToolbarCustomizationPalette(_:)))
            system(m, String(localized: "Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        }
        menu(String(localized: "Font")) { m in
            own(m, String(localized: "Activate"), #selector(activate(_:)), "a", [.command, .option], "checkmark.circle"); own(m, String(localized: "Deactivate"), #selector(deactivate(_:)), "d", [.command, .option], "circle.slash")
            m.addItem(.separator())
            own(m, String(localized: "Quick Look"), #selector(quickLook(_:)), "y", .command, "eye"); own(m, String(localized: "Show Details"), #selector(showDetails(_:)), "i", .command, "info.circle"); own(m, String(localized: "Compare"), #selector(compare(_:)), "k", .command, "rectangle.split.1x2")
            own(m, String(localized: "Add to Favorites"), #selector(favorite(_:)), "l", .command, "heart")
            let add = NSMenuItem(title: String(localized: "Add to Collection"), action: nil, keyEquivalent: ""); add.submenu = NSMenu(); add.submenu?.delegate = self; add.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: nil); m.addItem(add)
            m.addItem(.separator())
            own(m, String(localized: "Show in Finder"), #selector(reveal(_:)), "r", [.command, .option], "folder"); own(m, String(localized: "Copy Path"), #selector(copyPath(_:)), "c", [.command, .option], "doc.on.doc"); own(m, String(localized: "Copy Files to Downloads"), #selector(copyFiles(_:)), "s", [.command, .option], "square.and.arrow.down")
            m.addItem(.separator())
            own(m, String(localized: "Remove Download"), #selector(removeDownload(_:)), "", .command, "trash")
        }
        menu(String(localized: "Window")) { m in
            system(m, String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"); system(m, String(localized: "Zoom"), #selector(NSWindow.performZoom(_:)))
            m.addItem(.separator())
            own(m, "FastFont", #selector(mainWindow(_:)), "0")
            system(m, String(localized: "Bring All to Front"), #selector(NSApplication.arrangeInFront(_:)))
            NSApp.windowsMenu = m
        }
        menu(String(localized: "Help")) { m in own(m, String(localized: "Help and Feedback"), #selector(help(_:)), "", .command, "questionmark.bubble"); NSApp.helpMenu = m }
        return bar
    }

    // MARK: What the entries do

    /// Whatever is being typed has its own steps back.
    private var typing: UndoManager? { (NSApp.keyWindow?.firstResponder as? NSText)?.undoManager }
    @objc func undo(_ s: Any?) { if let t = typing { t.undo() } else { library.undo.undo() } }
    @objc func redo(_ s: Any?) { if let t = typing { t.redo() } else { library.undo.redo() } }
    @objc func about(_ s: Any?) { AppSettings.show("about") }
    @objc func updates(_ s: Any?) { Updater.shared.look() }
    @objc func settings(_ s: Any?) { AppSettings.show() }
    @objc func addFonts(_ s: Any?) { AddFonts.choose() }
    @objc func addFolder(_ s: Any?) { Self.addFolder() }
    @objc func choosePicture(_ s: Any?) { PictureSource.choose() }
    @objc func screenPicture(_ s: Any?) { PictureSource.screen() }
    @objc func cameraPicture(_ s: Any?) { MainWindow.shared.show(); browser.go(.finder); CameraSheet.isOpen.wrappedValue = true }
    @objc func pastePicture(_ s: Any?) { MainWindow.shared.show(); PictureSource.paste() }
    @objc func newCollection(_ s: Any?) { let b = browser; if b.selection.isEmpty { NameSheet.newCollection() } else { b.with(b.selected) { NameSheet.newCollection(with: Set($0.map(\.id))) } } }
    @objc func newFilter(_ s: Any?) { NameSheet.newFilter(browser.wanted) }
    @objc func cleanUp(_ s: Any?) { Merge.start() }
    @objc func scan(_ s: Any?) { Task { await library.scanAll() } }
    @objc func export(_ s: Any?) { library.export() }
    @objc func find(_ s: Any?) { MainWindow.shared.show(); MainWindow.shared.search() }
    @objc func grid(_ s: Any?) { Prefs.shared.mode = .grid }
    @objc func list(_ s: Any?) { Prefs.shared.mode = .list }
    @objc func larger(_ s: Any?) { Prefs.shared.size = min(Prefs.shared.size + 6, Prefs.sizes.upperBound) }
    @objc func smaller(_ s: Any?) { Prefs.shared.size = max(Prefs.shared.size - 6, Prefs.sizes.lowerBound) }
    @objc func filters(_ s: Any?) { MainWindow.shared.showFilters(s) }
    @objc func sidebar(_ s: Any?) { MainWindow.shared.sidebar.toggle() }
    @objc func toggleInspector(_ s: Any?) { Prefs.shared.showsInspector.toggle() }
    @objc func activate(_ s: Any?) { browser.setOn(true, browser.selected) }
    @objc func deactivate(_ s: Any?) { browser.setOn(false, browser.selected) }
    @objc func toggleFonts(_ s: Any?) { browser.toggle(browser.selected) }
    @objc func quickLook(_ s: Any?) { QuickLook.toggle() }
    @objc func showDetails(_ s: Any?) { if let i = browser.selected.first { DetailsWindow.show(i) } }
    @objc func compare(_ s: Any?) { browser.compare(browser.selected) }
    @objc func favorite(_ s: Any?) { browser.with(browser.selected) { self.library.toggleFavorite($0) } }
    @objc func reveal(_ s: Any?) { library.reveal(browser.selectedFaces) }
    @objc func copyPath(_ s: Any?) { library.copyPath(browser.selectedFaces) }
    @objc func copyFiles(_ s: Any?) { library.copyFiles(browser.selectedFaces) }
    private var downloads: Set<String> { !browser.hasList ? [] : Set(browser.selectedFaces.compactMap(GoogleFonts.download)) }
    @objc func removeDownload(_ s: Any?) { GoogleFonts.shared.remove(downloads) }
    @objc func mainWindow(_ s: Any?) { MainWindow.shared.show() }
    @objc func help(_ s: Any?) { if let url = About.app.support { NSWorkspace.shared.open(url) } }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        let p = Prefs.shared, hasList = browser.hasList
        switch i.action {
        case #selector(undo(_:)):
            if let t = typing { i.title = String(localized: "Undo"); return t.canUndo }
            i.title = library.undo.canUndo ? library.undo.undoMenuItemTitle : String(localized: "Undo"); return library.undo.canUndo
        case #selector(redo(_:)):
            if let t = typing { i.title = String(localized: "Redo"); return t.canRedo }
            i.title = library.undo.canRedo ? library.undo.redoMenuItemTitle : String(localized: "Redo"); return library.undo.canRedo
        case #selector(grid(_:)): i.state = p.mode == .grid ? .on : .off; return hasList
        case #selector(list(_:)): i.state = p.mode == .list ? .on : .off; return hasList
        case #selector(sidebar(_:)): i.title = MainWindow.shared.sidebar.isOpen ? String(localized: "Hide Sidebar") : String(localized: "Show Sidebar"); return true
        case #selector(toggleInspector(_:)): i.title = p.showsInspector ? String(localized: "Hide Inspector") : String(localized: "Show Inspector"); return hasList
        case #selector(favorite(_:)): i.title = library.isFavorite(browser.selectedFaces) ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites")
        default: break
        }
        return can(i.action)
    }
    func validateToolbarItem(_ i: NSToolbarItem) -> Bool { can(i.action) }
    private func can(_ action: Selector?) -> Bool {
        let chosen = browser.hasList ? browser.selection.count : 0
        switch action {
        case #selector(activate(_:)), #selector(compare(_:)), #selector(favorite(_:)), #selector(toggleFonts(_:)), #selector(quickLook(_:)): return chosen > 0
        case #selector(deactivate(_:)), #selector(reveal(_:)), #selector(copyPath(_:)), #selector(copyFiles(_:)): return chosen > 0 && !browser.selectedFaces.isEmpty
        case #selector(showDetails(_:)): return chosen == 1
        case #selector(removeDownload(_:)): return chosen > 0 && GoogleFonts.shared.busy.isEmpty && !downloads.isEmpty
        case #selector(scan(_:)): return !library.document.sources.isEmpty && library.scanning.isEmpty
        case #selector(cleanUp(_:)): return library.fonts.duplicateCount > 0 && Merge.now.sheet == nil
        case #selector(newFilter(_:)): return !browser.isGoogle && browser.wanted != SmartFilterCriteria()
        case #selector(filters(_:)): return !browser.isGoogle && browser.hasList
        case #selector(toggleInspector(_:)): return browser.hasList
        case #selector(pastePicture(_:)): return PictureSource.canPaste
        default: return true
        }
    }
}

extension AppMenu: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard !browser.selection.isEmpty, let own = FontMenu.collections(browser.selected).submenu else { return }
        menu.autoenablesItems = false
        for i in own.items { own.removeItem(i); menu.addItem(i) }
    }
}
