import AppKit
import FastFontCore
import SwiftUI

/// The settings window. The look comes from Parts, here are only FastFont's own pages.
@MainActor
enum AppSettings {
    static let nav = PartNav(start: "general", defaults: Place.defaults) { Entries.all }
    static let groups = [[PartTab("general", "General", "gearshape"), PartTab("look", "Appearance", "circle.lefthalf.filled"), PartTab("sidebar", "Sidebar", "sidebar.left")],
                         [PartTab("fonts", "Fonts", "textformat"), PartTab("google", .ready("Google Fonts"), "globe")], [PartTab("folders", "Folders", "folder"), PartTab("storage", "Storage", "internaldrive")]]
    static var window = make(NSWindow.self)
    static func make(_ kind: NSWindow.Type) -> PartWindow {
        PartWindow(title: String(localized: "FastFont Settings"), nav: nav, defaults: Place.defaults, kind: kind) {
            pages
        }
    }
    static var pages: some View {
        PartSettings(nav: nav, groups: groups, defaults: Place.defaults) { id in
            switch id {
            case "look": LookPage()
            case "sidebar": SidebarPage()
            case "fonts": FontsPage()
            case "google": GooglePage()
            case "folders": FoldersPage()
            case "storage/google": DownloadsPage()
            case _ where id.hasPrefix("storage"):
                if let s = Library.shared.document.sources.first(where: { id == "storage/" + $0.id.uuidString }) { FolderPage(source: s) } else { StoragePage() }
            case _ where PartAbout.pages.contains(id): PartAbout(About.app, page: id, updates: Updater.shared.card)
            default: GeneralPage()
            }
        }
    }
    static func show(_ page: String? = nil) { window.show(page) }
}

private struct GeneralPage: View {
    @Bindable private var prefs = Prefs.shared
    var body: some View {
        PartPage("General") {
            PartCard("Opening and Closing") {
                PartLogin(note: "The window stays closed until you click FastFont in the Dock. Active fonts stay on without FastFont too, but folders that activate new fonts by themselves need it.")
                PartPicker("Start With", selection: $prefs.startsWith) {
                    Text("Where You Left Off").tag("last")
                    Divider()
                    ForEach(["all", "active", "favorites", "recent", "google", "finder", "compare"], id: \.self) { Text(SidebarParts.title($0)).tag($0) }
                }
                .partSpot("start")
                Toggle(isOn: $prefs.quitsWithWindow) { Text("Quit When the Window Is Closed"); Text("Your active fonts stay on either way.") }.partSpot("quits")
            }
            PartWelcomeAgain { Screens.shared.show(.welcome) }
        }
    }
}

private struct LookPage: View {
    @Bindable private var prefs = Prefs.shared
    var body: some View {
        PartPage("Appearance") {
            PartCard("Window") {
                PartPicker("Look", segmented: true, selection: $prefs.look) { Text("System").tag(Prefs.Look.system); Text("Light look").tag(Prefs.Look.light); Text("Dark look").tag(Prefs.Look.dark) }.partSpot("look")
                Toggle(isOn: $prefs.showsInspector) { Text("Inspector"); Text("Shows more about the selected font at the right edge, if there is room.") }.partSpot("inspector")
            }
            PartCard("Previews") {
                PartSlider("Preview Size", value: $prefs.size, in: Prefs.sizes, step: 1) { "\(Int($0)) pt" }.partSpot("size")
                PartPicker("Show Fonts As", segmented: true, selection: Binding { prefs.byFamily } set: { prefs.byFamily = $0; Browser.shared.refresh(keepsPlace: false) }) { Text("Families").tag(true); Text("Styles").tag(false) }.partSpot("group")
                PartPicker("Arrange As", segmented: true, selection: $prefs.mode) { Text("Grid").tag(Prefs.Mode.grid); Text("List").tag(Prefs.Mode.list) }.partSpot("mode")
                PartPicker("Sample Text", selection: $prefs.text) {
                    ForEach(prefs.texts) { Text($0.name).tag($0.text) }
                    if !prefs.texts.contains(where: { $0.text == prefs.text }) { Text(verbatim: "“\(prefs.text.prefix(30))”").tag(prefs.text) }
                }
                .partSpot("text")
            }
        }
    }
}

