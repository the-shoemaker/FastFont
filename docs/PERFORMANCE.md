# Measurements

28 December 2026, version 0.2.0, release build, with a library of 22,752 styles in 4,713 families, 224 active files. Build 48 is the version before the rebuild.

**The Mac was busy with other builds the whole time** (load between 35 and 125), so these numbers are on the slow side. They are single runs, not averages.

| | 0.2.0 | Build 48 |
| --- | ---: | ---: |
| Fonts on screen after opening | 0.7 to 1.1 s | about 1.8 s |
| First start, which takes over the old library | 1.7 to 3.0 s | |
| Longest time the window didn't react while opening | not measured by itself | 0.65 s |
| Complete new scan of all folders, in the background | 8 to 95 s, depending on the load | 18 s |
| Looking for changes when nothing changed | under 1 s | |
| Memory with the window open | 120 MB | 136 MB |
| Memory after scrolling, searching and a lot of Google Fonts | 125 to 220 MB | |
| CPU when nothing happens | about 0.1 % of one core | |
| Memory after the very first start | 240 to 280 MB, until the app is opened again | |

| Working with it | Takes | Longest wait of the window |
| --- | ---: | ---: |
| Search, four letters typed | 59 to 113 ms | 14 to 26 ms |
| Switching to Active | 72 to 87 ms | 54 to 62 ms |
| Scrolling through 600 steps | | 17 to 49 ms |
| Dragging the size slider | | 37 to 108 ms |
| Switching on a Google family, download included | 210 to 730 ms | |

The numbers for build 48 come from older notes. They were not measured again under the same load.

## Finding fonts and filtering by licence

31 December 2026, with 22,764 styles, on a Mac that was just as busy (load 130 to 270).

| | |
| --- | ---: |
| Finding a font in a picture, reading the text included | 0.2 to 2.5 s |
| Getting to know the library, once | 24 s on a Mac busy with other work. What is known by then can already be searched, and nothing is lost when the app quits |
| The same from its cache, at every later start | 1.4 s |
| Longest wait of the window meanwhile | 73 ms |
| Memory before and with the finder | 200 and 237 MB, up to 380 MB while it learns |
| Licence filter, the first time and then | 470 ms and about 80 ms |

The files of the finder add about 11 MB to the app. How often it is right: [FINDER.md](FINDER.md).

## Measure again

```sh
FASTFONT_DEV=1 FASTFONT_INSTALL_DIR=/tmp/ff scripts/build.sh
mkdir -p /tmp/ff-test/Data && cp ~/Library/Application\ Support/FastFont/library.json /tmp/ff-test/Data/
FASTFONT_TEST=/tmp/ff-test FASTFONT_SPEED=1 /tmp/ff/FastFont.app/Contents/MacOS/FastFont
```

The first run takes over the old library, the second one is an ordinary start. `scripts/check.sh` also prints how long opening took. The test window sits behind the desktop picture, so it doesn't get in the way.

The first opening after build 48 also removes its old preview cache, over 10,000 files. That took about four minutes in the background and only happens once.

"Longest wait" is the longest gap between two turns of the main run loop. It isn't the same as a frame time from Instruments.

## What makes it fast

- The list of fonts is mapped from one compact file in the order it is shown. Nothing is sorted or decoded at the start.
- Fonts never change in memory. Switching one on changes a set, not 22,752 records.
- Files with the same size and date aren't opened again.
- Previews are drawn on all cores, what is on screen first, and without a cache on disk.
- Google previews are tiny fonts with only the letters needed, several in one request.

## Not measured

Frame times in Instruments, a library with 100,000 fonts, a folder on a network drive, and a quiet Mac.
