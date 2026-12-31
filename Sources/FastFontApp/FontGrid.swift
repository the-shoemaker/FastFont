import AppKit
import FastFontCore
import SwiftUI

extension NSPasteboard.PasteboardType { static let fonts = NSPasteboard.PasteboardType("ch.fastfont.items") }

/// What grid and list share: the items, choosing, dragging and the keyboard.
@MainActor
class FontListCoordinator: NSObject {
    var items: [BrowserItem] = [], version = -1, turn = -1, size = 0.0, text = "", isUpdating = false
    let browser = Browser.shared
    /// The items being dragged, for the collections in the sidebar.
    static var dragged: [BrowserItem] = []

    /// What a click on one item means: all chosen ones if it is one of them.
    func meant(_ index: Int) -> [BrowserItem] {
        guard items.indices.contains(index) else { return browser.selected }
        return browser.selection.contains(items[index].id) ? browser.selected : [items[index]]
    }
    func writer(_ index: Int) -> NSPasteboardWriting {
        let p = NSPasteboardItem(), item = items[index]
        p.setString(item.id, forType: .fonts)
        // So a font can also be dragged into the Finder or a mail.
        if case .face(let f) = item.sample, f.health == .valid { p.setString(f.url.absoluteString, forType: .fileURL) } else if let f = item.faces.first { p.setString(f.url.absoluteString, forType: .fileURL) }
        return p
    }
    /// Space, Return and ⌫. True if it was one of them.
    func key(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        switch event.keyCode {
        case 49: QuickLook.toggle(); return true
        case 53: guard QuickLook.isOpen else { return false }; QuickLook.close(); return true
        case 36, 76: if let one = browser.selected.first { DetailsWindow.show(one) }; return true
        case 51, 117:
            guard case .collection(let id) = browser.place, !browser.selection.isEmpty else { return false }
            Library.shared.remove(browser.selectedFaces, from: id); return true
        default: return false
        }
    }
    /// One line under the name.
    static func note(_ item: BrowserItem) -> (text: String, isOn: Bool, isProblem: Bool) {
        let library = Library.shared, faces = item.faces, on = faces.lazy.filter(library.isOn).count
        var parts: [String] = []
        switch item {
        case .fonts(let e):
            if e.faces.count == 1, !Prefs.shared.byFamily || e.family.styles.count == 1 { parts.append(e.faces[0].style) } else { parts.append(String(localized: "\(e.faces.count) styles")) }
            if e.faces.allSatisfy({ $0.health == .broken }) { return (String(localized: "Damaged file"), false, true) }
            if e.faces.contains(where: { $0.health == .missing }) { return (String(localized: "File is gone, still active"), true, true) }
            if Browser.shared.place == .duplicates { let n = e.faces.map { library.fonts.copies[$0.styleKey] ?? 1 }.max() ?? 1; if n > 1 { parts.append(String(localized: "\(n) copies")) } }
            if e.family.isVariable, e.faces.contains(where: \.isVariable) { parts.append(String(localized: "Variable")) }
        case .google(let f):
            if GoogleFonts.shared.busy.contains(f.id) { return (String(localized: "Downloading…"), false, false) }
            parts.append(GoogleFonts.category(f.category))
            parts.append(f.isVariable ? String(localized: "Variable") : String(localized: "\(f.styles.count) styles"))
            if on == 0, !faces.isEmpty { parts.append(String(localized: "Downloaded")) }
        }
        if on > 0, on < faces.count { parts.append(String(localized: "\(on) of \(faces.count) active")) }
        return (parts.joined(separator: " · "), on > 0, false)
    }
    /// The look of `PartStatus` for a cell: a symbol and a word, never only a colour.
    static func problem(_ text: String) -> NSAttributedString {
        let symbol = NSTextAttachment(), line = NSMutableAttributedString()
        symbol.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .regular).applying(.init(paletteColors: [.systemOrange])))
        line.append(NSAttributedString(attachment: symbol)); line.append(NSAttributedString(string: " " + text))
        line.addAttributes([.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor], range: NSRange(location: 0, length: line.length))
        return line
    }
    static func state(_ item: BrowserItem) -> Library.State { let f = item.faces; return f.isEmpty ? .off : Library.shared.state(f) }
    static func isBusy(_ item: BrowserItem) -> Bool { if case .google(let f) = item { GoogleFonts.shared.busy.contains(f.id) } else { false } }
}

