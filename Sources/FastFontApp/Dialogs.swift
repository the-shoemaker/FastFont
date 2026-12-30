import AppKit
import FastFontCore

/// Asks for a name, with the system's own dialog.
@MainActor
enum NameSheet {
    /// For tests, instead of asking.
    static var answer: (name: String, automatic: Bool)?

    private static func ask(_ title: String, _ text: String, _ verb: String, name: String, automatic: String? = nil, isOn: Bool = false) -> (name: String, automatic: Bool)? {
        if let answer { return answer }
        let alert = NSAlert(), field = NSTextField(string: name)
        alert.messageText = title; alert.informativeText = text
        alert.addButton(withTitle: verb); alert.addButton(withTitle: String(localized: "Cancel"))
        field.placeholderString = String(localized: "Name"); field.alignment = .left; field.setAccessibilityLabel(String(localized: "Name"))
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: automatic == nil ? 24 : 54))
        field.frame = NSRect(x: 0, y: box.frame.height - 24, width: 260, height: 24); box.addSubview(field)
        var check: NSButton?
        if let automatic { let c = NSButton(checkboxWithTitle: automatic, target: nil, action: nil); c.state = isOn ? .on : .off; c.frame = NSRect(x: 0, y: 0, width: 260, height: 20); box.addSubview(c); check = c }
        alert.accessoryView = box; alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let new = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return new.isEmpty ? nil : (new, check?.state == .on)
    }

    static func newCollection(with ids: Set<String> = []) {
        guard let new = ask(String(localized: "New Collection"), ids.isEmpty ? String(localized: "Fonts can be in as many collections as you like. The files stay where they are.") : String(localized: "\(ids.count) styles go into it. The files stay where they are."), String(localized: "Create"),
                            name: "", automatic: String(localized: "Activate new fonts automatically")) else { return }
        let id = Library.shared.newCollection(new.name, automatic: new.automatic, with: ids)
        if ids.isEmpty { Browser.shared.go(.collection(id)) } else { Library.shared.notice = .init(text: String(localized: "“\(new.name)” created"), canUndo: true) }
    }
    static func rename(_ c: FontCollection) {
        if let new = ask(String(localized: "Rename Collection"), "", String(localized: "Rename"), name: c.name) { Library.shared.rename(collection: c.id, new.name) }
    }
    static func newFilter(_ criteria: SmartFilterCriteria) {
        guard let new = ask(String(localized: "New Smart Filter"), String(localized: "It always shows the fonts that fit your current search and filters, new ones as well."), String(localized: "Create"),
                            name: criteria.searchText, automatic: String(localized: "Activate new matches automatically")) else { return }
        let id = Library.shared.newFilter(new.name, criteria, automatic: new.automatic)
        Browser.shared.go(.smartFilter(id))
    }
    static func keep(_ text: String) {
        if let new = ask(String(localized: "Keep Sample Text"), "“\(text)”", String(localized: "Keep"), name: "") { Prefs.shared.ownTexts[new.name] = text }
    }
    static func rename(_ f: SmartFontFilter) {
        if let new = ask(String(localized: "Rename Smart Filter"), "", String(localized: "Rename"), name: f.name) { Library.shared.change(filter: f.id, name: new.name) }
    }
}
