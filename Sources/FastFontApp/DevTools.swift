#if DEV
import AppKit
import FastFontCore
import SwiftUI

/// Pictures and checks of the real app, for development. Only in builds with FASTFONT_DEV=1, and only with a test folder.
///   FASTFONT_TEST=<folder>   a library of its own, so nothing real is touched
///   FASTFONT_SHOTS=<folder>  takes pictures of every page
///   FASTFONT_DEMO=<folder>   the pictures for the README instead, with the fonts in this folder and an empty library
///   FASTFONT_FLOW=1          goes through the main tasks and checks the results. FASTFONT_FLOW=add only adds fonts
///   FASTFONT_UPDATE=1        gets the newest version from the feed and quits, so that it is installed. With FASTFONT_UPDATES=1
///   FASTFONT_SPEED=1         measures scrolling, searching and switching
@MainActor
enum DevTools {
    /// Behind the desktop picture, so nobody is disturbed, and still drawn like a window in front.
    final class TestWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        override var canBecomeKey: Bool { true }
        /// Coloured like the active window, without taking the focus from anybody.
        @objc(_hasActiveAppearance) func looksActive() -> Bool { true }
        @objc(_hasKeyAppearance) func looksKey() -> Bool { true }
        @objc(_hasMainAppearance) func looksMain() -> Bool { true }
        static func looksLikeActiveApp() {
            guard let m = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)) else { return }
            let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
            method_setImplementation(m, imp_implementationWithBlock(yes))
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        }
        override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    }
    private typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> CGImage?
    private static let shot = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Shot.self)
    private static var env: [String: String] { ProcessInfo.processInfo.environment }
    private static var failed = 0
    private static var begun = Date()

    static func start() -> Bool {
        guard Place.test != nil, env["FASTFONT_SHOTS"] != nil || env["FASTFONT_FLOW"] != nil || env["FASTFONT_SPEED"] != nil || env["FASTFONT_UPDATE"] != nil || env["FASTFONT_CLICKS"] != nil else { return false }
        // FASTFONT_REAL=1: ordinary windows in front and an active app, for what depends on that. Better not on a Mac somebody is using.
        let isReal = env["FASTFONT_REAL"] != nil
        if isReal { NSApp.activate(ignoringOtherApps: true) } else { NSApp.setActivationPolicy(.accessory) }
        let behind: (NSWindow) -> Void = { w in w.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1); w.collectionBehavior = [.canJoinAllSpaces]; w.orderFrontRegardless() }
        if !isReal {
            MainWindow.kind = TestWindow.self; MainWindow.present = behind; DetailsWindow.present = behind; Tips.present = behind
            AppSettings.window = AppSettings.make(TestWindow.self); AppSettings.window.present = behind
        }
        if env["FASTFONT_DEMO"] != nil, !isReal { TestWindow.looksLikeActiveApp() }
        Ask.answer = true; begun = Date()
        MainWindow.shared.show()
        Task {
            Task { while !Library.shared.isLoaded { await wait(0.002) }; print("loaded: \(ms(begun)) ms, \(memory()) MB"); while !Browser.shared.isReady { await wait(0.002) }; print("fonts shown: \(ms(begun)) ms") }
            await Library.shared.open()
            print("open: \(ms(begun)) ms, \(memory()) MB, \(Library.shared.fonts.faces.count) styles, \(Library.shared.fonts.families.count) families, \(Library.shared.active.count) files on")
            await Browser.shared.settled()
            if let to = env["FASTFONT_SHOTS"], env["FASTFONT_FONTBASE"] == nil { if let fonts = env["FASTFONT_DEMO"] { await readme(to, fonts) } else { await pictures(to) } }
            if env["FASTFONT_FLOW"] == nil, env["FASTFONT_FONTBASE"] != nil { await moving(env["FASTFONT_SHOTS"]) }
            if env["FASTFONT_CLICKS"] != nil { await clicks() }
            if env["FASTFONT_FLOW"] == "find" { await finding() } else if env["FASTFONT_FLOW"] == "merge" { await merging(); await tidying() } else if env["FASTFONT_FLOW"] == "add" { await adding() } else if env["FASTFONT_FLOW"] != nil { await flow(); await filters(); await finding(); await clicks(); await merging(); await tidying() }
            if env["FASTFONT_UPDATE"] != nil { await update(); return }
            if env["FASTFONT_SPEED"] != nil { await speed() }
            print(failed == 0 ? "ALL GOOD" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
        }
        return true
    }
    private static func ms(_ s: Double) -> String { "\(Int(s * 1000)) ms" }
    private static func ms(_ since: Date) -> Int { Int(Date().timeIntervalSince(since) * 1000) }
    private static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private static func check(_ name: String, _ ok: Bool) { if !ok { failed += 1 }; print((ok ? "ok    " : "FAIL  ") + name) }
    private static func until(_ s: Double = 20, _ done: () -> Bool) async -> Bool { let end = Date().addingTimeInterval(s); while Date() < end { if done() { return true }; await wait(0.05) }; return done() }
    private static func save(_ w: NSWindow?, _ to: String, _ name: String) {
        guard let w, let image = shot(.null, 8, UInt32(w.windowNumber), 1) else { print("no picture: \(name)"); return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(to)/\(name).png"))
    }
    private static func find<V: NSView>(_ kind: V.Type, in v: NSView?) -> V? { guard let v else { return nil }; if let own = v as? V { return own }; for s in v.subviews { if let f = find(kind, in: s) { return f } }; return nil }

    /// A drag without a mouse: takes what the grid really hands over and drops it on every row of the sidebar.
    private final class Drag: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard, draggingDestinationWindow: NSWindow?, draggingLocation: NSPoint
        init(_ p: NSPasteboard, _ w: NSWindow, _ at: NSPoint) { draggingPasteboard = p; draggingDestinationWindow = w; draggingLocation = at }
        var draggingSourceOperationMask: NSDragOperation { [.copy, .generic, .move] }
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        var draggingFormation: NSDraggingFormation = .none
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func slideDraggedImage(to p: NSPoint) {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        func resetSpringLoading() {}
    }
    private static func drop(_ grid: NSCollectionView) async {
        let lib = Library.shared, b = Browser.shared, kept = b.compared, path = IndexPath(item: 3, section: 0), faces = b.items[3].faces
        guard let window = MainWindow.shared.window, let content = window.contentView, !lib.isFavorite(faces), let item = grid.delegate?.collectionView?(grid, pasteboardWriterForItemAt: path) else { return check("something to drag", false) }
        let c = lib.newCollection("Drop"); b.go(.all); await b.settled(); await wait(0.5)
        let board = NSPasteboard(name: .init("ch.fastfont.check")); board.clearContents(); board.writeObjects([item])
        func all(_ v: NSView) -> [NSView] { (v.registeredDraggedTypes.isEmpty ? [] : [v]) + v.subviews.flatMap(all) }
        let targets = all(content), height = content.bounds.height
        FontListCoordinator.dragged = [b.items[3]]
        b.compared = []
        for y in stride(from: height - 40, to: 20, by: -13) {
            let drag = Drag(board, window, NSPoint(x: 90, y: y))
            for t in targets where t.convert(t.bounds, to: nil).contains(drag.draggingLocation) {
                guard !t.draggingEntered(drag).isEmpty || !t.draggingUpdated(drag).isEmpty else { t.draggingExited(drag); continue }
                if t.prepareForDragOperation(drag), t.performDragOperation(drag) { t.concludeDragOperation(drag) }
                break
            }
            await wait(0.02)
        }
        FontListCoordinator.dragged = []; board.releaseGlobally()
        _ = await until(5) { lib.isFavorite(faces) }
        check("dragged onto Favorites", lib.isFavorite(faces))
        check("dragged into a collection", lib.document.collections.first { $0.id == c }.map { x in faces.allSatisfy { x.faceIDs.contains($0.id) } } ?? false)
        check("dragged onto Compare", !b.compared.isEmpty)
        if lib.isFavorite(faces) { lib.toggleFavorite(faces) }
        lib.delete(collection: c); b.compared = kept; b.go(.all); await b.settled(); await wait(0.3)
    }

    private static var popover: NSWindow? { NSApp.windows.first { $0.isVisible && $0.className.contains("Popover") } }
    /// It once opened away from its button, with everything in it moved, because its size came too late.
    private static func filters() async {
        guard let main = MainWindow.shared.window else { return }
        MainWindow.shared.showFilters(nil); _ = await until(3) { popover != nil }
        let size = FilterPanel.size, below = main.frame.maxY - (popover?.frame.maxY ?? 0)
        func has(_ v: NSView) -> Bool { v.className.contains("FilterPanel") && v.frame.size == size || v.subviews.contains(where: has) }
        check("the filters open at their button", popover != nil && (20...70).contains(below)); check("with everything in its place", popover?.contentView?.superview.map(has) == true && popover!.frame.height - size.height < 40)
        MainWindow.shared.showFilters(nil); _ = await until(3) { popover == nil }; check("and close again", popover == nil)
    }

    /// Brings everything over from FontBase. FASTFONT_FONTBASE=<a copy of its data>. The folder with the fonts is only read.
    private static func moving(_ pictures: String?) async {
        let lib = Library.shared, b = Browser.shared, main = MainWindow.shared.window
        guard MoveIn.isThere(.fontBase) else { return check("a copy of FontBase's data", false) }
        // Links as FontBase leaves them, and a file of somebody else that has to stay.
        let links = Place.test!.appendingPathComponent("Library/Fonts/FontBase"); try? FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
        MoveIn.start(.fontBase); guard let m = MoveIn.now.sheet else { return check("the window opens", false) }
        await m.settled(); check("FontBase's data is read", m.setup != nil && m.problem == nil && m.canStart)
        guard let s = m.setup else { return }
        for f in s.active.prefix(3) { if let p = f.path { try? FileManager.default.createSymbolicLink(atPath: links.appendingPathComponent(f.name + "." + (p as NSString).pathExtension.lowercased()).path, withDestinationPath: p) } }
        try? Data("mine".utf8).write(to: links.appendingPathComponent("mine.otf"))
        let before = lib.document, root = s.root!
        let had = Set((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
        if let pictures { m.takesLook = true; await wait(1); save(main?.attachedSheet, pictures, "import-offer") }
        m.takesLook = false
        let t = Date(); m.go()
        if let pictures { await wait(0.6); save(main?.attachedSheet, pictures, "import-meanwhile") }
        await m.settled(); let r = m.result
        print("moved in: \(ms(t)) ms, \(s.files) files, \(r.on) of \(s.active.count) on, \(r.refused) refused, \(r.groups) of \(s.groups.count) collections, \(r.missing.count) missing, \(lib.fonts.faces.count) styles, \(memory()) MB, problem \(m.problem ?? "none")")
        check("everything comes over", m.step == .done && r.on > 0 && r.refused == 0 && r.on + r.missing.count >= s.active.count - 5)
        check("the folder is in the library once", lib.document.sources.filter { $0.rootURL.standardizedFileURL.path == root.path }.count == 1)
        check("its collections are there", s.groups.allSatisfy { g in lib.document.collections.contains { $0.name == g.name } })
        check("its links are gone, other files aren't", ((try? FileManager.default.contentsOfDirectory(atPath: links.path)) ?? []) == ["mine.otf"])
        check("its folder is as it was", Set((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []) == had)
        check("a copy of the library before", ((try? FileManager.default.contentsOfDirectory(atPath: Place.data.path)) ?? []).contains { $0.hasPrefix("before-fontBase-") })
        if let pictures { await wait(0.8); save(main?.attachedSheet, pictures, "import-done"); save(main, pictures, "import-behind") }
        m.close(); await wait(0.6)
        let after = lib.document
        MoveIn.start(.fontBase); if let again = MoveIn.now.sheet { await again.settled(); again.takesLook = false; again.go(); await again.settled(); check("a second time changes nothing", lib.document.collections == after.collections && lib.document.claims == after.claims && lib.document.sources.count == after.sources.count); again.close() }
        lib.undo.undo(); await lib.switched(); await b.settled()
        check("and all of it can be undone in one step", lib.document.collections == before.collections && lib.document.sources.map(\.id) == before.sources.map(\.id) && lib.document.claims == before.claims)
    }

    /// A picture with text, the licence filter, and the colours of the window with the details.
    private static func finding() async {
        let b = Browser.shared, f = FontFinder.shared
        let picture = NSImage(size: NSSize(width: 900, height: 300), flipped: false) { r in
            NSColor(red: 0.95, green: 0.9, blue: 0.8, alpha: 1).setFill(); r.fill()
            NSAttributedString(string: "Gallery Nights", attributes: [.font: NSFont(name: "Georgia-Bold", size: 96)!, .foregroundColor: NSColor(red: 0.3, green: 0.1, blue: 0.2, alpha: 1)]).draw(at: NSPoint(x: 60, y: 90)); return true
        }
        b.go(.finder); f.take(picture); await f.settled()
        check("finder: reads the text", f.text == "Gallery Nights"); check("finder: Georgia is found and sure (\(ms(f.took)), \(f.found.map { ($0.own.prefix(2) + $0.google.prefix(2) + $0.elsewhere.prefix(1)).map { "\(FinderRow.name($0.font)) \(($0.distance * 100).rounded() / 100)" }.joined(separator: ", ") } ?? "nothing"))", f.isSure && f.best.first.map { FinderRow.name($0.font) } == "Georgia")
        check("finder: it can be opened from there", f.best.first.flatMap { f.item($0.font) } != nil)
        // A clipboard of its own, so that the real one stays as it is.
        let board = NSPasteboard(name: .init("ch.fastfont.check.picture")); board.clearContents(); board.writeObjects([picture]); f.clear()
        let took = PictureSource.paste(board); await f.settled(); check("finder: a pasted picture works too", took && f.isSure && f.text == "Gallery Nights"); board.releaseGlobally()
        f.text = "Gallery Night"; await wait(0.6); await f.settled(); check("finder: with a corrected text too", f.found != nil)
        f.clear(); f.take(NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in NSColor.white.setFill(); r.fill(); return true }); await f.settled()
        check("finder: a picture without text finds nothing", f.picture != nil && f.lines.isEmpty && f.best.isEmpty); f.clear()
        b.go(.all); await b.settled(); let all = b.items.count
        b.criteria.licences = [.own]; await b.settled(); let own = b.items.count; b.criteria.licences = Set(FontLicence.allCases); await b.settled()
        check("licences: \(own) of \(all) with own terms, and all together again", own > 0 && own <= all && b.items.count == all); b.clearFilters(); await b.settled()
        if let item = b.items.first { let d = DetailsWindow.show(item); Stage.details.wear(Colours.all[3]); await wait(0.4)
            check("colours: the whole window wears them", Colours.number(Color(nsColor: d.window.backgroundColor)) == Colours.all[3].ground); check("colours: the main window doesn't", MainWindow.shared.window?.backgroundColor != d.window.backgroundColor)
            Stage.details.wear(nil); d.window.close() }
        check("colours: every one can be read", Colours.all.allSatisfy { $0.contrast >= 4.5 })
    }

    /// Fonts nobody has yet: the system's, with a few bytes more.
    private static func parcel() -> URL? {
        guard let test = Place.test else { return nil }
        let fm = FileManager.default, home = test.appendingPathComponent("Incoming"), pack = home.appendingPathComponent("Parcel"), from = "/System/Library/Fonts/Supplemental/"
        try? fm.removeItem(at: home); try? fm.createDirectory(at: pack.appendingPathComponent("fonts"), withIntermediateDirectories: true)
        for (font, name) in [("Georgia", "g1"), ("Georgia Bold", "g2"), ("Verdana", "v1"), ("Verdana Bold Italic", "v2")] { guard var d = try? Data(contentsOf: URL(fileURLWithPath: from + font + ".ttf")) else { return nil }; d.append(contentsOf: [0, 0, 0, 0]); try? d.write(to: pack.appendingPathComponent("fonts/\(name).ttf")) }
        try? Data("Be kind".utf8).write(to: pack.appendingPathComponent("License.txt")); try? Data("w".utf8).write(to: pack.appendingPathComponent("fonts/web.woff2"))
        let zip = Process(); zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); zip.arguments = ["-c", "-k", "--keepParent", pack.path, home.appendingPathComponent("Parcel.zip").path]; try? zip.run(); zip.waitUntilExit()
        return home.appendingPathComponent("Parcel.zip")
    }
    /// Drops a file at every height of the window's sidebar or page, until something came of it.
    private static func drop(file: URL, x: CGFloat, until done: () -> Bool) async {
        guard let window = MainWindow.shared.window, let content = window.contentView else { return }
        let board = NSPasteboard(name: .init("ch.fastfont.check")); board.clearContents(); board.writeObjects([file as NSURL])
        // The innermost view gets it, as with a real mouse.
        func all(_ v: NSView) -> [NSView] { v.subviews.reversed().flatMap(all) + (v.registeredDraggedTypes.isEmpty ? [] : [v]) }
        let targets = all(content)
        for y in stride(from: content.bounds.height - 100, to: 60, by: -15) {
            let drag = Drag(board, window, NSPoint(x: x, y: y))
            for t in targets where t.convert(t.bounds, to: nil).contains(drag.draggingLocation) {
                guard !t.draggingEntered(drag).isEmpty || !t.draggingUpdated(drag).isEmpty else { t.draggingExited(drag); continue }
                if t.prepareForDragOperation(drag), t.performDragOperation(drag) { t.concludeDragOperation(drag) }
                break
            }
            await wait(0.25); _ = await until(10) { AddFonts.now.busy == 0 }
            if env["FASTFONT_WAY"] != nil { print("      at \(y): sheet \(AddFonts.now.sheet != nil), notice \(Library.shared.notice?.text ?? "none")") }
            if done() { break }
            AddFonts.now.sheet?.cancel(); await wait(0.3)
        }
        board.releaseGlobally()
    }
    private static func adding() async {
        let lib = Library.shared, b = Browser.shared, fm = FileManager.default
        guard let test = Place.test, let zip = parcel() else { return check("fonts to add", false) }
        let mine = test.appendingPathComponent("Mine"), clients = mine.appendingPathComponent("Clients")
        try? fm.removeItem(at: mine); try? fm.createDirectory(at: clients, withIntermediateDirectories: true); try? fm.copyItem(atPath: "/System/Library/Fonts/Supplemental/Impact.ttf", toPath: clients.path + "/Impact.ttf")
        lib.addFolders([mine]); guard let source = lib.document.sources.last?.id else { return check("a folder to add to", false) }
        guard await until(20, { lib.fonts.bySource[source]?.isEmpty == false }) else { return check("a folder to add to", false) }
        func files() -> Set<String> { Set((fm.enumerator(atPath: mine.path)?.allObjects as? [String] ?? []).filter { $0.contains(".") }) }
        let wanted: Set = ["Georgia/Georgia-Regular.ttf", "Georgia/Georgia-Bold.ttf", "Georgia/License.txt", "Verdana/Verdana-Regular.ttf", "Verdana/Verdana-BoldItalic.ttf", "Verdana/License.txt"], before = files()

        // Onto a folder in the sidebar, right in.
        for part in ["collections", "filters"] where SidebarParts.shared.isOpen(part) { SidebarParts.shared.toggle(part) }
        await wait(0.5)
        await drop(file: zip, x: 110) { files() != before }
        check("a ZIP dropped on a folder goes right in", files() == before.union(wanted)); if files() != before.union(wanted) { print("      \(files().sorted())") }
        _ = await until { lib.notice?.canUndo == true }; await b.settled()
        check("and is shown there", b.place == .source(source) && Set(b.selected.map(\.name)) == ["Georgia", "Verdana"])
        lib.undo.undo(); _ = await until { files() == before }; check("undo takes it out again", files() == before)
        _ = await until { lib.fonts.bySource[source]?.count == 1 }; check("also from the list", lib.fonts.bySource[source]?.count == 1); await wait(0.3)

        // Anywhere else, with the window.
        b.go(.folder(source, "Clients")); await b.settled(); await wait(0.3)
        await drop(file: zip, x: 700) { AddFonts.now.sheet != nil }
        guard let add = AddFonts.now.sheet else { return check("dropped on the page, a window asks", false) }
        _ = await until { add.found != nil }
        if env["FASTFONT_WAY"] != nil { print("      \(add.goal) \(add.found?.families.map(\.name) ?? ["nothing"]) \(add.found?.damaged ?? -1) \(add.nothing) of \(source)") }
        check("dropped on the page, a window asks", add.found?.families.count == 2 && add.goal == .folder(.init(source: source, path: "Clients")))
        _ = await until(3) { MainWindow.shared.window?.attachedSheet != nil }; check("and is there", MainWindow.shared.window?.attachedSheet != nil)
        add.left = ["verdana"]; add.activates = true; add.add()
        _ = await until { AddFonts.now.sheet == nil && lib.notice?.canUndo == true }; await b.settled()
        check("only what was chosen is added", files() == before.union(["Clients/Georgia/Georgia-Regular.ttf", "Clients/Georgia/Georgia-Bold.ttf", "Clients/Georgia/License.txt"]))
        let new = (lib.fonts.bySource[source] ?? []).filter { $0.family == "Georgia" }
        check("and switched on", new.count == 2 && lib.state(new) == .on); check("one family is shown on its own", b.place == .folder(source, "Clients/Georgia") && b.selected.count == 1)
        AddFonts.start([zip]); _ = await until { AddFonts.now.sheet?.found != nil }
        if let again = AddFonts.now.sheet { check("what is there already is left out", again.known == 2 && again.files.count == 2); again.again = true; check("unless it is wanted", again.files.count == 4); again.cancel() }
        _ = await until(3) { MainWindow.shared.window?.attachedSheet == nil }
        lib.undo.undo(); _ = await until { files() == before }; await wait(0.3); check("undo also switches off", files() == before && lib.state(new) == .off)

        // A folder that isn't in the library yet, and a folder that stays where it is.
        AddFonts.start([zip]); _ = await until { AddFonts.now.sheet?.found != nil }
        let other = test.appendingPathComponent("Other")
        if let a = AddFonts.now.sheet { a.goal = AddFonts.goal(for: other); a.tidy = false; a.add() }
        _ = await until { AddFonts.now.sheet == nil && lib.notice?.canUndo == true }; await wait(0.2); Prefs.shared.tidyFonts = true
        check("into a new folder, with the old names", fm.fileExists(atPath: other.path + "/Parcel/fonts/g1.ttf") && lib.document.sources.contains { $0.name == "Other" })
        lib.undo.undo(); _ = await until { !lib.document.sources.contains { $0.name == "Other" } }; check("undo removes the new folder", !fm.fileExists(atPath: other.path))
        let parcel = zip.deletingLastPathComponent().appendingPathComponent("Parcel")
        AddFonts.start([parcel]); _ = await until { AddFonts.now.sheet?.found != nil }
        check("folders may stay where they are", AddFonts.now.sheet?.goal == .stay); AddFonts.now.sheet?.add(); _ = await until { lib.fonts.byFamily["georgia"] != nil && lib.document.sources.contains { $0.name == "Parcel" } }
        check("then they are only added", lib.document.sources.last?.name == "Parcel" && fm.fileExists(atPath: parcel.path + "/fonts/g1.ttf")); _ = await until(10) { lib.scanning.isEmpty }
        for s in lib.document.sources where ["Parcel", "Mine"].contains(s.name) { lib.removeSource(s.id) }
        for part in ["collections", "filters"] where !SidebarParts.shared.isOpen(part) { SidebarParts.shared.toggle(part) }
        AddFonts.clear(); b.go(.all); await b.settled(); await wait(0.5)
    }

    // MARK: Pictures

    private static func pictures(_ to: String) async {
        try? FileManager.default.createDirectory(atPath: to, withIntermediateDirectories: true)
        let b = Browser.shared, p = Prefs.shared, main = MainWindow.shared.window, only = env["FASTFONT_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        func at(_ name: String, _ w: NSWindow? = nil, _ pause: Double = 0.9, _ set: () async -> Void) async {
            if let only, !only.contains(name) { return }
            await set(); await b.settled(); await wait(pause); save(w ?? main, to, name)
        }
        await GoogleFonts.shared.open()
        for look in (env["FASTFONT_LOOKS"] ?? "light,dark").split(separator: ",") {
            NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
            let l = "\(look)-"
            await at(l + "grid") { b.go(.all); p.mode = .grid; b.selection = [] }
            await at(l + "chosen") { if b.items.count > 6 { b.selection = [b.items[4].id] } }
            await at(l + "axes") { b.go(.all); await b.settled(); if let v = b.items.max(by: { Inspector.axes($0).count < Inspector.axes($1).count }) { b.selection = [v.id] } }
            await at(l + "scrolled") { b.go(.all); p.mode = .grid; b.selection = b.items.count > 6 ? [b.items[4].id] : []; await b.settled(); await wait(0.6); if let g = find(GridView.self, in: main?.contentView) { g.scroll(NSPoint(x: 0, y: 150)); g.enclosingScrollView?.reflectScrolledClipView(g.enclosingScrollView!.contentView); await wait(0.3); g.light(g.visibleItems().compactMap { $0 as? FontCell }.first { $0.view.frame.minY > 330 }) } }
            for (name, place, title, symbol) in [("all", LibraryLocation.all, "All Fonts", "textformat"), ("google", Browser.googlePlace, "Google Fonts", "globe"), ("compare", .playground, "Compare", "rectangle.split.1x2")] + Library.shared.document.collections.prefix(1).map({ ("collection", LibraryLocation.collection($0.id), $0.name, "square.stack") }) + Library.shared.document.sources.prefix(1).map({ ("folder", LibraryLocation.source($0.id), $0.name, "folder") }) {
                guard only == nil || only!.contains(l + "card-" + name) else { continue }
                Tips.shared.show(UUID(), NSRect(x: 200, y: 700, width: 200, height: 30), .trailing, true, AnyView(PlaceCard(place: place, title: title, symbol: symbol)))
                await at(l + "card-" + name, Tips.shared.window, 1.2) {}
            }
            if only == nil || only!.contains(l + "filters") {
                b.go(.all); b.criteria.licences = [.open, .none]; await b.settled()
                Tips.shared.show(UUID(), NSRect(x: 500, y: 700, width: 30, height: 30), .bottom, true, AnyView(FilterPanel(close: {}))); await at(l + "filters", Tips.shared.window, 1) {}; Tips.shared.hide(); await wait(0.3); save(main, to, l + "filters-behind"); b.clearFilters()
            }
            if only == nil || only!.contains(l + "tip") { Tips.shared.show(UUID(), NSRect(x: 200, y: 700, width: 30, height: 30), .bottom, false, AnyView(TipWord(text: Text("Styles, glyphs, features and license"), keys: "↩"))); await at(l + "tip", Tips.shared.window, 0.6) {}; Tips.shared.hide() }
            if only == nil || only!.contains(l + "welcome") { Screens.shared.show(.welcome); let w = NSApp.windows.last { $0.title == "FastFont" && $0 !== main }; w?.level = main!.level; w?.orderFrontRegardless(); await at(l + "welcome", w, 1.2) {}; w?.close() }
            await at(l + "compare-scrolled") { p.mode = .grid; b.compared = []; b.compare(Array(Library.shared.fonts.families.prefix(60).filter { $0.styles.count > 2 }.prefix(9).map { $0.styles[0].copies[0] })); await b.settled(); await wait(0.8); func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }; if let s = main?.contentView.map(all)?.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) { s.contentView.scroll(to: NSPoint(x: 0, y: 150)); s.reflectScrolledClipView(s.contentView) } }; b.compared = []
            await at(l + "many") { b.selection = Set(b.items.prefix(6).map(\.id)) }
            await at(l + "list") { p.mode = .list; b.selection = b.items.count > 3 ? [b.items[2].id] : [] }
            await at(l + "active") { p.mode = .grid; b.go(.active) }
            await at(l + "search") { b.go(.all); b.search = "mono" }
            await at(l + "typo") { b.search = "helvetcia" }
            await at(l + "filter") { b.search = ""; b.criteria.formats = ["OTF"]; b.criteria.styleTraits = ["Italic"] }
            await at(l + "nothing") { b.search = "qqqqzzzz" }
            await at(l + "google", nil, 2.5) { b.clearFilters(); b.go(Browser.googlePlace) }
            await at(l + "google-chosen", nil, 1.5) { if b.items.count > 3 { b.selection = [b.items[1].id] } }
            await at(l + "google-axes", nil, 1.5) { b.go(Browser.googlePlace); b.search = "Roboto Flex"; await b.settled(); b.selection = Set(b.items.prefix(1).map(\.id)) }; b.search = ""
            await at(l + "google-downloads", nil, 2) { b.go(Browser.googlePlace); b.google.downloaded = true }; b.google.downloaded = false
            await at(l + "google-list", nil, 1.5) { p.mode = .list }
            await at(l + "compare") { p.mode = .grid; b.compared = []; b.compare(Array(Library.shared.fonts.families.prefix(40).filter { $0.styles.count > 2 }.prefix(4).map { $0.styles[0].copies[0] })) }
            // FASTFONT_PICTURES=<folder>: pictures with text, for the page that finds fonts.
            if only == nil || only!.contains(where: { $0.hasPrefix(l + "finder") }) {
                let f = FontFinder.shared; f.clear()
                await at(l + "finder", nil, 1.2) { b.go(.finder) }
                for file in (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: env["FASTFONT_PICTURES"] ?? "/dev/null"), includingPropertiesForKeys: nil).sorted { $0.path < $1.path }) ?? [] where FontFinder.isPicture(file) {
                    let name = l + "finder-" + file.deletingPathExtension().lastPathComponent
                    await at(name, nil, 1.2) { f.take(file); await f.settled() }
                    print("\(name): \(ms(f.took)) “\(f.text)” \((f.best.map { "\(FinderRow.name($0.font)) \(($0.distance * 100).rounded() / 100)" }).joined(separator: ", "))")
                    await at(name + "-over", nil, 0.8) { f.lay(f.best.first?.font ?? f.found?.google.first?.font) }
                    await at(name + "-scrolled", nil, 0.8) { f.lay(nil); func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }; for s in main?.contentView.map(all) ?? [] where s.frame.width > 300 { s.contentView.scroll(to: NSPoint(x: 0, y: 40)); s.reflectScrolledClipView(s.contentView) } }
                    await at(name + "-small", nil, 1) { main?.setContentSize(NSSize(width: 760, height: 700)) }; main?.setContentSize(NSSize(width: 1180, height: 760))
                }
                f.clear()
            }
            for c in Colours.all where only == nil || only!.contains(l + "colours") { b.compared = []; b.compare(Array(Library.shared.fonts.families.prefix(40).filter { $0.styles.count > 2 }.prefix(4).map { $0.styles[0].copies[0] })); Stage.compare.wear(c); await b.settled(); await wait(0.7); save(main, to, l + "colours-" + c.id) }
            Stage.compare.wear(nil)
            await at(l + "compare-empty") { b.compared = [] }
            await at(l + "duplicates") { b.go(.duplicates); b.selection = b.items.first.map { [$0.id] } ?? [] }
            if let c = Library.shared.document.collections.first { await at(l + "collection") { b.go(.collection(c.id)) } }
            if let s = Library.shared.document.sources.first(where: { !Library.shared.isGoogle($0) }) {
                await at(l + "tree") { b.go(.source(s.id)); if !SidebarParts.shared.open.contains(SidebarParts.key(s.id, "")) { SidebarParts.shared.toggle(s.id, "", Library.shared.fonts.folders[s.id] ?? [], deep: true) }; Library.shared.notice = .init(text: "3 font files activated", canUndo: true) }
                SidebarParts.shared.toggle(s.id, "", Library.shared.fonts.folders[s.id] ?? [], deep: true)
            }
            if only == nil || only!.contains(l + "sidebar") {
                b.go(.all); main?.setContentSize(NSSize(width: 1000, height: 460)); await wait(0.8)
                func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
                if let v = main?.contentView, let bar = scrolls(v).min(by: { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }) {
                    print("sidebar: \(bar.convert(bar.bounds, to: nil)), insets \(bar.contentInsets), window \(main!.frame.height)")
                    save(main, to, l + "sidebar-top")
                    for (n, y) in [("a", 12.0), ("b", 60.0), ("c", 5000.0)] { let most = (bar.documentView?.frame.height ?? 0) - bar.contentView.bounds.height + bar.contentInsets.bottom; bar.contentView.scroll(to: NSPoint(x: 0, y: min(y - bar.contentInsets.top, most))); bar.reflectScrolledClipView(bar.contentView); await wait(0.6); save(main, to, l + "sidebar-" + n) }
                }
                main?.setContentSize(NSSize(width: 1180, height: 760))
            }
            await at(l + "small", nil, 1.2) { b.go(.all); main?.setContentSize(NSSize(width: 700, height: 440)) }
            await at(l + "small-google", nil, 1.5) { b.go(Browser.googlePlace) }
            await at(l + "closed", nil, 1.2) { b.go(.all); main?.setContentSize(NSSize(width: 1000, height: 600)); MainWindow.shared.sidebar.setOpen(false) }
            MainWindow.shared.sidebar.setOpen(true); main?.setContentSize(NSSize(width: 1180, height: 760)); b.go(.all); await b.settled()
            if let item = b.items.first(where: { $0.faces.count > 5 && $0.faces.contains { $0.isVariable } }) ?? b.items.first(where: { $0.faces.count > 3 }) {
                let d = DetailsWindow.show(item)
                for (tab, name) in [(Details.Tab.styles, "styles"), (.info, "info"), (.text, "text"), (.glyphs, "glyphs"), (.features, "features"), (.license, "license")] { await at(l + "details-" + name, d.window, 1.2) { d.details.tab = tab } }
                for c in Colours.all where only == nil || only!.contains(l + "details-colours") { Stage.details.wear(c); d.details.tab = c.id == "sky" ? .styles : c.id == "mint" ? .glyphs : c.id == "sage" ? .info : .text; await wait(1); save(d.window, to, l + "details-colours-" + c.id) }
                if only == nil || only!.contains(l + "colours-panel") { Stage.details.wear(Colours.all[1]); let w = NSWindow(contentViewController: NSHostingController(rootView: ColoursPanel(stage: .details))); w.isReleasedWhenClosed = false; w.level = main!.level; w.orderFrontRegardless(); await at(l + "colours-panel", w, 0.8) {}; w.close() }
                Stage.details.wear(nil)
                d.window.close()
            }
            if let f = GoogleFonts.shared.families.first(where: { !GoogleFonts.shared.has($0) }) { let d = DetailsWindow.show(.google(f)); await at(l + "details-google", d.window, 0.2) {}; _ = await until(15) { !d.details.faces.isEmpty }; await at(l + "details-trial", d.window, 1.5) {}; await at(l + "details-trial-text", d.window, 1.5) { d.details.tab = .text }; d.window.close() }
            // FASTFONT_ADD=<file> shows the window for added fonts with this download.
            if let file = env["FASTFONT_ADD"] {
                for (name, goal) in [("add", AddFonts.Goal?.none), ("add-stay", .stay)] {
                    guard only == nil || only!.contains(l + name) else { continue }
                    AddFonts.start([URL(fileURLWithPath: file)], to: goal); _ = await until { AddFonts.now.sheet?.found != nil }; await wait(1)
                    save(main?.attachedSheet, to, l + name); save(main, to, l + name + "-behind"); AddFonts.now.sheet?.cancel(); await wait(0.6)
                }
            }
            if only == nil || only!.contains(where: { $0.hasPrefix(l + "merge") }), let s = await twins() {
                await at(l + "merge-notes") { b.go(.duplicates) }
                func sheet(_ name: String, _ pause: Double = 1) async { await wait(pause); save(main?.attachedSheet, to, l + name) }
                Merge.start(); await Merge.now.sheet?.settled(); await sheet("merge")
                if let m = Merge.now.sheet { m.go(); await m.settled(); await sheet("merge-done"); m.close(); _ = await until { !Merge.now.logs.isEmpty }; await wait(0.5); AppSettings.show("storage"); _ = await until { Storage.shared.isMeasured }; await at(l + "merge-storage", AppSettings.window.window, 1) {}; if let log = Merge.now.logs.first { await Library.shared.bringBack(log) } }
                Library.shared.removeSource(s.id); Library.shared.notice = nil; await b.settled()
            }
            for page in ["general", "look", "sidebar", "fonts", "google", "folders", "storage", "storage/google", "storage/" + (Library.shared.document.sources.first { !Library.shared.isGoogle($0) }?.id.uuidString ?? ""), "about", "about/privacy", "about/credits", "about/releases"] { AppSettings.show(page); if page.hasPrefix("storage") { _ = await until { Storage.shared.isMeasured } }; await at(l + "settings-" + (page.count > 30 ? "storage-folder" : page.replacingOccurrences(of: "/", with: "-")), AppSettings.window.window, 0.8) {} }
            print("storage measured in \(Int(Storage.shared.took * 1000)) ms, \(memory()) MB")
            AppSettings.window.window?.close()
            b.selection = Set(b.items.prefix(1).map(\.id)); QuickLook.show(nil); QuickLook.panel?.level = main!.level; QuickLook.panel?.hidesOnDeactivate = false; QuickLook.panel?.orderFrontRegardless()
            await at(l + "quicklook", QuickLook.panel, 0.8) {}
            QuickLook.close()
            if only == nil || only!.contains(l + "filterpanel") { b.criteria.formats = ["OTF"]; MainWindow.shared.showFilters(nil); await at(l + "filterpanel", popover, 0.8) {}; MainWindow.shared.showFilters(nil); b.clearFilters(); await wait(0.5) }
        }
    }

    /// A library that nobody owns, and pictures of what the README talks about.
    private static func readme(_ to: String, _ fonts: String) async {
        try? FileManager.default.createDirectory(atPath: to, withIntermediateDirectories: true)
        let lib = Library.shared, b = Browser.shared, p = Prefs.shared, main = MainWindow.shared.window
        /// The website shows the app in German.
        let german = Bundle.main.preferredLocalizations.first == "de"; func say(_ en: String, _ de: String) -> String { german ? de : en }
        lib.addFolders([URL(fileURLWithPath: fonts, isDirectory: true)]); _ = await until(30) { !lib.fonts.families.isEmpty && lib.scanning.isEmpty }
        func faces(_ names: String...) -> [FontFace] { lib.fonts.families.filter { names.contains($0.name) }.flatMap { $0.styles.flatMap(\.copies) } }
        func collection(_ name: String, _ f: [FontFace]) -> UUID { lib.newCollection(name, with: Set(f.map(\.id))) }
        let cafe = collection("Café Morgenrot", faces("Yeseva One", "Nunito", "Pacifico", "Caveat")), site = collection(say("Portfolio Website", "Portfolio-Website"), faces("Fraunces", "Inter", "JetBrains Mono"))
        _ = collection(say("Posters", "Plakate"), faces("Bebas Neue", "Bungee", "Monoton", "Limelight", "Shrikhand", "Abril Fatface")); _ = collection(say("Wedding Cards", "Hochzeitskarten"), faces("Great Vibes", "Italiana", "Cormorant Garamond"))
        _ = lib.newFilter(say("Variable Fonts", "Variable Schriften"), SmartFilterCriteria(variableOnly: true), automatic: false)
        for n in ["Fraunces", "Playfair Display", "Space Grotesk", "Caveat"] { lib.toggleFavorite(faces(n)) }
        lib.setOn(true, faces("Yeseva One", "Nunito", "Fraunces", "Inter", "JetBrains Mono", "Bricolage Grotesque", "Playfair Display", "Dancing Script", "Bebas Neue", "Lora", "Rubik")); _ = await until(20) { lib.switching == nil }
        await GoogleFonts.shared.open(); _ = await until(20) { !GoogleFonts.shared.families.isEmpty }; await wait(1); lib.notice = nil
        if let s = lib.document.sources.first { for f in ["", say("Clients", "Kunden")] { SidebarParts.shared.toggle(s.id, f, lib.fonts.folders[s.id] ?? [], deep: false) } }
        func at(_ name: String, _ w: NSWindow? = nil, _ pause: Double = 1.5, _ set: () async -> Void = {}) async { 
            await set(); await b.settled(); await wait(0.5)
            if let w = w ?? main { w.resignKey(); w.resignMain(); w.becomeMain(); w.becomeKey() }
            await wait(pause); save(w ?? main, to, name)
        }
        func item(_ name: String) -> BrowserItem? { b.items.first { $0.name == name } }
        main?.setContentSize(NSSize(width: 1280, height: 800)); p.mode = .grid; p.size = 34
        for look in ["light", "dark"] {
            NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua); let l = look + "-"
            await at(l + "main") { b.go(.all); await b.settled(); if let i = item("Fraunces") { b.selection = [i.id] } }
            await at(l + "list") { p.mode = .list; b.go(.collection(site)); await b.settled(); b.selection = [] }; p.mode = .grid
            await at(l + "google", nil, 4) { b.go(Browser.googlePlace); b.selection = [] }
            await at(l + "compare") { b.go(.all); await b.settled(); b.compared = []; b.compare(["Fraunces", "Lora", "Newsreader", "Literata", "Playfair Display"].compactMap(item)) }
            b.go(.all); await b.settled()
            if let i = item("Fraunces") { let d = DetailsWindow.show(i); await at(l + "text", d.window) { d.details.tab = .text }; await at(l + "glyphs", d.window) { d.details.tab = .glyphs }; d.window.close() }
            if let file = env["FASTFONT_ADD"], let id = lib.document.sources.first?.id {
                AddFonts.start([URL(fileURLWithPath: file)], to: .folder(.init(source: id))); _ = await until { AddFonts.now.sheet?.found != nil }; await wait(1.5)
                save(main?.attachedSheet, to, l + "add"); AddFonts.now.sheet?.cancel(); await wait(0.8)
            }
            Tips.shared.show(UUID(), NSRect(x: 200, y: 700, width: 200, height: 30), .trailing, true, AnyView(PlaceCard(place: .collection(cafe), title: "Café Morgenrot", symbol: "square.stack"))); await at(l + "card", Tips.shared.window); Tips.shared.hide()
        }
    }

    // MARK: Duplicates and the sidebar

    /// A folder of its own with the same fonts in three places, one of them with a licence.
    private static func twins() async -> FontSource? {
        let fm = FileManager.default, root = Place.test!.appendingPathComponent("Font Folder"), from = "/System/Library/Fonts/Supplemental/"
        try? fm.removeItem(at: root)
        func put(_ names: [String], _ to: String) { let folder = root.appendingPathComponent(to); try? fm.createDirectory(at: folder, withIntermediateDirectories: true); for n in names { try? (((try? Data(contentsOf: URL(fileURLWithPath: from + n + ".ttf"))) ?? Data()) + Data("own".utf8)).write(to: folder.appendingPathComponent(n + ".ttf")) } }
        // A little different from the ones macOS has, which are in the library as well.
        put(["Georgia", "Georgia Bold", "Georgia Italic", "Verdana", "Verdana Bold", "Trebuchet MS", "Courier New"], "Clients"); put(["Georgia", "Georgia Bold", "Georgia Italic", "Verdana", "Verdana Bold"], "Archive 2019/Text")
        put(["Trebuchet MS", "Impact"], "Posters"); put(["Impact"], "Archive 2019/Loud")
        if let d = try? Data(contentsOf: URL(fileURLWithPath: from + "Courier New.ttf")) { try? (d + Data("newer".utf8)).write(to: root.appendingPathComponent("Archive 2019/Text/Courier New.ttf")) }
        try? Data("License".utf8).write(to: root.appendingPathComponent("Archive 2019/Text/License.txt"))
        let lib = Library.shared; lib.addFolders([root])
        guard let s = lib.document.sources.first(where: { $0.rootURL.lastPathComponent == "Font Folder" }) else { return nil }
        _ = await until(30) { lib.fonts.bySource[s.id] != nil && lib.scanning.isEmpty }
        return s
    }
    private static func merging() async {
        let lib = Library.shared, b = Browser.shared, fm = FileManager.default
        guard let s = await twins() else { return check("a folder with duplicates", false) }
        func files() -> Set<String> { Set((fm.enumerator(atPath: s.rootURL.path)?.allObjects as? [String] ?? []).filter { !$0.hasSuffix(".DS_Store") }) }
        func face(_ path: String) -> FontFace? { lib.fonts.byID["\(s.id.uuidString):\(path)#0"] }
        let start = files(), old = "Archive 2019/Text/Georgia.ttf"
        guard let copy = face(old) else { return check("the old copy", false) }
        lib.setOn(true, [copy]); lib.toggleFavorite([copy]); await lib.switched()
        b.go(.duplicates); await b.settled(); check("duplicates are listed", b.items.count >= 5)
        Merge.start(); await Merge.now.sheet?.settled()
        guard let m = Merge.now.sheet, m.step == .ready else { return check("the window for duplicates", false) }
        let mine = m.list.filter { p in p.places.contains { $0.source == s.id } }
        check("every pair of folders once", mine.filter(\.isSame).count == 3 && mine.contains { !$0.isSame && !$0.isOn })
        check("the archive isn't what stays", mine.filter(\.isSame).allSatisfy { p in !p.places.contains { $0.name.contains("Archive") } || p.keep.allSatisfy { !p.places[$0].name.contains("Archive") } })
        if let i = m.list.firstIndex(where: { $0.places.count == 2 && $0.isSame && $0.places.allSatisfy { $0.source == s.id } }), let on = m.list[i].keep.first {
            m.keep(i, on, false); check("unticking the last folder means the other one", m.list[i].keep == [1 - on]); m.keep(i, on, true); check("both ticked: nothing goes", m.sums[i].files == 0 && !m.list[i].isOn); m.keep(i, 1 - on, false); check("and back", m.list[i].keep == [on])
        } else { check("a pair of folders", false) }
        Ask.answer = false; m.go(); check("declined: nothing happens", m.step == .ready && files() == start); Ask.answer = true
        let count = m.goes.files; m.go(); await m.settled()
        check("the copies are put away", m.step == .done && m.result.failed.isEmpty && m.result.log.fonts == count && face(old) == nil)
        check("what was on and liked goes on", face("Clients/Georgia.ttf").map { lib.isOn($0) && lib.isFavorite([$0]) } == true)
        check("the license moved along", files().contains("Clients/Georgia License.txt") && files().contains("Archive 2019/Text/License.txt"))
        check("FastFont's copy of it is on for macOS", face("Clients/Georgia.ttf").map { fm.fileExists(atPath: ActivationService.managedURL(fileID: $0.fileID, name: "Georgia.ttf", in: Prefs.shared.activationFolder).path) } == true)
        check("the settings list it", await until { Merge.now.logs.count == 1 && Merge.now.logs[0].fonts == count })
        m.close(); check("and it can be undone", lib.undo.canUndo); lib.undo.undo()
        check("everything is back", await until(8) { files() == start && face(old).map { lib.isOn($0) && lib.isFavorite([$0]) } == true && Merge.now.logs.isEmpty })
        if files() != start { print("      \(files().symmetricDifference(start).sorted())") }
        check("also what was chosen", face("Clients/Georgia.ttf").map { !lib.isOn($0) && !lib.isFavorite([$0]) } == true)
        Merge.start(); await Merge.now.sheet?.settled(); Merge.now.sheet?.go(); await Merge.now.sheet?.settled(); Merge.now.sheet?.close(); _ = await until { Merge.now.logs.count == 1 }
        if let log = Merge.now.logs.first { Merge.forget(log); check("deleted for good", await until { Merge.now.logs.isEmpty && !fm.fileExists(atPath: Library.putAway.appendingPathComponent(log.id.uuidString).path) }) } else { check("a second time", false) }
        if let f = face("Clients/Georgia.ttf") { lib.setOn(false, [f]); lib.toggleFavorite([f]) }
        lib.removeSource(s.id); b.go(.all); await b.settled()
    }
    private static func tidying() async {
        let parts = SidebarParts.shared, b = Browser.shared, p = Prefs.shared
        b.go(.favorites); parts.hide("favorites"); check("an entry leaves the sidebar, and nobody stays on it", !parts.shows("favorites") && b.place == .all)
        parts.hide("favorites", false); check("and comes back", parts.shows("favorites"))
        parts.hide("collections"); let c = Library.shared.newCollection("New"); check("a new collection brings its part back", parts.shows("collections")); Library.shared.delete(collection: c)
        b.go(.recentlyAdded); p.startsWith = "last"; let kept = Place.defaults.string(forKey: "lastPlace"); check("the last page is remembered", kept == "recent")
        b.go(.all); Place.defaults.set("source:" + (Library.shared.document.sources.first?.id.uuidString ?? ""), forKey: "lastPlace"); b.open(); check("and opened again", b.place == Library.shared.document.sources.first.map { .source($0.id) })
        b.go(.all); Place.defaults.set("collection:" + UUID().uuidString, forKey: "lastPlace"); b.open(); check("what is gone leads to all fonts", b.place == .all); p.startsWith = "all"
        await b.settled()
        if let i = b.items.first(where: { Library.shared.state($0.faces) == .off && $0.faces.allSatisfy { $0.health == .valid } }) {
            b.doubleClicked(i); check("a double-click shows the details", DetailsWindow.isOpen(i.id)); DetailsWindow.show(i).window.close()
            p.doubleClick = .activate; b.doubleClicked(i); check("or switches it on", Library.shared.state(i.faces) == .on); b.doubleClicked(i); p.doubleClick = .compare; b.doubleClicked(i); check("or compares it", b.place == .playground && !b.compared.isEmpty); p.doubleClick = .details
            if let f = b.compared.first { b.showDetails(of: f); check("also in Compare", DetailsWindow.isOpen(i.id)); DetailsWindow.show(i).window.close() }
            b.compared = []; b.go(.all)
        } else { check("a font to double-click", false) }
    }

    /// The question in the welcome, and then a real update.
    private static func update() async {
        let u = Updater.shared, s = Screens.shared
        check("there is an updater", u.isThere)
        u.set(checks: true); s.start(isNewUser: true); await wait(0.5)
        NSApp.windows.last { $0.title == "FastFont" && $0 !== MainWindow.shared.window }?.level = MainWindow.shared.window!.level
        check("nothing is looked for before the answer", !u.checks); check("the welcome asks", s.steps.contains(.updates))
        s.about.automaticUpdates?.set(true); check("the answer counts", u.checks); await wait(1); check("and stays", u.checks)
        s.screen = nil; u.tryOut()
        check("a new version is ready", await until(90) { u.ready }); print("found: \(u.available ?? "nothing")")
        print(failed == 0 ? "ALL GOOD" : "\(failed) FAILED"); fflush(stdout)
        // Not from in here: the app saves before it quits, and that would wait for this task forever.
        RunLoop.main.perform { NSApp.terminate(nil) }
    }

    /// Clicks the small button for details on a card like a mouse does, once and twice. The font's window has to end up in front.
    /// Only with FASTFONT_REAL=1 the app is active, and only then a click brings its window forward.
    private static func clicks() async {
        guard let main = MainWindow.shared.window, let grid = find(GridView.self, in: main.contentView) else { return check("a grid to click in", false) }
        Browser.shared.go(.all); await Browser.shared.settled(); await wait(0.3)
        if let file = env["FASTFONT_POINT"] {
            // A real click comes from outside, because macOS only reorders windows for those. The place for it goes into this file.
            for name in ["one click", "one click with a tip", "two clicks", "again, it is open behind"] {
                // Beside the button, not over it: a second click then hits the main window again.
                if let s = NSScreen.main?.visibleFrame { main.setFrameOrigin(NSPoint(x: s.minX + 40, y: s.minY + 20)); DetailsWindow.origin = NSPoint(x: s.maxX - 870, y: s.maxY - 650) }
                guard let cell = grid.visibleItems().compactMap({ $0 as? FontCell }).first(where: { $0.view.frame.minY > 100 }) else { return check("a card to click on", false) }
                grid.light(cell); cell.view.layoutSubtreeIfNeeded(); await wait(0.1)
                func all(_ v: NSView) -> [CardButton] { ((v as? CardButton).map { [$0] } ?? []) + v.subviews.flatMap(all) }
                guard let button = all(cell.view).last, let screen = NSScreen.screens.first else { return check("the button for details", false) }
                let at = main.convertToScreen(button.convert(button.bounds, to: nil))
                if name.hasPrefix("from") { NSApp.deactivate(); await wait(0.4); print("      before: active \(NSApp.isActive), button there \(!(button.isHiddenOrHasHiddenAncestor))") }
                try? "\(name)\n\(at.midX)\n\(screen.frame.maxY - at.midY)\n\(getpid())".write(toFile: file, atomically: true, encoding: .utf8)
                _ = await until(8) { !FileManager.default.fileExists(atPath: file) }
                func front() -> String { NSApp.orderedWindows.first { $0.isVisible && !($0 is NSPanel) } === main ? "main" : "details" }
                check("\(name): the details are in front", front() == "details"); print("      active: \(NSApp.isActive), key: \(NSApp.keyWindow === main ? "main" : NSApp.keyWindow?.title ?? "none"), windows: \(NSApp.orderedWindows.filter(\.isVisible).count)")
                if name == "two clicks" { main.makeKeyAndOrderFront(nil) } else { DetailsWindow.closeAll() }; await wait(0.2)
            }
            return
        }
        for (name, count, tip) in [("one click", 1, false), ("one click with a tip", 1, true), ("two clicks", 2, false)] {
            guard let cell = grid.visibleItems().compactMap({ $0 as? FontCell }).first(where: { $0.view.frame.minY > 100 }) else { return check("a card to click on", false) }
            grid.light(cell); cell.view.layoutSubtreeIfNeeded(); await wait(0.1)
            func all(_ v: NSView) -> [CardButton] { ((v as? CardButton).map { [$0] } ?? []) + v.subviews.flatMap(all) }
            guard let button = all(cell.view).last else { return check("the button for details", false) }
            let at = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            func post(_ kind: NSEvent.EventType, _ n: Int) { NSApp.postEvent(NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: main.windowNumber, context: nil, eventNumber: n, clickCount: n, pressure: kind == .leftMouseDown ? 1 : 0)!, atStart: false) }
            if tip { Tips.shared.enter(UUID(), button, .bottom, wait: 0, isCard: false, AnyView(TipWord(text: Text(verbatim: button.word), keys: nil))); await wait(0.25) }
            for n in 1...count { post(.leftMouseDown, n); post(.leftMouseUp, n); await wait(0.12) }
            await wait(0.35)
            let order = NSApp.orderedWindows.filter { $0.isVisible && !($0 is NSPanel) }
            check("\(name): the details are in front", order.first != nil && order.first !== main)
            if env["FASTFONT_REAL"] != nil { print("      active: \(NSApp.isActive), key: \(NSApp.keyWindow === main ? "main" : NSApp.keyWindow?.title ?? "none")") }
            DetailsWindow.closeAll(); await wait(0.15)
        }
    }

    // MARK: The main tasks

    private static func flow() async {
        let lib = Library.shared, b = Browser.shared, google = GoogleFonts.shared
        b.go(.all); b.search = ""; b.clearFilters(); await b.settled()
        check("the library is there", !b.items.isEmpty)
        let before = lib.active

        guard let item = b.items.first(where: { lib.state($0.faces) == .off && $0.faces.allSatisfy { $0.health == .valid } && $0.faces.count > 1 }) else { check("a font to try", false); return }
        b.setOn(true, [item])
        check("a family goes on at once", lib.state(item.faces) == .on)
        _ = await until { lib.notice != nil }
        check("its files are in the folder for active fonts", item.faces.allSatisfy { FileManager.default.fileExists(atPath: ActivationService.managedURL(fileID: $0.fileID, name: ($0.path as NSString).lastPathComponent, in: Prefs.shared.activationFolder).path) })
        lib.undo.undo(); check("undo switches it off", lib.state(item.faces) == .off)
        lib.undo.redo(); check("redo switches it on again", lib.state(item.faces) == .on)
        b.setOn(false, [item]); check("off", lib.state(item.faces) == .off && lib.active == before)

        let c = lib.newCollection("Test", with: Set(item.faces.map(\.id)))
        lib.toggleGroup(.collection(c)); check("a collection goes on as a whole", lib.isGroupOn(.collection(c)) && lib.state(item.faces) == .on)
        b.setOn(true, [item]); lib.toggleGroup(.collection(c))
        check("what was also switched on by hand stays on", lib.state(item.faces) == .on)
        lib.toggleGroup(.collection(c)); Ask.answer = false; b.setOn(false, [item])
        check("declined: stays on", lib.state(item.faces) == .on)
        Ask.answer = true; b.setOn(false, [item]); check("confirmed: off everywhere", lib.state(item.faces) == .off)
        b.go(.collection(c)); await b.settled(); check("the collection shows its family", b.items.count == 1)
        lib.remove(item.faces, from: c); await b.settled(); check("and is empty after removing it", b.items.isEmpty)
        lib.delete(collection: c); check("deleted, and back at all fonts", b.place == .all && !lib.document.collections.contains { $0.id == c })
        lib.undo.undo(); check("undo brings the collection back", lib.document.collections.contains { $0.id == c })
        lib.delete(collection: c)

        lib.toggleFavorite(item.faces); b.go(.favorites); await b.settled(); check("favorites", b.items.contains { $0.id == item.id }); lib.toggleFavorite(item.faces)
        b.go(.all); b.criteria.formats = ["OTF"]; await b.settled(); let otf = b.items.count
        let f = lib.newFilter("Test", b.wanted, automatic: false); b.go(.smartFilter(f)); await b.settled(); check("a saved filter shows the same", b.items.count == otf && b.filterCount == 0)
        if let saved = lib.document.smartFilters.first(where: { $0.id == f }) { b.edit(saved); await b.settled(); b.criteria.formats = ["TTF"]; b.finishEditing(saves: true); await b.settled(); check("its rules can be changed", b.place == .smartFilter(f) && b.items.count != otf) }
        lib.delete(filter: f)

        // The switches and the search field themselves
        b.go(.all); Prefs.shared.mode = .grid; await b.settled(); await wait(0.5)
        if let grid = find(GridView.self, in: MainWindow.shared.window?.contentView) {
            check("the grid shows everything", grid.numberOfItems(inSection: 0) == b.items.count)
            grid.selectItems(at: [IndexPath(item: 0, section: 0)], scrollPosition: []); grid.delegate?.collectionView?(grid, didSelectItemsAt: [IndexPath(item: 0, section: 0)])
            check("a click chooses", b.selection == [b.items[0].id])
            MainWindow.shared.window?.makeFirstResponder(grid)
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0, windowNumber: MainWindow.shared.window!.windowNumber, context: nil, characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: false, keyCode: 124) { grid.keyDown(with: e) }
            check("the arrow key goes on", b.selection == [b.items[1].id])
            grid.selectAll(nil); check("select all", b.selection.count == b.items.count)
        } else { check("the grid", false) }
        b.selection = []
        Prefs.shared.mode = .list; await wait(0.5)
        if let table = find(ListView.self, in: MainWindow.shared.window?.contentView) {
            check("the list shows everything", table.numberOfRows == b.items.count)
            let first = b.items.first?.id
            table.sortDescriptors = [NSSortDescriptor(key: "styles", ascending: true)]; await b.settled(); await wait(0.2)
            check("a column sorts", b.sort == .styles && b.items.first?.id != first)
            table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]; await b.settled()
        } else { check("the list", false) }
        Prefs.shared.mode = .grid

        if let v = b.items.first(where: { $0.faces.contains { $0.isVariable } }) { check("a variable font shows its axes", !Inspector.axes(v).isEmpty) } else { check("a variable font", false) }
        if let f = b.items.flatMap(\.faces).first(where: { f in f.style == "Bold" && f.axes.contains { $0.tag == "wght" && $0.defaultValue != 700 } }), let font = await Loaded.font(f, size: 20) { check("a bold style starts at its own weight", Loaded.position(font)[0x77676874] == 700) }
        check("others show none", b.items.first { i in !i.faces.contains { $0.isVariable } }.map { Inspector.axes($0).isEmpty } ?? false)

        // Google
        await google.open(); check("Google Fonts is there", google.families.count > 1500)
        b.go(Browser.googlePlace); await b.settled(); b.search = "Lobster Two"; await b.settled()
        guard case .google(let family)? = b.items.first else { check("found at Google", false); return }
        check("found at Google", family.name == "Lobster Two")
        let start = Date(); b.setOn(true, [b.items[0]])
        check("downloaded and on", await until { lib.state(b.items[0].faces) == .on && google.busy.isEmpty }); print("      in \(ms(start)) ms")
        b.setOn(false, [b.items[0]]); check("off again, still downloaded", lib.state(b.items[0].faces) == .off && google.has(family))
        b.google.downloaded = true; b.search = ""; await b.settled(); check("the filter for downloaded families", b.items.contains { $0.name == "Lobster Two" })
        b.go(.all); b.search = "Lobster Two"; await b.settled(); check("it is part of the library as well", b.items.contains { $0.name == "Lobster Two" })
        let place = GoogleFonts.folder.appendingPathComponent(family.folderName), pile = lib.newCollection("Pile", with: Set(lib.faces(of: family).map(\.id)))
        check("in a collection it counts as used", !google.unused.contains(family.folderName)); lib.delete(collection: pile); check("and then it doesn't", google.unused.contains(family.folderName))
        let store = Storage.shared; store.measure(); let folderSize = FolderSize.of(place)?.bytes ?? 0
        check("the storage page knows what a download takes", await until { store.isMeasured && folderSize > 0 && store.size(ofDownloads: [family.folderName]) == folderSize && store.size(ofDownloads: google.unused) >= folderSize })
        check("and the user's folders", lib.document.sources.filter { !lib.isGoogle($0) }.allSatisfy { store.folders[$0.id]?.bytes ?? 0 > 0 } && store.allFolders > 0 && store.free > 0)
        // They come over the net, so on a busy Mac or a slow line they can be a bit later.
        for _ in 0..<20 where store.previews.files == 0 { await wait(0.5); store.measure() }
        if store.previews.files > 0 { store.clearPreviews(); check("previews can be cleared", await until { store.previews.files == 0 }) } else { check("there are previews to clear", false) }
        google.setOn(true, [family]); let was = lib.faces(of: family); Ask.answer = false; google.remove([family.folderName]); await wait(0.5)
        check("declined: the download stays", FileManager.default.fileExists(atPath: place.path) && lib.state(was) == .on)
        Ask.answer = true; google.remove([family.folderName])
        check("the download is gone and off", await until { !google.has(family) && lib.state(was) == .off && !FileManager.default.fileExists(atPath: place.path) })
        check("and its copies as well", await until { !((try? FileManager.default.contentsOfDirectory(atPath: Prefs.shared.activationFolder.path)) ?? []).contains { $0.contains("LobsterTwo") } })
        let trash = Place.test!.appendingPathComponent("Trash"), byHand = GoogleFonts.folder.appendingPathComponent("Made by me")
        check("nothing of it is in the Trash", !FileManager.default.fileExists(atPath: trash.appendingPathComponent(family.folderName).path))
        if let s = lib.googleSource, let f = lib.fonts.faces.first(where: { $0.health == .valid && $0.sourceID != s.id }) {
            try? FileManager.default.createDirectory(at: byHand, withIntermediateDirectories: true); try? FileManager.default.copyItem(at: f.url, to: byHand.appendingPathComponent(f.url.lastPathComponent))
            await lib.scan(s.id, sure: true); google.libraryChanged(); google.remove(["Made by me"])
            check("a folder that isn't from Google goes to the Trash", await until { !FileManager.default.fileExists(atPath: byHand.path) && FileManager.default.fileExists(atPath: trash.appendingPathComponent("Made by me/" + f.url.lastPathComponent).path) })
        } else { check("a folder that isn't from Google goes to the Trash", false) }
        b.search = "roboto"; await b.settled(); let hits = b.googleHits; check("Google's matches are offered", hits > 3); b.searchGoogle(); await b.settled(); check("and lead there with the same words", b.isGoogle && b.search == "roboto" && b.items.count == hits)
        await trials()
        b.go(.all)

        // A folder of its own, and what happens in it
        let folder = Place.test!.appendingPathComponent("Folder/Inside"), fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let some = lib.fonts.faces.filter { $0.health == .valid && $0.format == "TTF" && !$0.isVariable }.prefix(3)
        for s in some { try? fm.copyItem(at: s.url, to: folder.appendingPathComponent(s.url.lastPathComponent)) }
        lib.addFolders([folder.deletingLastPathComponent()])
        guard let source = lib.document.sources.last else { return }
        check("a new folder is read", await until { (lib.fonts.bySource[source.id]?.count ?? 0) == 3 })
        let mine = lib.fonts.bySource[source.id]?.first
        if let mine {
            lib.notice = nil; lib.setOn(true, [mine]); _ = await until { lib.notice != nil }; let new = folder.appendingPathComponent("moved." + mine.url.pathExtension)
            try? fm.moveItem(at: mine.url, to: new)
            check("a renamed file is noticed by itself and stays on", await until(15) { lib.fonts.bySource[source.id]?.contains { $0.path.hasSuffix("/moved." + mine.url.pathExtension) && lib.isOn($0) } == true })
            _ = await until { ((try? fm.contentsOfDirectory(atPath: Prefs.shared.activationFolder.path)) ?? []).contains { $0.hasSuffix("-" + new.lastPathComponent) } }; await wait(0.5)
            try? fm.removeItem(at: new)
            check("a deleted file that is on is shown as gone", await until(15) { lib.fonts.bySource[source.id]?.contains { $0.health == .missing } == true })
            if let gone = lib.fonts.bySource[source.id]?.first(where: { $0.health == .missing }) { lib.setOn(false, [gone]); check("and leaves once it is off", await until { lib.fonts.byID[gone.id] == nil }) }
        }
        lib.setAutomatic(.source(source.id), true)
        if let more = lib.fonts.faces.first(where: { f in f.health == .valid && f.format == "OTF" }) { try? fm.copyItem(at: more.url, to: folder.appendingPathComponent(more.url.lastPathComponent)); check("a new file goes on by itself", await until(15) { lib.fonts.bySource[source.id]?.contains { $0.format == "OTF" && lib.isOn($0) } == true }) }
        let away = folder.deletingLastPathComponent(), hidden = Place.test!.appendingPathComponent("Hidden")
        try? fm.moveItem(at: away, to: hidden); await lib.scan(source.id); check("a folder out of reach keeps its fonts", lib.away.contains(source.id) && (lib.fonts.bySource[source.id]?.count ?? 0) == 3); try? fm.moveItem(at: hidden, to: away); await lib.scan(source.id)
        lib.removeSource(source.id); check("removing the folder", await until { lib.fonts.bySource[source.id] == nil && !lib.document.sources.contains { $0.id == source.id } }); check("its files are still there", fm.fileExists(atPath: folder.path))
        check("only what was on before is on", lib.active == before)
        b.go(.all); Prefs.shared.mode = .grid; b.search = ""; b.clearFilters(); await b.settled(); await wait(0.5)
        if let grid = find(NSCollectionView.self, in: MainWindow.shared.window?.contentView) { await drop(grid) } else { check("a grid to drag from", false) }

        // Everything the settings' search leads to. FastFont's pages are short and fit into the smallest window, so this one is lower.
        do {
            let w = TestWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 260), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; let host = NSHostingView(rootView: AppSettings.pages.frame(width: 800, height: 260)); host.sizingOptions = []; w.contentView = host
            MainWindow.present?(w); await wait(0.6)
            func pages(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(pages) }
            func shown() -> NSScrollView? { pages(host).max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height } }
            var moved = 0
            for entry in Entries.all where entry.spot != nil {
                AppSettings.nav.open(entry.page == "general" ? "folders" : "general"); await wait(0.4)
                let before = shown(); AppSettings.nav.open(entry)
                var way: [Int] = [], lit: Int?
                for step in 0..<70 {
                    await wait(0.016)
                    if let s = shown(), s !== before { let y = Int(s.contentView.bounds.minY); if way.last != y { way.append(y) } }
                    if lit == nil, AppSettings.nav.lit == entry.spot { lit = step }
                }
                if way.last ?? -40 > -40 { moved += 1 }
                if env["FASTFONT_WAY"] != nil { print("      \(entry.page) \(entry.spot!): positions \(way), lit at step \(lit ?? -1)") }
                check("settings: \(entry.page) \(entry.spot!)", AppSettings.nav.sees(entry.spot!) && lit != nil)
            }
            check("some of them were further down", moved > 2)
            w.contentView = nil; w.close()
        }
        AppSettings.show("general"); await wait(0.5); check("the settings window", AppSettings.nav.sees("login"))
        AppSettings.window.window?.close()
        await lib.finish()
        let again = try? await LibraryStore(folder: Place.data).load(); let kept = again?.document; check("everything is saved", kept?.claims == lib.document.claims && kept?.collections == lib.document.collections && kept?.favorites == lib.document.favorites && kept?.sources.map(\.id) == lib.document.sources.map(\.id) && again?.faces.count == lib.fonts.faces.count)
        await adding()
    }

    /// Google families that are only opened to try them.
    private static func trials() async {
        let google = GoogleFonts.shared, lib = Library.shared, b = Browser.shared, t = Trials.shared, fm = FileManager.default
        func family(_ name: String) -> GoogleFamily? { google.families.first { $0.name == name } }
        guard let one = family("Recursive") ?? google.families.first(where: { $0.isVariable && !google.has($0) }), let two = family("Pacifico"), let three = family("Caveat") else { return check("families to try", false) }
        func place(_ f: GoogleFamily) -> URL { Trials.folder.appendingPathComponent(f.folderName) }
        let start = Date(), d = DetailsWindow.show(.google(one))
        check("a double-click brings all of it to try", await until(30) { !d.details.faces.isEmpty }); print("      in \(ms(start)) ms")
        check("with its axes", (d.details.face?.axes.count ?? 0) > 1 && d.details.isTrial)
        check("and it isn't in the library", !google.has(one) && lib.faces(of: one).isEmpty && fm.fileExists(atPath: place(one).path) && !fm.fileExists(atPath: GoogleFonts.folder.appendingPathComponent(one.folderName).path))
        Trials.look = 0.1; Trials.rest = 0.4
        // The sweeper is still in its long wait, so the next one is started by the next family.
        let e = DetailsWindow.show(.google(two)); check("another one", await until(30) { !e.details.faces.isEmpty })
        t.lookNow(); await wait(1); check("it stays while its window is open", t.faces[one.id] != nil && t.faces[two.id] != nil)
        d.window.close(); check("and goes away some time after", await until(8) { t.faces[one.id] == nil && !fm.fileExists(atPath: place(one).path) }); check("the other one is still there", t.faces[two.id] != nil)
        if let f = e.details.faces.first {
            t.kept([f]) { lib.setOn(true, $0) }
            check("switched on, it stays", await until(20) { google.has(two) && lib.state(lib.faces(of: two)) == .on && !lib.faces(of: two).isEmpty && google.busy.isEmpty })
            check("its window goes on with the files of the library", !e.details.isTrial && !e.details.faces.isEmpty && !fm.fileExists(atPath: place(two).path))
        }
        e.window.close(); await wait(0.8); check("also with its window closed", google.has(two))
        b.compared = []; b.compare([.google(three)]); check("compared without keeping it", await until(30) { !b.compared.isEmpty } && !google.has(three)); await wait(1); check("and it stays as long", t.faces[three.id] != nil)
        google.with([three]) { _ in }; check("kept while compared: it goes on there", await until(20) { google.has(three) && google.busy.isEmpty && !b.compared.isEmpty && b.compared.allSatisfy { lib.fonts.byID[$0.id] != nil } })
        b.compared = []
        for f in [two, three] { lib.setOn(false, lib.faces(of: f)); google.remove([f.folderName]) }
        check("and all is gone again", await until(10) { !google.has(two) && !google.has(three) && t.faces.isEmpty }); Trials.look = 60; Trials.rest = 1800
    }

    // MARK: Speed

    private static var gap = 0.0
    private static func speed() async {
        // The longest time the main thread didn't answer.
        var last = CACurrentMediaTime(), running = true
        Task { while running { try? await Task.sleep(for: .milliseconds(1)); let now = CACurrentMediaTime(); gap = max(gap, now - last); last = now } }
        func measured(_ name: String, _ work: () async -> Void) async { gap = 0; last = CACurrentMediaTime(); let t = Date(); await work(); print("\(name): \(ms(t)) ms, longest wait \(Int(gap * 1000)) ms") }
        let b = Browser.shared
        b.go(.all); await b.settled(); await wait(1)
        await measured("search") { for w in ["h", "he", "hel", "helv"] { b.search = w; await b.settled() } }
        b.search = ""; await b.settled(); await wait(0.3)
        await measured("active") { b.go(.active); await b.settled() }
        await measured("all") { b.go(.all); await b.settled() }
        if let grid = find(GridView.self, in: MainWindow.shared.window?.contentView), let s = grid.enclosingScrollView {
            await measured("scrolling 600 steps") { for i in 0..<600 { grid.scroll(NSPoint(x: 0, y: CGFloat(i) * 60)); s.reflectScrolledClipView(s.contentView); await wait(0.004) } }
            await measured("size slider") { for i in 0..<40 { Prefs.shared.size = 24 + Double(i); await wait(0.016) } }
            Prefs.shared.size = 32
        }
        await measured("licences, first time") { b.go(.all); b.criteria.licences = [.open]; await b.settled() }; print("      \(b.items.count) families")
        for l in FontLicence.allCases { await measured("licence \(l.rawValue)") { b.criteria.licences = [l]; await b.settled() }; print("      \(b.items.count) families") }
        b.clearFilters(); await b.settled()
        print("memory before the finder: \(memory()) MB")
        await measured("finder gets to know the library") { b.go(.finder); await wait(0.5); await FontFinder.shared.settled() }
        print("memory with the finder: \(memory()) MB")
        for file in (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: env["FASTFONT_PICTURES"] ?? "/dev/null"), includingPropertiesForKeys: nil)) ?? [] where FontFinder.isPicture(file) { await measured("finder, \(file.lastPathComponent)") { FontFinder.shared.take(file); await FontFinder.shared.settled() }; print("      \(FontFinder.shared.best.map { FinderRow.name($0.font) })") }
        FontFinder.shared.clear(); b.go(.all); await b.settled(); await wait(1)
        running = false
        print("memory: \(memory()) MB")
        var use = rusage(); getrusage(RUSAGE_SELF, &use); let before = Double(use.ru_utime.tv_sec + use.ru_stime.tv_sec) + Double(use.ru_utime.tv_usec + use.ru_stime.tv_usec) / 1e6
        if env["FASTFONT_WAIT"] != nil { await wait(60) }
        await wait(10); getrusage(RUSAGE_SELF, &use)
        print("idle: \(String(format: "%.2f", (Double(use.ru_utime.tv_sec + use.ru_stime.tv_sec) + Double(use.ru_utime.tv_usec + use.ru_stime.tv_usec) / 1e6 - before) * 10)) % of one core")
    }
    private static func memory() -> Int {
        var info = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { _ = task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return Int(info.phys_footprint >> 20)
    }
}
#endif
