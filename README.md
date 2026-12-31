<p align="center">
  <img src="docs/banner.jpg" alt="FastFont, a free font manager for the Mac">
</p>

<h1 align="center">FastFont</h1>

<p align="center">
  <b>A font manager for the Mac.</b><br>
  Add your font folders, find a font in a moment, and switch it on for every app. Free and open source.
</p>

<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/github/v/release/the-shoemaker/FastFont?label=version" alt="Latest version"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-native-lightgrey" alt="Apple silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

<p align="center">
  <a href="../../releases/latest/download/FastFont.zip"><b>Download</b></a> ·
  <a href="#install">Install</a> ·
  <a href="#what-you-can-do-with-it">Features</a> ·
  <a href="#build-from-source">Build</a> ·
  <a href="https://nsbmedia.ch/apps/fastfont">Website</a> ·
  <a href="../../issues">Feedback</a>
</p>

FastFont is still young. If something is missing, odd or broken, [open an issue](../../issues). That helps a lot right now.

## Install

**Download** [FastFont.zip](../../releases/latest/download/FastFont.zip), unzip it and move FastFont to Applications. Every release is signed and notarized by Apple.

**Or with Homebrew**

```sh
brew tap the-shoemaker/tap
brew trust --cask the-shoemaker/tap/fastfont
brew install --cask the-shoemaker/tap/fastfont
```

The second line is for current versions of Homebrew, which ask before they use a tap that isn't their own.

FastFont needs macOS 26 or later and a Mac with Apple silicon. If you allow it in the welcome, it looks for new versions by itself.

## What you can do with it

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/dark.png">
  <img src="docs/screenshots/main.png" alt="All fonts as a grid, with folders and collections on the left and the chosen family on the right">
</picture>

### Switch fonts on only when you need them

Every font, family, collection and folder has a switch. Turn it on and the font is there in every app. It stays on after FastFont is closed, and nothing keeps running in the background.

Switching fonts on or off never changes your files. FastFont reads the folders you add and puts copies of the active fonts into a folder of its own. If a font is on because of two collections, it stays on until you've switched off both.

### Drag new fonts in

<img src="docs/screenshots/add.png" width="560" alt="A window that shows the three families in a downloaded ZIP and asks where they should go">

Drag a ZIP, a folder or single files from your downloads onto a folder in the sidebar. FastFont unpacks them, gives the files clean names, makes a folder for each family and keeps the license with it. Drop them anywhere else, and a window shows what was found and asks where to put it.

If the same styles come as variable font, OTF and TTF, you only get one of them, and you choose which. What you already have is left out. Your originals stay where they are, and one undo takes everything back out.

### Google Fonts, without an account

<img src="docs/screenshots/google.png" alt="Google Fonts in the same grid as your own fonts">

The whole catalog sits next to your own fonts, with the same grid and the same switch. Double-click a family to get all its styles, glyphs and axes and try them out. If you don't keep it, it goes away again by itself. If you download it, switch it on, like it or put it into a collection, it stays.

### Find out which font that is

<img src="docs/screenshots/finder.png" alt="A picture of a sign on the left, and the matching font from Google Fonts on the right">

Drop in a photo or a screenshot, paste it, or use the camera of your Mac or iPhone. FastFont reads the text and compares the letters with your library, all of Google Fonts and 2,400 fonts from other shops. Rest the pointer on a result to lay it over the picture. All of this happens on your Mac, without an account.

It doesn't always get it right. In a test with 78 lines of text from real photos the right font came first 51 times and was among the first five 64 times. [How it works and how good it is](docs/FINDER.md).

### Compare

<img src="docs/screenshots/compare.png" alt="Five serif fonts below each other with the same sentence">

Put as many fonts as you like below each other, with your own text. Fonts from Google work here too, before you've decided for one.

### Look at a font closely

<p>
  <img src="docs/screenshots/try.png" width="49%" alt="Trying out a variable font with sliders for its axes">
  <img src="docs/screenshots/glyphs.png" width="49%" alt="All glyphs of a font">
</p>

Type with it, move the axes of a variable font, look through all its glyphs, see its OpenType features and read its license. The space bar shows any font large.

### Keep order in a big library

<img src="docs/screenshots/card.png" width="240" align="right" alt="A card with three sample fonts and the facts about a collection">

- **Collections** for projects and clients, **favorites**, and **smart filters** that fill themselves, for example all variable fonts.
- **Search** by name, style or folder. Typos are fine.
- **Filters** by format, style, language, license and more. Any of them can become a smart filter.
- **Duplicates** shows which styles you have in several places. **Clean Up** lists the folders that share fonts, you tick where to keep them, and the other copies are put away. Licenses and details that only one copy had are added to the ones that stay, and you can bring everything back.
- **Problems** shows which files are damaged or missing.
- **Storage** in the settings shows what takes up space: your folders, the downloads from Google and the copies of active fonts. Unused downloads are gone with one click.
- **Undo** works for everything, even for deleting a collection.
- Rest the pointer on something in the sidebar to see what's in it, how much is on and how big it is.

<br clear="right">

It was tested with a library of 22,000 styles. More about that under [measurements](docs/PERFORMANCE.md).

FastFont speaks English and German and follows the language of your Mac.

## Good to know

- It can't switch off the fonts that come with macOS. Nobody can.
- It reads TTF, OTF, TTC and OTC. Web fonts (WOFF) don't show up.
- Coming from FontBase? Under Settings, Folders, one button brings its folder, collections and active fonts over. FontBase keeps everything it has.
- It unpacks ZIP, RAR, 7z and tar. An archive with a password has to be opened in the Finder first.
- A TTC file with several fonts in it can only be switched on as a whole.
- Some apps only notice a new font after they're opened again.

## Privacy

No account, no analytics, no tracking. Your library stays on your Mac, and so do the pictures you look at. FastFont connects to:

- **Google Fonts**, once a day for the catalog, and for the previews and families you look at there. Google sees your IP address, which family it is about and the sample text of a preview. When you look for the font in a picture, it also loads fonts that might fit, with only the letters from the picture.
- **GitHub**, once a day to look for a new version, only if you allow it.
- **nsbmedia.ch**, once a day at most to look for notices about important updates, only if you allow the update check. The server sees your IP address and the name of the file.

You can switch the last two off together in Settings, under About. The [privacy policy](https://nsbmedia.ch/datenschutz/fastfont) has all of it in detail.

## Build from source

You need Xcode with the macOS 27 SDK.

```sh
scripts/build.sh            # build and install into /Applications
scripts/build.sh --run      # ... and open it
scripts/build.sh --clean    # remove the build cache
scripts/check.sh            # run all checks
```

Everything the build makes along the way lives in `~/Library/Caches/FastFont-build`, not in this folder. The checks work in a temporary folder and never touch your own library or your active fonts.

| Folder | What is in it |
| --- | --- |
| `Sources/FastFontCore` | reading fonts, the library file, search, activating, Google Fonts, drawing previews. No windows. |
| `Sources/FastFontApp` | the app |
| `Sources/FastFontApp/Parts` | settings, About and welcome, shared with my other apps |
| `Sources/FastFontCoreChecks` | the checks of the core |
| `Resources` | icon, `Info.plist`, German and English texts |
| `docs` | [how it is built](docs/TECHNICAL_ARCHITECTURE.md), [measurements](docs/PERFORMANCE.md), [design rules](docs/DESIGN_RULES.md) |

## License

[MIT](LICENSE). What others made is listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). The fonts in the pictures come from Google Fonts under the SIL Open Font License.