struct FontGrid: NSViewRepresentable {
    // Read here, so that every change of them comes by.
    let version: Int, turn: Int, selection: Set<String>, size: Double, text: String, active: Set<String>, favorites: Set<String>, busy: Set<String>

    final class Coordinator: FontListCoordinator, NSCollectionViewDataSource, NSCollectionViewDelegate, NSCollectionViewDelegateFlowLayout {
        weak var view: GridView?
        func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }
        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }
        func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
            let cell = view.makeItem(withIdentifier: FontCell.id, for: path) as! FontCell
            cell.show(items[path.item], text: text, size: size)
            return cell
        }
        func collectionView(_ view: NSCollectionView, layout: NSCollectionViewLayout, sizeForItemAt path: IndexPath) -> NSSize { (view as? GridView)?.itemSize(size) ?? NSSize(width: 260, height: 120) }
        func collectionView(_ view: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) { chosen() }
        func collectionView(_ view: NSCollectionView, didDeselectItemsAt paths: Set<IndexPath>) { chosen() }
        private func chosen() { guard !isUpdating, let view else { return }; browser.selection = Set(view.selectionIndexPaths.compactMap { items.indices.contains($0.item) ? items[$0.item].id : nil }) }
        func collectionView(_ view: NSCollectionView, canDragItemsAt indexes: IndexSet, with event: NSEvent) -> Bool { true }
        func collectionView(_ view: NSCollectionView, pasteboardWriterForItemAt path: IndexPath) -> NSPasteboardWriting? { writer(path.item) }
        func collectionView(_ view: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint, forItemsAt paths: Set<IndexPath>) { Self.dragged = paths.sorted().map { items[$0.item] } }
        func collectionView(_ view: NSCollectionView, draggingSession session: NSDraggingSession, endedAt point: NSPoint, dragOperation: NSDragOperation) { Self.dragged = [] }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator, view = GridView(), layout = NSCollectionViewFlowLayout(), scroll = SoftScroll()
        scroll.reaches = true
        layout.minimumInteritemSpacing = GridView.gap; layout.minimumLineSpacing = GridView.gap; layout.sectionInset = NSEdgeInsets(top: 6, left: GridView.edge, bottom: 24, right: GridView.edge)
        view.collectionViewLayout = layout
        view.register(FontCell.self, forItemWithIdentifier: FontCell.id)
        view.isSelectable = true; view.allowsMultipleSelection = true; view.allowsEmptySelection = true; view.backgroundColors = [.clear]
        view.dataSource = c; view.delegate = c; view.owner = c; c.view = view
        view.setDraggingSourceOperationMask(.copy, forLocal: false); view.setDraggingSourceOperationMask(.copy, forLocal: true)
        view.setAccessibilityLabel(String(localized: "Fonts"))
        scroll.documentView = view; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        c.browser.focusList = { [weak view] in view?.window?.makeFirstResponder(view) }
        c.browser.showSelection = { [weak view] in
            guard let view, let first = view.selectionIndexPaths.min(), let at = view.layoutAttributesForItem(at: first)?.frame else { return }
            if !view.visibleRect.insetBy(dx: 0, dy: 60).contains(at) { view.scrollToItems(at: [first], scrollPosition: .centeredVertically) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        guard let view = c.view else { return }
        c.isUpdating = true
        defer { c.isUpdating = false }
        let resized = c.size != size
        // The font in the middle stays there while the previews grow.
        let middle = resized ? view.indexPathForItem(at: NSPoint(x: view.visibleRect.midX, y: view.visibleRect.midY)) ?? view.indexPathsForVisibleItems().sorted().first : nil
        c.size = size; c.text = text
        if c.version != version {
            let new = c.browser.items, same = new.count == c.items.count && zip(new, c.items).allSatisfy { $0.id == $1.id }
            c.items = new; c.version = version
            if !same { view.reloadData() }
            if c.turn != turn { c.turn = turn; if !same || scroll.contentView.bounds.minY > -SoftEdge.reach { view.scroll(NSPoint(x: 0, y: -SoftEdge.reach)) } }
        }
        if resized { view.collectionViewLayout?.invalidateLayout(); if let middle, middle.item < c.items.count { view.layoutSubtreeIfNeeded(); view.scrollToItems(at: [middle], scrollPosition: .centeredVertically) } }
        let wanted = Set(c.items.indices.lazy.filter { selection.contains(c.items[$0].id) }.map { IndexPath(item: $0, section: 0) })
        if selection.isEmpty ? !view.selectionIndexPaths.isEmpty : view.selectionIndexPaths != wanted { view.selectionIndexPaths = wanted }
        for cell in view.visibleItems() { if let cell = cell as? FontCell, let path = view.indexPath(for: cell), c.items.indices.contains(path.item) { cell.show(c.items[path.item], text: text, size: size) } }
    }
}

