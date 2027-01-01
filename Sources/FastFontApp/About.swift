import AppKit
import SwiftUI

/// What About says about FastFont. The page itself comes from Parts.
@MainActor
enum About {
    static let app = PartApp(
        name: "FastFont",
        // From the file: the running app's own icon image is only sharp at small sizes.
        icon: Image(nsImage: Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage),
        glow: [Color(red: 0.98, green: 0.42, blue: 0.16), Color(red: 1.0, green: 0.68, blue: 0.36)],
        privacy: [
            .init("On your Mac", "FastFont has no accounts, no analytics and no tracking. Your library, collections and settings stay on this Mac."),
            .init("Your font files", "FastFont reads the folders you add and never changes the fonts in them. Only when you clean up duplicates does it move the copies you don’t want, and you can bring those back. For fonts you activate it makes copies in a folder of its own. Fonts you add are copied into the folder you choose, and your originals stay where they are."),
            .init("Google Fonts", "FastFont connects to Google Fonts once a day for the catalog, for the previews you look at there, and for the families you open, compare or download. Google receives your IP address and which family it is about, like with any website. The sample text goes along with a preview, so that only the letters you need are loaded."),
            .init("Finding fonts in pictures", "FastFont reads your pictures and compares the letters right on this Mac, and doesn’t keep them. To compare more closely, it loads fonts that might fit from Google Fonts, with only the letters from the picture. Google sees which letters and fonts these are, but never your picture."),
            .init("Importing from FontBase", "When you ask for it, FastFont reads FontBase’s folder, collections, active fonts and settings on this Mac. None of it leaves your Mac."),
            .init("Updates", "If you allow it, FastFont asks GitHub once a day whether there’s a new version. You can turn that on and off on the About page."),
            .init("Notices", "Once a day at most, when you open FastFont, it looks for notices about important updates and new features on nsbmedia.ch. The server receives your IP address and the name of the file, nothing else about you or your Mac. This stops too when you turn off Check Automatically."),
        ],
        policy: URL(string: "https://nsbmedia.ch/datenschutz/fastfont"),
        credits: [
            .init("Google Fonts", "The catalog and the fonts you load from it. Every family shows its license under Details.", terms: "Mostly the SIL Open Font License", url: URL(string: "https://fonts.google.com")),
            .init("WhatFontIs-Bench", "Pictures of text that taught FastFont how letters change in photos, and what the letters of 2,400 fonts from other shops look like. The app doesn’t contain the pictures.", terms: "Creative Commons Attribution 4.0", url: URL(string: "https://github.com/whatfontis/WhatFontIs-Bench")),
            .init("Sparkle", "Finds and installs updates.", terms: "MIT License, with parts under BSD style licenses", url: URL(string: "https://sparkle-project.org"), licence: licence("Sparkle")),
            .init("FastFont", "The source code of this app is open.", terms: "MIT License", url: source, licence: licence("FastFont")),
        ],
        releases: Releases.all,
        support: URL(string: "https://github.com/the-shoemaker/FastFont/issues"), website: URL(string: "https://nsbmedia.ch/apps/fastfont"), source: source)

    private static let source = URL(string: "https://github.com/the-shoemaker/FastFont")
    private static func licence(_ name: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: "Licences").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

/// Newest first. The build takes the version from the first line.
enum Releases {
    static let all: [PartApp.Release] = [
        .init("1.3.0", day: "2027-01-01 04:26", headline: String(localized: "Clean up duplicates without losing anything."),
              new: [String(localized: "Clean Up Duplicates lists the folders that have the same fonts. Tick where you want to keep them, and the other copies are put away."),
                    String(localized: "Licenses, details, favorites and collections of those copies go over to the ones that stay. You can bring everything back until you delete it for good."),
                    String(localized: "Right-click an entry in the sidebar to remove it. The settings have a page where you choose what the sidebar shows."),
                    String(localized: "FastFont can open when you log in, start where you left off, or stay open when you close its window.")],
              better: [String(localized: "A double-click shows the details in Compare and in Find a Font too. In the settings you can choose that it activates the font or adds it to Compare."),
                    String(localized: "The settings are sorted anew, with pages for appearance, the sidebar and fonts."),
                    String(localized: "Normal stands out at the top of the colors.")],
              fixed: [String(localized: "Find a Font sometimes left out your own fonts if you gave it a picture right after opening it.")]),
        .init("1.2.0", day: "2026-12-31 19:30", headline: String(localized: "Show FastFont a picture, and it tells you which font it is."),
              new: [String(localized: "Find a Font looks for the font in a photo, a screenshot or a file. Drop it in, paste it, take part of the screen, or use the camera of your Mac or iPhone."),
                    String(localized: "It looks in your library, in all of Google Fonts and among 2,400 fonts from other shops. That happens on your Mac, without an account."),
                    String(localized: "You can filter by license, for example to see only fonts with an open one, or those without any."),
                    String(localized: "The window with the details can take on colors. Try a font light on dark, or in the colors of your project."),
                    String(localized: "Coming from FontBase? One button brings its folder, collections and active fonts over. Collections from Font Book work too.")],
              better: [String(localized: "Sample text changes in every preview while you type."),
                    String(localized: "In Compare, a new font glides in and the page scrolls to it. The list ticks the ones you’ve already added.")],
              fixed: [String(localized: "The filter window opens right at its button again.")]),
        .init("1.1.0", day: "2026-12-30 16:59", headline: String(localized: "You can now see what takes up space, and make room."),
              new: [String(localized: "Storage in the settings shows how much space your font folders, the downloads from Google Fonts and the copies of your active fonts take."),
                    String(localized: "Every download from Google is listed there with its size, and whether you use it. Remove one, or all unused ones at once."),
                    String(localized: "Open one of your folders there to see which folders inside are the largest.")],
              better: [String(localized: "Removed downloads from Google are deleted right away and no longer go to the Trash. You can get them again at any time."),
                    String(localized: "The sidebar fades out softly at the top and bottom when you scroll.")]),
        .init("1.0.0", day: "2026-12-30 13:45", headline: String(localized: "New fonts now find their own way into your folders."),
              new: [String(localized: "Drag fonts, folders or a ZIP from your downloads into FastFont. It unpacks them, gives the files clean names and puts them into the folder you choose, together with their license."),
                    String(localized: "Drop them on a folder in the sidebar and they go right in. Anywhere else, a window shows what was found and asks where to put it."),
                    String(localized: "Add Fonts in the File menu or the toolbar opens several files, folders and archives at once. One undo takes everything back out.")],
              better: [String(localized: "Google Fonts no longer looks as if it needs a key. The field only shows up if the public list can’t be loaded, with a short guide."),
                    String(localized: "The grid fades out behind the row with sample text and filters.")],
              fixed: [String(localized: "The window with the details stays in front when you click the info button on a card.")]),
        .init("0.3.0", day: "2026-12-30 11:56", headline: String(localized: "The first public version. Tell me what’s missing or doesn’t work."),
              new: [String(localized: "Add your font folders and switch fonts on for every app, one by one or a whole folder at once. They stay on when FastFont is closed."),
                    String(localized: "Google Fonts is built in and needs no account. Double-click a family to try all of it. It’s only kept if you download it, switch it on or put it somewhere."),
                    String(localized: "Collections, favorites and smart filters that keep themselves up to date."),
                    String(localized: "Compare fonts below each other with the same text, and play with the axes of variable fonts."),
                    String(localized: "Finds duplicates and damaged files."),
                    String(localized: "Undo for everything you change, from activating to deleting a collection.")]),
    ]
}
