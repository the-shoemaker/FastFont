# How FastFont is built

As of 1.1.0.

## Overview

Two targets and a set of checks. The only thing from outside Apple is Sparkle, for the updates.

- **`FastFontCore`** knows fonts, the library and Google Fonts, and has no windows. It compiles in Swift 6 mode.
- **`FastFontApp`** is the app: AppKit where a Mac app needs it (window, toolbar, menus, grid, list, drag and drop), SwiftUI for the rest.
- **`FastFontCoreChecks`** checks the core.

## The library on disk

In `~/Library/Application Support/FastFont`:

| File | What is in it |
| --- | --- |
| `library-3.json` | what the user made: folders, collections, saved filters, favorites, what is switched on. Small, saved after every change, with one good copy kept as a backup. |
| `faces-3.bin` | what the scans found. Can be made again at any time. |
| `library.json` | the big file of builds up to 48. Read once and then never touched, as a way back. |

`faces-3.bin` holds every text once and then a short record for each style, in the order the app shows them. It is mapped, not loaded, so licences and descriptions take no memory until somebody opens them.

Previews of Google's fonts are kept in `~/Library/Caches/ch.fastfont.FastFont`. Previews of local fonts are only kept in memory, because drawing one again is faster than reading a picture.

Duplicates that were cleaned up lie in `Put Away`, one folder for each time, with a log that says where every file was.

## Fonts, families, places

- **`FontFace`** is one style in one file and never changes. Whether it is on or a favorite is kept in the library, not in the face. So a click changes a small set instead of copying 22,000 records.
- **`FontLibrary`** has all faces with every way of finding them: by id, family, folder, file. It is built once in the background after a scan and then only read, from any thread.
- **`FontQuery`** takes everything a list depends on (place, words, filters, order) and runs in the background. A newer one replaces an older one that is still running.
- Families are shown with one entry. The same style in several files is one style with several copies, and the copy that is switched on is the one shown.

## Scanning

Files that have the same size and date as last time aren't opened again. A file that moved or got a new name keeps its collections, favorites and state, because old and new are matched. A folder that can't be reached, or is empty all of a sudden, keeps its fonts: a disk that isn't there must not cost anybody their collections.

`SourceMonitor` watches the folders with FSEvents, on their real paths, because macOS reports nothing for a path through a link. A folder on a disk that has just been connected is scanned again.

## Switching fonts on

1. Who wants a font on is kept as a claim: the user, a collection, a folder, a saved filter. A font is on as long as one claim is left, so switching off a collection never takes away what was switched on elsewhere.
2. `ActivationService` copies the file into `~/Library/Fonts/FastFont` under a name of its own, writes it into a list there, and registers the copy with macOS. That keeps it on without FastFont running.
3. Switching off unregisters and removes the copy. Only files from the list are ever touched. The user's files are only read.

The window shows the new state at once, and macOS follows. If a file fails, the others go on, and a message names the first one that failed.

A font file with several fonts in it can only be switched on as a whole.

## Cleaning up duplicates

`FontMerge` in the core finds fonts that lie in several places. Files count as the same if every byte is. Otherwise a font with the same PostScript name is another version or format. Folders are paired where their paths part, so two folders with the same thousand fonts are one question.

Nothing is deleted. The copies move into `Put Away`, each under the path it had, so that even a file the log doesn't know (the Mac went off in the middle) finds its way back. Two paths to one file, through a linked folder for example, are never copies. What the library knows about a copy (favorite, collections, switched on) goes over to the one that stays, and so do license files and descriptions that only another copy had. `restore` puts everything back where it was. The system's folder, locked folders and the one for Google downloads always keep theirs.

## Previews

`FontRenderer` draws on all cores, the newest request first, because that is what is on screen. A preview is a shape without a colour, so light, dark and selected use the same one. Colour fonts keep their own colours. Cells never wait for a preview: it appears when it is ready.

## Google Fonts

- The catalog is Google's public list, without an account. It is kept and refreshed at most once a day. An API key in the settings is only a way out, should that list ever stop working.
- Previews are tiny fonts with only the letters needed, a few kilobytes each, and several families go into one request.
- A download brings all files of a family and its licence, or nothing at all. Switching on a Google font downloads it first.
- Downloaded families are an ordinary folder of the library, so filters, collections and duplicates work for them.
- The requests say nothing about the user or the Mac.
- **Trying out:** a double-click brings the whole family into the cache folder (`Trials.swift`), not into the library. It goes away half an hour after it was last needed, and always when FastFont opens or quits. Downloading it, switching it on, or putting it into Favorites or a collection moves the same files into the library, so nothing is loaded twice. Compare only borrows families in the same way.

## Finding fonts in pictures

[FINDER.md](FINDER.md) explains it. `FontSpotter` in the core does the work, `FontFinder` in the app holds what is on the page. No service is asked, except Google Fonts for a few letters of the families that might fit.

## State in the app

One object for each concern, all on the main actor and `@Observable`: `Library` (the library and every change to it), `Browser` (what is shown and selected), `GoogleFonts`, `Prefs`. Views read from them, and no work happens in views.

Every change to the library goes through `Library.edit`, which makes it one undo step and saves it.

## Settings and About

They come from AppParts, shared by all the apps (`Sources/FastFontApp/Parts`). `SettingsPages.swift` and `About.swift` only say what is in them. Never change the copy in this project, see `AGENTS.md`.

## Updates and welcome

`Updater.swift` is Sparkle with the feed of the GitHub releases, `Screens.swift` fills the welcome from AppParts. The updater starts first, because the welcome asks whether it may look for new versions by itself. With a test folder there is no updater, unless `FASTFONT_UPDATES=1` is set.

## Texts

English in the code is the key, German is in `Resources/de.lproj`. `scripts/strings.py` compares both with what the compiler really found. `scripts/check.sh` runs it.

## Checks

`scripts/check.sh` runs all of them. `DevTools.swift` holds the checks inside the app. It is only compiled with `FASTFONT_DEV=1`, and it refuses to run without a test folder of its own (`FASTFONT_TEST`), so the real library is never in play.