final class GridView: NSCollectionView {
    static let gap: CGFloat = 12, edge: CGFloat = 18
    weak var owner: FontListCoordinator?
    private var lastWidth: CGFloat = 0

    func itemSize(_ size: Double) -> NSSize {
        let room = max(200, bounds.width - Self.edge * 2), least = min(room, max(230, 170 + size * 2.6)), columns = max(1, floor((room + Self.gap) / (least + Self.gap)))
        return NSSize(width: floor((room - Self.gap * (columns - 1)) / columns), height: ceil(size * 1.55) + 78)
    }
    override func setFrameSize(_ new: NSSize) {
        super.setFrameSize(new)
        if new.width != lastWidth { lastWidth = new.width; collectionViewLayout?.invalidateLayout() }
    }
    /// The card under the pointer. Asked from the grid and not from each card, so that none stays lit when the list moves away under the pointer.
    private weak var lit: FontCell?
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if area == nil { let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self); addTrackingArea(a); area = a }
        point()
    }
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); point() }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); point() }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); light(nil) }
    private func point() {
        guard let window, window.isKeyWindow else { return light(nil) }
        let at = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        light(visibleRect.contains(at) && at.y > visibleRect.minY + SoftEdge.closed ? indexPathForItem(at: at).flatMap { item(at: $0) as? FontCell } : nil)
    }
    func light(_ cell: FontCell?) { guard lit !== cell else { return }; lit?.isLit = false; lit = cell; cell?.isLit = true }

    override func keyDown(with event: NSEvent) { if owner?.key(event) != true { super.keyDown(with: event) } }
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)), let owner, owner.items.indices.contains(path.item) { owner.browser.doubleClicked(owner.items[path.item]) }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)), let owner, owner.items.indices.contains(path.item) else { return nil }
        if !owner.browser.selection.contains(owner.items[path.item].id) { owner.browser.selection = [owner.items[path.item].id] }
        return FontMenu.make(owner.browser.selected)
    }
}

/// A font in the grid: its text large, its name and a switch below. Everything starts at the left.
final class FontCell: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("font")
    private var card: FontCard { view as! FontCard }
    override func loadView() { view = FontCard() }
    func show(_ item: BrowserItem, text: String, size: Double) { card.show(item, text: text, size: size) }
    var isLit = false { didSet { card.isLit = isLit } }
    override var isSelected: Bool { didSet { card.isChosen = isSelected } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { card.isChosen = isSelected || highlightState == .forSelection } }
    override func prepareForReuse() { super.prepareForReuse(); isLit = false; card.preview.clear() }
}

