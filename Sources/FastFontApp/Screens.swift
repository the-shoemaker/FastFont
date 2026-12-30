import AppKit
import SwiftUI

/// What the shared screens (`Parts/AppScreens.swift`) say about FastFont, and when they may appear.
@MainActor
enum Screens {
    static let shared = AppScreens(about: .init(
        id: "fastfont", name: "FastFont", icon: About.app.icon,
        line: String(localized: "All your fonts in one place, and only the ones you need switched on."),
        points: [
            .init("folder", String(localized: "Your Folders Stay as They Are"), String(localized: "Add a folder with fonts. FastFont only reads it and never changes your files.")),
            .init("switch.2", String(localized: "On for Every App"), String(localized: "Switch on a font, a family or a whole folder. It stays on when FastFont is closed.")),
            .init("globe", String(localized: "Google Fonts Included"), String(localized: "Double-click a family to try it. It’s only kept if you want to use it.")),
        ],
        update: { Updater.shared.look() },
        mayShow: { NSApp.modalWindow == nil && !NSApp.windows.contains { $0.isVisible && ($0.styleMask.contains(.fullScreen) || $0.attachedSheet != nil) } },
        // One switch for both: without automatic checks nothing is looked up either.
        mayFetch: { Updater.shared.checks },
        automaticUpdates: automaticUpdates
    ), defaults: Place.defaults)

    /// The welcome asks new people about it. Nil without a feed, then there is no question.
    private static var automaticUpdates: (isOn: @MainActor () -> Bool, set: @MainActor (Bool) -> Void)? {
        guard Updater.shared.isThere else { return nil }
        return (isOn: { Updater.shared.checks }, set: { Updater.shared.set(checks: $0) })
    }

    /// Whether FastFont was here before. Has to be asked before the library is opened, because that writes its file.
    static var usedBefore: Bool { FileManager.default.fileExists(atPath: Place.data.appendingPathComponent("library.json").path) }
}