/// What the sidebar shows. Its own right-click takes entries out as well.
private struct SidebarPage: View {
    private var parts: SidebarParts { .shared }
    var body: some View {
        PartPage("Sidebar") {
            PartCard("Pages", note: "Duplicates and Problems only show up when there are any. Whatever you take out of the sidebar is still there, you just don’t see it.") {
                row("active"); row("favorites"); row("recent"); row("duplicates"); row("issues"); row("google"); row("finder"); row("compare")
            }
            PartCard("Your Own") { row("collections"); row("filters"); row("folders") }
            if !parts.hidden.isEmpty { PartAction("Everything Back in the Sidebar", "Show All") { for e in parts.hidden { parts.hide(e, false) } } }
        }
    }
    private func row(_ entry: String) -> some View {
        Toggle(isOn: Binding { parts.shows(entry) } set: { parts.hide(entry, !$0) }) { Text(SidebarParts.title(entry)) }.partSpot("sidebar." + entry)
    }
}

private struct FontsPage: View {
    @Bindable private var prefs = Prefs.shared
    var body: some View {
        PartPage("Fonts") {
            PartCard("Using Them") {
                PartPicker("Double-Click on a Font", selection: $prefs.doubleClick) { Text("Shows Its Details").tag(Prefs.DoubleClick.details); Text("Activates or Deactivates It").tag(Prefs.DoubleClick.activate); Text("Adds It to Compare").tag(Prefs.DoubleClick.compare) }.partSpot("double")
            }
            PartCard("Adding Fonts", note: "FastFont suggests this whenever you add fonts, and you can change it there each time.") {
                Toggle(isOn: $prefs.tidyFonts) { Text("Clean Up Names"); Text("Every family gets a folder of its own, and the files get readable names.") }.partSpot("tidy")
                PartPicker("If There Are Several Versions", selection: $prefs.fontVersion) { ForEach(FontImport.Version.allCases, id: \.self) { Text(AddFontsSheet.name($0)).tag($0) } }.partSpot("version")
            }
            PartCard("Activating", note: "Many active fonts can make the font menus of other apps slow.") {
                PartPicker("Ask Before Activating Many", selection: $prefs.warnAbove) {
                    ForEach(Set([25, 50, 100, 250, 500, 1000, prefs.warnAbove]).sorted(), id: \.self) { Text("More than \($0)").tag($0) }
                }
                .partSpot("warn")
            }
        }
    }
}

struct GooglePage: View {
    @Bindable private var prefs = Prefs.shared
    private var google: GoogleFonts { .shared }
    private var keyNote: LocalizedStringResource {
        if google.problem == nil, !google.families.isEmpty { return "The public list works, so this key isn’t used right now. You can delete it." }
        return "Only for when the public list can’t be loaded. The key is free, you need a Google account for it."
    }
    /// Nobody needs a key as long as Google's public list works, so there is no question about one.
    static var showsKey: Bool { !Prefs.shared.googleKey.isEmpty || GoogleFonts.shared.problem != nil }
    var body: some View {
        PartPage("Google Fonts") {
            PartCard("Downloads") {
                PartPicker(String(localized: "Files"), note: prefs.variableFiles ? String(localized: "One file with all weights, where Google has one.") : String(localized: "A file of its own for each weight. For apps that don’t know variable fonts."), segmented: true, selection: $prefs.variableFiles) { Text("Variable").tag(true); Text("One per Style").tag(false) }.partSpot("files")
                PartLink("Manage Downloads", page: "storage/google")
            }
            PartCard("Catalog", note: google.problem == nil ? "This works right away, without an account or a key. FastFont loads the public list of Google Fonts once a day." : nil) {
                LabeledContent {
                    if google.isLoading { PartStatus("Loading…", .busy) } else { if google.problem != nil { PartStatus("Can’t be reached", .problem) }; Button("Refresh") { Task { await google.refresh(); Browser.shared.refresh() } } }
                } label: { Text(google.families.isEmpty ? "Not loaded yet" : "\(google.families.count) families"); if let day = google.fetched { Text("Last loaded: \(PartDate.recent(day))") } }.partSpot("catalog")
            }
            if Self.showsKey {
                PartCard("Your Own Key", note: keyNote) {
                    LabeledContent {
                        SecureField("API key", text: $prefs.googleKey, prompt: Text("Paste it here")).textFieldStyle(.roundedBorder).multilineTextAlignment(.leading).labelsHidden().frame(width: 200)
                        if !prefs.googleKey.isEmpty { Button("Delete") { prefs.googleKey = "" } }
                    } label: { Text("API Key") }.partSpot("key")
                    if prefs.googleKey.isEmpty {
                        LabeledContent {
                            Button("Open Google’s Page") { NSWorkspace.shared.open(URL(string: "https://developers.google.com/fonts/docs/developer_api#APIKey")!) }
                        } label: { Text("How to get one"); Text("1. Open the page and click Get a Key.\n2. Choose a project or make a new one.\n3. Copy the key, paste it above and press Refresh.") }
                    }
                }
            }
        }
    }
}