final class FontCard: NSView {
    let preview = PreviewView()
    private let name = NSTextField(labelWithString: ""), note = NSTextField(labelWithString: ""), toggle = NSSwitch(), heart = NSImageView(), wait = NSProgressIndicator()
    private var item: BrowserItem?
    var isChosen = false { didSet { if isChosen != oldValue { needsDisplay = true; setAccessibilitySelected(isChosen) } } }
    /// While the pointer is on it: a little brighter, and with the things one does most.
    var isLit = false { didSet { if isLit != oldValue { needsDisplay = true; if isLit, tools == nil { makeTools() }; tools?.isHidden = !isLit; refreshTools() } } }
    private var tools: NSStackView?
    private func makeTools() {
        let own: [(String, String, Selector)] = [("heart", String(localized: "Add to Favorites"), #selector(like)), ("rectangle.split.1x2", String(localized: "Compare"), #selector(compare)), ("info.circle", String(localized: "Show Details"), #selector(details))]
        let row = NSStackView(views: own.map { symbol, name, action in
            let b = CardButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: name)!.withSymbolConfiguration(.init(pointSize: 12.5, weight: .regular))!, target: self, action: action)
            b.isBordered = false; b.contentTintColor = .secondaryLabelColor; b.word = name; b.refusesFirstResponder = true; b.setAccessibilityLabel(name)
            b.widthAnchor.constraint(equalToConstant: 30).isActive = true; b.heightAnchor.constraint(equalToConstant: 28).isActive = true
            return b
        })
        row.spacing = 0; row.wantsLayer = true; row.layer?.cornerRadius = 9; row.layer?.cornerCurve = .continuous; row.layer?.borderWidth = 1
        addSubview(row); tools = row; needsLayout = true
    }
    private func refreshTools() {
        guard isLit, let tools, let item, let b = tools.arrangedSubviews.first as? CardButton else { return }
        let on = Library.shared.isFavorite(item.faces)
        b.image = NSImage(systemSymbolName: on ? "heart.fill" : "heart", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12.5, weight: .regular)); b.word = on ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites"); b.setAccessibilityLabel(b.word)
        effectiveAppearance.performAsCurrentDrawingAppearance { tools.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.96).cgColor; tools.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor }
    }
    @objc private func like() { if let item { Browser.shared.with([item]) { Library.shared.toggleFavorite($0) } } }
    @objc private func compare() { if let item { Browser.shared.compare([item]) } }
    @objc private func details() { if let item { DetailsWindow.show(item) } }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 120))
        wantsLayer = true
        layer?.cornerRadius = 14; layer?.cornerCurve = .continuous; layer?.borderWidth = 1
        name.font = .systemFont(ofSize: 13, weight: .medium); name.lineBreakMode = .byTruncatingTail
        note.font = .systemFont(ofSize: 11.5); note.textColor = .secondaryLabelColor; note.lineBreakMode = .byTruncatingTail
        toggle.controlSize = .mini; toggle.target = self; toggle.action = #selector(flip)
        heart.image = NSImage(systemSymbolName: "heart.fill", accessibilityDescription: String(localized: "Favorite"))?.withSymbolConfiguration(.init(pointSize: 10, weight: .regular)); heart.contentTintColor = .tertiaryLabelColor; heart.unregisterDraggedTypes()
        wait.style = .spinning; wait.controlSize = .small; wait.isDisplayedWhenStopped = false
        for v in [preview, name, note, toggle, heart, wait] as [NSView] { addSubview(v) }
        setAccessibilityElement(true); setAccessibilityRole(.button)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isChosen ? 0.12 : isLit ? 0.07 : 0.045).cgColor
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(isChosen ? 0.38 : isLit ? 0.16 : 0.08).cgColor
    }
    override func layout() {
        super.layout()
        let inset: CGFloat = 16, w = bounds.width, foot = bounds.height - 50
        preview.frame = NSRect(x: inset, y: 12, width: w - inset * 2, height: foot - 16)
        if let tools { let s = tools.fittingSize; tools.frame = NSRect(x: w - 10 - s.width, y: 10, width: s.width, height: s.height) }
        let t = toggle.intrinsicContentSize
        toggle.frame = NSRect(x: w - inset - t.width, y: foot + (36 - t.height) / 2, width: t.width, height: t.height)
        wait.frame = NSRect(x: w - inset - 16, y: foot + 10, width: 16, height: 16)
        let room = toggle.frame.minX - inset - 12, own = heart.isHidden ? room : min(ceil(name.attributedStringValue.size().width) + 6, room - 18)
        name.frame = NSRect(x: inset, y: foot, width: own, height: 17); heart.frame = NSRect(x: inset + own + 3, y: foot + 2, width: 13, height: 13)
        note.frame = NSRect(x: inset, y: foot + 18, width: room, height: 16)
    }
    func show(_ item: BrowserItem, text: String, size: Double) {
        self.item = item
        let library = Library.shared, info = FontListCoordinator.note(item), state = FontListCoordinator.state(item), busy = FontListCoordinator.isBusy(item)
        if name.stringValue != item.name { name.stringValue = item.name }
        if info.isProblem { note.attributedStringValue = FontListCoordinator.problem(info.text) } else if note.stringValue != info.text { note.stringValue = info.text }
        note.textColor = .secondaryLabelColor
        let on = state == .on ? NSControl.StateValue.on : .off
        if toggle.state != on { toggle.state = on }
        toggle.isHidden = busy; if busy { wait.startAnimation(nil) } else { wait.stopAnimation(nil) }
        heart.isHidden = !library.isFavorite(item.faces)
        toggle.setAccessibilityLabel(String(localized: "\(item.name) active"))
        setAccessibilityLabel([item.name, info.text, state == .on ? String(localized: "Active") : ""].filter { !$0.isEmpty }.joined(separator: ", "))
        refreshTools()
        preview.show(item.sample, item.text(text), size: size)
        needsLayout = true
    }
    @objc private func flip() {
        guard let item else { return }
        let browser = Browser.shared, on = toggle.state == .on
        browser.setOn(on, browser.selection.contains(item.id) ? browser.selected : [item])
        // Declined, or there was nothing to switch.
        toggle.state = FontListCoordinator.state(item) == .on ? .on : .off
    }
    override func accessibilityPerformPress() -> Bool { guard let item else { return false }; Browser.shared.selection = [item.id]; return true }
}

