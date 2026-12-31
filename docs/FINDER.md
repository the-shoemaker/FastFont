# How FastFont finds a font in a picture

Everything runs on the Mac, with a model of its own. No picture is sent anywhere, and nobody needs an account or a key.

## What happens

1. **Reading.** Apple's text recognition finds the lines of text (`TextReader`). The largest one is chosen, and you can click another or draw a frame.
2. **Cutting.** The line is straightened and its letters are separated from the background, in several ways, because photos differ (`Lettering`). A sign seen from the side is turned to the front: letters that lean or get smaller towards one end give away how it was photographed. If the pieces don't fit the text, for example because letters have an outline or a shadow, each colour of the picture is tried as the ink.
3. **Searching.** Every letter becomes a shape of 24 by 24 points and then 32 numbers in which fonts differ most and photos of the same font least (`LetterModel`). They are compared with the letters of every style in the library of all families at Google Fonts, and of 2,376 fonts from other shops (`FontMatcher`). Position and proportions of the letters count as well.
4. **Looking closer.** The most promising styles are drawn and compared with the picture directly (`FontSpotter`). For Google families that aren't on the Mac, only the few letters needed are loaded.

The result is a distance. Below 0.6 with at least three letters FastFont says "This is …", below 1.2 "Probably …". On signs and worn packages no font fits that closely. There FastFont also says "Probably …" when one family fits much better than all others. Everything else is only called similar.

Fonts from other shops (Adobe Fonts, Creative Fabrica, DaFont) can be named and linked to, but not shown, because the app only knows what their letters look like in pictures. It doesn't know all letters of all of them. For everything else the page opens a website such as WhatTheFont, with the cut-out text on the clipboard.

## How good it is

Measured on 31 December 2026 with [WhatFontIs-Bench 2.0](https://github.com/whatfontis/WhatFontIs-Bench) (CC BY 4.0). It has 1,200 test pictures, and 218 of them show a Google font. None of the test pictures were used for making the model.

| Pictures | Right one first | Among the first five |
| --- | ---: | ---: |
| 218 with a font from Google, compared with all Google Fonts | 88.5 % | 94.0 % |
| 982 with a font from another shop, compared with Google and the shops | 69.9 % | 75.2 % |
| All 1,200 | 72.8 % | 78.2 % |

A font with identical letters but another name counts as wrong. The letters of the shop fonts were learned from other pictures of the same collection, never from the test pictures. Most of the missing ones have letters in the text that weren't in any of those pictures.

For comparison, WhatFontIs publishes 82.2 % first and 88 % among five for its normal search on all 1,200, and 88.1 % and 94.3 % for its paid one. It picks from over a million fonts. FastFont knows about 1,960 Google families, 2,376 fonts from shops, and your library. **A font that is in none of them can't be named.**

How often it's sure and wrong: "This is …" was wrong for 1 to 1.4 in 100 pictures. For fonts it doesn't know at all, it says "This is …" for about 1 in 100 because another one looks the same, and "Probably …" for about 10 in 100.

### Real photos

The pictures above are made by a computer. So there is a second test with 83 lines of text from 72 photos on Wikimedia Commons, all in categories that name the typeface: street signs in Albertus, stations in Frutiger, easyJet planes, shop signs, packages and stickers. Many were taken from the side, some are worn or have an outline. FastFont had a library of about 20,000 styles for this. In 5 lines the font was neither in the library nor at Google.

| 83 lines from real photos | First | Among the first five |
| --- | ---: | ---: |
| Before the improvements | 34 | 40 |
| Now | 51 | 64 |

That is 65 % and 82 % of the 78 lines that could be found. The list is in `design/finder/photos`.

It has trouble with very small or blurred text, one or two letters, handwriting where letters run together, letters with thick painted sides, damaged letters, and scripts other than Latin.

## The files in the app

| File in `Resources/Finder` | What it is |
| --- | --- |
| `letters.model` | how a shape becomes 32 numbers, and roughly back again |
| `google.txt` | family and style of every entry |
| `google.letters.xz` | the numbers for every letter of these styles |
| `sold.txt` | names of the fonts from other shops: A is Adobe Fonts, C Creative Fabrica, D DaFont with the name of the page |
| `sold.letters.xz` | the numbers for their letters, as far as they were in the pictures |

They contain no fonts and no pictures.

## Making them again

This is only needed when many new families have come to Google Fonts. The scripts are in `design/finder`. They need Python with NumPy, an empty folder `$W` outside of the repo, and about 5 GB of space.

```sh
C=Sources/FastFontCore; T=design/finder
swiftc -O $T/letters/main.swift $C/{Lettering,FontShapes}.swift -o $W/letters
swiftc -O -wmo $T/evaluate/main.swift $C/{Lettering,FontShapes,FontMatcher}.swift -o $W/evaluate

# The pictures: labels.jsonl and quick1200.txt from the benchmark belong into $W/bench first.
mkdir -p $W/bench/img $W/gf; cp $T/*.py $W; cp $T/fetch.py $W/bench; (cd $W/bench && python3 fetch.py)
# The letters of every Google family
curl -o $W/gf.json https://fonts.google.com/metadata/fonts; (cd $W && python3 getgf.py)

$W/letters index $W/gf $W/gfidx            # shapes of all fonts
$W/letters feats $W/bench tune $W/tune     # letters from the pictures for learning
python3 $W/export.py $W tune all $W/all.model
$W/evaluate $W/bench $W/gf $W/all.model dump test $W/test_dump.jsonl
python3 $W/score.py $W                     # how good it is
python3 $W/pack.py $W Resources/Finder

# Fonts from other shops: all pictures of the benchmark that aren't from Google and aren't among the 1,200, in $W/bench/img2
mkdir -p $W/bench/zip $W/bench/img2; python3 $W/pull.py $W/bench      # about 6 GB
swiftc -O -wmo -enable-bare-slash-regex $T/known/main.swift $C/*.swift -o $W/known
$W/known $W/bench $W/bench/img2 $W/all.model $W/known2
python3 $W/sold.py $W/known2.idx $W/known2.txt $W/bench/fonts.json Resources/Finder/google.txt Resources/Finder
```

More tools: `learn` measures how long it takes to get to know the fonts of a library, and whether the numbers stay the same after a change. `everything` with `ke.py` and `say.py` measures all 1,200 pictures against Google and the shops. In `photos`, `main.swift` runs the real photos (their pages are in `photos.txt`), `strips` draws how the letters were cut out, `letters` compares one photo with one font letter by letter, and `compare.py` shows what changed between two runs.

`swift run FastFontCoreChecks` then checks that the files belong together and that text drawn with fonts from macOS is found, also seen from the side and with an outline.