private struct FoldersPage: View {
    private var prefs: Prefs { .shared }
    var body: some View {
        PartPage("Folders") {
            PartCard("Active Fonts", note: "FastFont puts copies of your active fonts here, and macOS picks them up. They stay active when FastFont is closed. Your own files are never changed.") {
                row("Active Fonts", prefs.activationFolder, Place.activation) { url in Task { await Library.shared.moveActivation(to: url) } }.partSpot("activation")
            }
            let others = MoveIn.App.allCases.filter(MoveIn.isThere)
            if !others.isEmpty {
                PartCard("Coming from Another App", note: "The other app keeps everything it has.") {
                    ForEach(others, id: \.self) { app in
                        LabeledContent { Button("Import…") { MoveIn.start(app) } } label: { Text(verbatim: app.name); Text(app == .fontBase ? "Folder, collections, active fonts and settings" : "Collections") }.partSpot("import." + app.rawValue)
                    }
                }
            }
            PartCard("Downloads", note: "Families you have already downloaded stay in the old folder. FastFont goes on showing it under Folders.") {
                row("Google Fonts", prefs.providerFolder, Place.providers) { prefs.providerFolder = $0; GoogleFonts.shared.libraryChanged(); Browser.shared.refresh() }.partSpot("provider")
                row("Copied Files", prefs.downloadsFolder, Place.downloads) { prefs.downloadsFolder = $0 }.partSpot("downloads")
            }
        }
    }
    private func row(_ title: LocalizedStringKey, _ url: URL, _ usual: URL, _ change: @escaping (URL) -> Void) -> some View {
        LabeledContent {
            if url.standardizedFileURL.path != usual.standardizedFileURL.path { Button("Reset") { change(usual) } }
            Button("Show") { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Change…") {
                let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.directoryURL = url; panel.prompt = String(localized: "Choose")
                if panel.runModal() == .OK, let new = panel.url { change(new) }
            }
        } label: { Text(title); Text(verbatim: (url.path as NSString).abbreviatingWithTildeInPath) }
    }
}