/// A small button on a card, with the app's own word beside it.
final class CardButton: NSButton {
    var word = ""
    private let id = UUID()
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)) }
    override func mouseEntered(with event: NSEvent) { contentTintColor = .labelColor; Tips.shared.enter(id, self, .bottom, wait: 0.5, isCard: false, AnyView(TipWord(text: Text(verbatim: word), keys: nil))) }
    override func mouseExited(with event: NSEvent) { contentTintColor = .secondaryLabelColor; Tips.shared.leave(id) }
}

struct FontTable: NSViewRepresentable {
    let version: Int, turn: Int, selection: Set<String>, size: Double, text: String, active: Set<String>, favorites: Set<String>, busy: Set<String>, isGoogle: Bool

    final class Coordinator: FontListCoordinator, NSTableViewDataSource, NSTableViewDelegate {
        weak var view: ListView?
        func numberOfRows(in tableView: NSTableView) -> Int { items.count }
        func tableView(_ table: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { QuietRow() }
        func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, items.indices.contains(row) else { return nil }
            let cell = table.makeView(withIdentifier: column.identifier, owner: nil) as? ListCell ?? ListCell(column.identifier)
            cell.show(items[row], text: text, size: size)
            return cell
        }
        func tableViewSelectionDidChange(_ notification: Notification) { guard !isUpdating, let view else { return }; browser.selection = Set(view.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0].id : nil }) }
        func tableView(_ table: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { writer(row) }
        func tableView(_ table: NSTableView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint, forRowIndexes rows: IndexSet) { Self.dragged = rows.map { items[$0] } }
        func tableView(_ table: NSTableView, draggingSession session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { Self.dragged = [] }
        func tableView(_ table: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard !isUpdating, let d = table.sortDescriptors.first, let sort = d.key.flatMap(FontQuery.Sort.init) else { return }
            // Names go up first, numbers down. A click turns that around.
            browser.sort = sort; browser.isReversed = !d.ascending
        }
        @objc func open(_ sender: NSTableView) { if items.indices.contains(sender.clickedRow) { browser.doubleClicked(items[sender.clickedRow]) } }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator, view = ListView(), scroll = NSScrollView()
        let columns: [(String, String, CGFloat, CGFloat, FontQuery.Sort?)] = [
            ("on", "", 46, 46, .status), ("name", String(localized: "Name"), 170, 90, .name), ("preview", String(localized: "Preview"), 420, 120, nil), ("styles", String(localized: "Styles"), 110, 60, .styles),
            ("source", isGoogle ? String(localized: "Category") : String(localized: "Folder"), 130, 60, .source), ("copies", isGoogle ? String(localized: "Rank") : String(localized: "Copies"), 66, 50, .copies), ("added", isGoogle ? String(localized: "Changed") : String(localized: "Added"), 90, 76, .added)]
        for (id, title, width, least, sort) in columns {
            let column = NSTableColumn(identifier: .init(id)); column.title = title; column.width = width; column.minWidth = least
            if id == "on" { column.maxWidth = 46 }
            if let sort, !isGoogle { column.sortDescriptorPrototype = NSSortDescriptor(key: sort.rawValue, ascending: true) }
            column.headerCell.alignment = .left
            view.addTableColumn(column)
        }
        view.autosaveName = isGoogle ? "google" : "fonts"; view.autosaveTableColumns = Place.test == nil
        view.style = .inset; view.allowsMultipleSelection = true; view.intercellSpacing = NSSize(width: 14, height: 0); view.backgroundColor = .clear; view.gridStyleMask = []; view.columnAutoresizingStyle = .noColumnAutoresizing
        view.dataSource = c; view.delegate = c; view.owner = c; view.target = c; view.doubleAction = #selector(Coordinator.open(_:)); c.view = view
        view.setDraggingSourceOperationMask(.copy, forLocal: false); view.setDraggingSourceOperationMask(.copy, forLocal: true)
        view.setAccessibilityLabel(String(localized: "Fonts"))
        scroll.documentView = view; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        c.browser.focusList = { [weak view] in view?.window?.makeFirstResponder(view) }
        c.browser.showSelection = { [weak view] in if let view, let first = view.selectedRowIndexes.first { view.scrollRowToVisible(first) } }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        guard let view = c.view else { return }
        c.isUpdating = true
        defer { c.isUpdating = false }
        let height = max(40, ceil(size * 1.5) + 14)
        if view.rowHeight != height { view.rowHeight = height }
        c.size = size; c.text = text
        if c.version != version {
            let new = c.browser.items, same = new.count == c.items.count && zip(new, c.items).allSatisfy { $0.id == $1.id }
            c.items = new; c.version = version
            if !same { view.reloadData() }
            if c.turn != turn { c.turn = turn; view.scroll(NSPoint(x: 0, y: -(view.headerView?.frame.height ?? 0))) }
        }
        let wanted = IndexSet(c.items.indices.filter { selection.contains(c.items[$0].id) })
        if view.selectedRowIndexes != wanted { view.selectRowIndexes(wanted, byExtendingSelection: false) }
        let rows = view.rows(in: view.visibleRect)
        for row in rows.location..<(rows.location + rows.length) where c.items.indices.contains(row) {
            for column in 0..<view.numberOfColumns { (view.view(atColumn: column, row: row, makeIfNecessary: false) as? ListCell)?.show(c.items[row], text: text, size: size) }
        }
    }
}

