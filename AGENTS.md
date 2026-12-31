# FastFont working rules

Read `PROGRESS.md` and the documents in `docs/` before changing product direction or writing application code. Some of them (`PROGRESS.md`, the decisions, the product specification, the roadmap and the history) are working notes that stay out of the public repo.

## Product invariants

1. FastFont is a native macOS application, not a web wrapper.
2. Activation must persist after the app quits; do not introduce an always-running helper merely for activation.
3. Never modify or delete a user's source font file during normal activation/deactivation.
4. A folder, collection, provider, or smart folder can overlap another. Group actions must use activation claims and must not silently deactivate a face still claimed elsewhere.
5. System-protected fonts must be represented honestly as protected. Do not attempt to mutate the sealed system volume or recommend disabling platform security.
6. Provider fonts that have not been downloaded do not participate in local duplicate results.
7. Large activation, deletion, replacement, and duplicate-resolution operations require a preview and confirmation.
8. Search, scanning, metadata parsing, hashing, provider calls, and preview preparation never block the main actor.
9. Preserve standard macOS selection, keyboard, menu, drag-and-drop, accessibility, and scrolling behavior.
10. Keep UI hierarchy calm: no all-caps section titles, card grids for ordinary settings, ornamental gradients, or gratuitous custom controls.

## Working on the app

- While working, use `scripts/build.sh --quick`: a test copy in seconds, `~/Library/Caches/FastFont-build/quick/FastFont Demo.app`, made with `FASTFONT_DEV=1`. Start it only with `FASTFONT_TEST=<folder>`, or it opens the real library. Not for measuring speed or for a release.
- `scripts/build.sh` builds and installs, `scripts/check.sh` runs every check. Run the checks before you install.
- **Never try things out on the real library or the really active fonts.** Give the app a folder of its own with `FASTFONT_TEST=<folder>`, in a build made with `FASTFONT_DEV=1`.
- `Sources/FastFontApp/Parts` is a copy from `../AppParts`. Never change it here. Something missing or wrong is changed there, and `./parts copy FastFont` brings it over. Its cards are the one exception to rule 10, for settings and About.
- Every text exists in English and German. English is the key in the code, German goes into `Resources/de.lproj`: with "du", Swiss spelling (ss), «» as quotation marks. No em or en dashes, no advertising words.
- People read dates through `PartDate`, never `.formatted(date:time:)`.
- The bundle ID stays `ch.fastfont.FastFont`, or the user loses settings and toolbar.

## Releases

- Use the `apple-release` skill for every release: notarized on GitHub, tag `vX.Y.Z`, then the Homebrew cask `fastfont`.
- Third number: fixes and polish. Second: new features. First: large redesign or breaking change.
- After finishing work, compare with the last release tag. If a release is worthwhile, recommend it with version number and reason, then wait. Never raise the version, tag or publish without the user's OK.
- "Just release the Mac version" means a quick release with the third number raised.
- A new version is a new first entry in `Sources/FastFontApp/About.swift` with day and time (Swiss time), its German texts, and `release-notes/<version>.md`. The build takes the version from there and counts its own build number up by date.
- All public texts (README, release notes, app): no em or en dashes, plain human wording, no advertising phrases. Details: "Writing" in the `apple-release` skill.
- Settings, About page and release notes in the app follow `references/app-settings.md` in the `apple-release` skill.
- Pictures for the README come from the app itself with fonts from Google (`FASTFONT_DEMO`, see `DevTools.swift`), never from a real library. `design/banner.swift` makes the banner.
- Sparkle: key account `ed25519`, feed `https://github.com/the-shoemaker/FastFont/releases/latest/download/appcast.xml`. Never change the key, the feed address or the bundle ID.

## Engineering expectations

- Prefer Apple frameworks for UI, font registration, rendering, file coordination, and system integration.
- Use stable internal IDs; paths and names are mutable attributes, not identity.
- Persist security-scoped bookmarks for user-selected source folders.
- Make migrations explicit and tested from the first persisted schema.
- Add measurements before claiming a performance improvement.
- Update `PROGRESS.md` after material work, including verification performed and any unresolved blocker.
- Record product decisions in `docs/DECISIONS_AND_QUESTIONS.md`; do not leave consequential decisions only in chat or source comments.

## Definition of done for a feature

A feature is not complete until it has unit coverage for state/data behavior, UI coverage for its primary workflow, accessibility labels and keyboard behavior, error/recovery behavior, and a measured performance check where relevant.