/// Everything the search in the settings can lead to. A new setting needs a line here and `.partSpot` with the same name on its row.
@MainActor
enum Entries {
    static var all: [PartEntry] {
        [PartEntry("General", page: "general", also: "basics, Allgemein"),
         PartEntry(.ready(partSay("Open at Login", "Beim Anmelden öffnen")), page: "general", section: "Opening and Closing", also: "autostart, startup, launch, login item, Autostart, Start, hochfahren, Open at Login, Anmelden", spot: "login"),
         PartEntry("Start With", page: "general", section: "Opening and Closing", also: "first page, last page, launch, Startseite, zuletzt", spot: "start"),
         PartEntry("Quit When the Window Is Closed", page: "general", section: "Opening and Closing", also: "close, keep running, Dock, schliessen, beenden, weiterlaufen", spot: "quits"),
         PartEntry("Appearance", page: "look", also: "theme, design, Aussehen"),
         PartEntry("Look", page: "look", section: "Window", also: "dark mode, light, theme, Dunkelmodus, hell, Erscheinungsbild", spot: "look"),
         PartEntry("Inspector", page: "look", section: "Window", also: "details, right side, panel, Seitenleiste rechts, Informationen", spot: "inspector"),
         PartEntry("Preview Size", page: "look", section: "Previews", also: "font size, bigger, Schriftgrösse, grösser, Vorschau", spot: "size"),
         PartEntry("Show Fonts As", page: "look", section: "Previews", also: "group, families, styles, faces, Familien, Schnitte", spot: "group"),
         PartEntry("Arrange As", page: "look", section: "Previews", also: "grid, list, view, Raster, Liste, Ansicht", spot: "mode"),
         PartEntry("Sample Text", page: "look", section: "Previews", also: "specimen, sentence, pangram, Mustertext, Satz, Alphabet", spot: "text"),
         PartEntry("Sidebar", page: "sidebar", also: "hide, show, remove, entries, ausblenden, einblenden, Einträge, entfernen"),
         PartEntry("Fonts", page: "fonts", also: "Schriften"),
         PartEntry("Double-Click on a Font", page: "fonts", section: "Using Them", also: "open, details, mouse, Maus, öffnen", spot: "double"),
         PartEntry("Clean Up Names", page: "fonts", section: "Adding Fonts", also: "rename, tidy, import, download, umbenennen, importieren, Ordner", spot: "tidy"),
         PartEntry("If There Are Several Versions", page: "fonts", section: "Adding Fonts", also: "OTF, TTF, variable, format, Format, variabel", spot: "version"),
         PartEntry("Ask Before Activating Many", page: "fonts", section: "Activating", also: "warning, limit, confirmation, Warnung, Grenze, Nachfrage", spot: "warn"),
         PartEntry(.ready(partSay("Show Welcome Again", "Willkommen nochmals zeigen")), page: "general", also: "introduction, first start, tutorial, setup, Einführung, erster Start, Show Welcome Again, Willkommen", spot: "welcome"),
         PartEntry(.ready("Google Fonts"), page: "google", also: "web fonts, provider, Schriften laden"),
         PartEntry("Files", page: "google", section: "Downloads", also: "variable, static, weights, statisch, variabel", spot: "files"),
         PartEntry("Catalog", page: "google", section: "Catalog", also: "refresh, reload, list, API key, account, aktualisieren, Liste, Schlüssel, Konto", spot: "catalog"),
         PartEntry("Folders", page: "folders", also: "location, path, Speicherort, Pfad"),
         PartEntry("Active Fonts", page: "folders", section: "Active Fonts", also: "activation folder, Library, aktive Schriften", spot: "activation"),
         PartEntry("Google Fonts Folder", page: "folders", section: "Downloads", also: "provider folder, Ordner", spot: "provider"),
         PartEntry("Copied Files", page: "folders", section: "Downloads", also: "download copy, export, Kopien, Downloads", spot: "downloads"),
         PartEntry("Coming from Another App", page: "folders", also: "FontBase, Font Book, import, migrate, switch, Schriftsammlung, importieren, umziehen, übernehmen", spot: "import.fontBase"),
         PartEntry("Storage", page: "storage", also: "disk space, size, how much space, room, free space, Speicherplatz, Grösse, Platz, belegt, frei"),
         PartEntry("Manage Downloads", page: "storage", section: "Google Fonts", also: "delete downloads, remove families, löschen, entfernen", spot: "manage"),
         PartEntry("Unused Downloads", page: "storage", section: "Google Fonts", also: "clear, clean, delete, trash, disk space, löschen, aufräumen, Papierkorb, Speicherplatz", spot: "unused"),
         PartEntry("Previews", page: "storage", section: "Google Fonts", also: "cache, clear cache, temporary files, Zwischenspeicher, Cache leeren", spot: "previews"),
         PartEntry("Copies of Active Fonts", page: "storage", section: "Active Fonts", also: "activation folder, size, Kopien, aktive Schriften", spot: "copies")] + sidebar + duplicates + about
    }
    private static var sidebar: [PartEntry] { ["active", "favorites", "recent", "duplicates", "issues", "google", "finder", "compare", "collections", "filters", "folders"].map { PartEntry(SidebarParts.title($0), page: "sidebar", section: "Sidebar", also: "sidebar, hide, show, Seitenleiste, ausblenden", spot: "sidebar." + $0) } }
    private static var duplicates: [PartEntry] {
        Library.shared.fonts.duplicateCount == 0 || Library.shared.document.sources.allSatisfy(Library.shared.isGoogle) ? [] : [PartEntry("Duplicates", page: "storage", section: "Your Folders", also: "same fonts, twice, clean up, merge, doppelt, mehrfach, aufräumen, zusammenführen", spot: "duplicates")]
    }
    /// The titles are the library's own words.
    private static var about: [PartEntry] {
        func entry(_ english: String, _ german: String, page: String = "about", _ also: String, spot: String? = nil) -> PartEntry { PartEntry(.ready(partSay(english, german)), page: page, also: "\(also), \(english), \(german)", spot: spot) }
        let updates = Updater.shared.isThere ? [entry("Updates", "Updates", "new version, check now, neue Version, aktualisieren", spot: "updates"), entry("Check Automatically", "Automatisch suchen", "updates, notices, Hinweise", spot: "updates.automatic")] : []
        let key = GooglePage.showsKey ? [PartEntry("API Key", page: "google", section: "Your Own Key", also: "token, access, Schlüssel, Zugang", spot: "key")] : []
        return key + updates + [entry("About", "Über", "version, info, Information"), entry("Quit FastFont", "FastFont beenden", "exit, close, stop, schliessen", spot: "quit"),
                entry("Privacy", "Datenschutz", page: "about/privacy", "data, tracking, Daten"), entry("Help and Feedback", "Hilfe und Feedback", "support, bug, contact, Fehler, Kontakt", spot: "support"),
                entry("What’s New", "Was ist neu", "release notes, changelog, Neuigkeiten, Versionen", spot: "news")]
    }
}