final class ListView: NSTableView {
    weak var owner: FontListCoordinator?
    private var lastRoom: CGFloat = 0
    /// The row under the pointer.
    private weak var lit: QuietRow?
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if area == nil { let a = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self); addTrackingArea(a); area = a }
        point()
    }
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); point() }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); light(nil) }
    private func point() {
        guard let window, window.isKeyWindow else { return light(nil) }
        let at = convert(window.mouseLocationOutsideOfEventStream, from: nil), row = visibleRect.contains(at) ? row(at: at) : -1
        light(row >= 0 ? rowView(atRow: row, makeIfNecessary: false) as? QuietRow : nil)
    }
    private func light(_ row: QuietRow?) { guard lit !== row else { return }; lit?.isLit = false; lit = row; row?.isLit = true }
    /// The preview takes the room the other columns leave. What hardly matters goes first when it gets narrow.
    override func viewWillDraw() { fit(); super.viewWillDraw() }
    override func resizeSubviews(withOldSize old: NSSize) { super.resizeSubviews(withOldSize: old); fit() }
    private func fit() {
        guard let room = enclosingScrollView?.contentSize.width, room > 0, room != lastRoom, let preview = tableColumns.first(where: { $0.identifier.rawValue == "preview" }) else { return }
        lastRoom = room
        for c in tableColumns { switch c.identifier.rawValue { case "added": c.isHidden = room < 860; case "copies": c.isHidden = room < 780; case "source": c.isHidden = room < 700; case "styles": c.isHidden = room < 540; default: break } }
        let shown = tableColumns.filter { !$0.isHidden }, others = shown.filter { $0 !== preview }.reduce(0) { $0 + $1.width } + CGFloat(shown.count) * intercellSpacing.width + 34
        preview.width = max(preview.minWidth, room - others)
    }
    override func keyDown(with event: NSEvent) { if owner?.key(event) != true { super.keyDown(with: event) } }
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard let owner, owner.items.indices.contains(row) else { return nil }
        if !owner.browser.selection.contains(owner.items[row].id) { owner.browser.selection = [owner.items[row].id] }
        return FontMenu.make(owner.browser.selected)
    }
}

/// Chosen rows are grey like everywhere else in the app.
final class QuietRow: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    var isLit = false { didSet { if isLit != oldValue { needsDisplay = true } } }
    override func prepareForReuse() { super.prepareForReuse(); isLit = false }
    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard isLit, !isSelected else { return }
        NSColor.labelColor.withAlphaComponent(0.04).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 9, yRadius: 9).fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 9, yRadius: 9).fill()
    }
}

private final class ListCell: NSView {
    private let label = NSTextField(labelWithString: ""), preview: PreviewView?, toggle: NSSwitch?, wait = NSProgressIndicator()
    private var item: BrowserItem?
    init(_ id: NSUserInterfaceItemIdentifier) {
        preview = id.rawValue == "preview" ? PreviewView() : nil; toggle = id.rawValue == "on" ? NSSwitch() : nil
        super.init(frame: .zero)
        identifier = id
        label.lineBreakMode = .byTruncatingTail; label.alignment = .left
        label.font = id.rawValue == "name" ? .systemFont(ofSize: 13, weight: .medium) : .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        if id.rawValue != "name" { label.textColor = .secondaryLabelColor }
        if let preview { addSubview(preview) } else if let toggle {
            toggle.controlSize = .mini; toggle.target = self; toggle.action = #selector(flip); addSubview(toggle)
            wait.style = .spinning; wait.controlSize = .small; wait.isDisplayedWhenStopped = false; addSubview(wait)
        } else { addSubview(label) }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        preview?.frame = bounds
        if let toggle { let s = toggle.intrinsicContentSize; toggle.frame = NSRect(x: 0, y: (bounds.height - s.height) / 2, width: s.width, height: s.height); wait.frame = NSRect(x: 6, y: (bounds.height - 16) / 2, width: 16, height: 16) }
        label.frame = NSRect(x: 0, y: (bounds.height - 17) / 2, width: bounds.width, height: 17)
    }
    override func prepareForReuse() { super.prepareForReuse(); preview?.clear() }
    func show(_ item: BrowserItem, text: String, size: Double) {
        self.item = item
        switch identifier!.rawValue {
        case "on":
            let busy = FontListCoordinator.isBusy(item), on: NSControl.StateValue = FontListCoordinator.state(item) == .on ? .on : .off
            if toggle!.state != on { toggle!.state = on }
            toggle!.isHidden = busy; if busy { wait.startAnimation(nil) } else { wait.stopAnimation(nil) }
            toggle!.setAccessibilityLabel(String(localized: "\(item.name) active"))
        case "preview": preview!.show(item.sample, item.text(text), size: size)
        case "name": set(item.name + (Library.shared.isFavorite(item.faces) ? "  ♥︎" : ""))
        case "styles": set(FontListCoordinator.note(item).text)
        case "source":
            switch item { case .google(let f): set(GoogleFonts.category(f.category)); case .fonts(let e): set(e.faces[0].folder.isEmpty ? Library.shared.document.sources.first { $0.id == e.faces[0].sourceID }?.name ?? "" : (e.faces[0].folder as NSString).lastPathComponent) }
        case "copies":
            switch item { case .google(let f): set(f.popularity < 100_000 ? "\(f.popularity)" : ""); case .fonts(let e): let n = e.faces.map { Library.shared.fonts.copies[$0.styleKey] ?? 1 }.max() ?? 1; set(n > 1 ? "\(n)" : "") }
        default:
            switch item { case .google(let f): set(PartDate.from(f.changed).map(PartDate.day) ?? ""); case .fonts(let e): set(e.faces.compactMap(\.added).max().map(PartDate.day) ?? "") }
        }
    }
    private func set(_ s: String) { if label.stringValue != s { label.stringValue = s; toolTip = s } }
    @objc private func flip() {
        guard let item, let toggle else { return }
        let browser = Browser.shared
        browser.setOn(toggle.state == .on, browser.selection.contains(item.id) ? browser.selected : [item])
        toggle.state = FontListCoordinator.state(item) == .on ? .on : .off
    }
}
