# FastFont design rules

These rules are constraints, not a mood board. They should survive individual feature designs.

**Added on 28 December 2026.** Settings and About follow AppParts and look the same in all the apps, including their cards. Text starts on the left. Texts are plain and friendly, without em or en dashes and without advertising words. How something stands is always a symbol and a word (`PartStatus`), never only a colour.

## Character

FastFont is modern, restrained, precise, and recognizably Mac-native. The font previews provide most of the visual expression; the application chrome stays quiet.

- Use system typography and SF Symbols for application UI.
- Use the user's accent color for selection and standard emphasis.
- Support System, Light, and Dark appearances and test increased contrast.
- Adopt macOS 27 materials and Liquid Glass behavior through system containers and APIs. Do not imitate the effect with fixed translucent layers.
- Extend content beneath the sidebar where the system design supports it.

## Layout

- Start with `SidebarSplit` from AppParts and a standard toolbar. Never put `.frame(minWidth:)` on or around a `NavigationSplitView`.
- Folders in the sidebar start folded. Each level moves in by only 11 points, so deep ones stay readable.
- Allow the sidebar and inspector to hide with standard View menu commands and shortcuts.
- Use tables, outlines, lists, forms, and inspectors for structured information. Ordinary settings do not need cards.
- Keep primary actions in the toolbar or next to the content they affect; keep rare actions in menus.
- Use whitespace and alignment before separators or boxes.
- Design for window resizing; define compact behavior rather than enforcing a huge minimum window.
- Provide a complete native menu bar with standard app, File, Edit, View, Font, Window, and Help commands where applicable. Commands use context-aware enablement and familiar shortcuts.
- Use contextual menus throughout lists, grids, sidebar items, paths, collections, and selections; right-click must not be the only way to reach an action.

## Typography and labels

- Menus, buttons and titles use title case in English, as in macOS. Never use all caps.
- Prefer specific verbs: `Activate 23 Fonts`, `Pause Collection`, `Reveal in Finder`.
- Show `family · styles` or `active of total` in secondary text where it reduces ambiguity.
- Never render controls in the preview font.

## State and feedback

- Activation status must include a symbol and text/count, not only color.
- Distinguish effective active state from a group's own claim state in tooltips and menus.
- Use determinate progress for known batches and staged progress for indexing. Do not show a spinner for work that already finished.
- Preserve rows/cells while preview glyphs render. Use a stable placeholder with the final metrics to avoid flicker and layout shift.
- Show errors beside the affected face/source and summarize them in Issues; avoid serial modal alerts.
- Confirmation sheets preview consequential changes. Routine reversible actions use Undo instead.

## Controls and density

- Prefer standard controls and behaviors over custom pills, floating bubbles, or icon-only mystery actions.
- Tooltips supplement labels; they do not rescue unclear icons.
- Common filters stay visible; advanced filters open progressively.
- A row may expose one primary inline control. Additional actions belong in its context menu or inspector.
- Use cards only when representing genuinely self-contained visual objects, such as specimen tiles in grid view.

## Search

- Put global search on the trailing side of the toolbar.
- Always expose current search scope and result count.
- Use tokens/chips only for active structured filters and make them removable by keyboard.
- Explain why a result matched when the visible family name does not contain the query.
- Empty states distinguish no matches, excluded sources, unavailable sources, and an index still in progress.

## Selection and drag and drop

- Match Finder-style Command and Shift selection.
- Keep selection color independent of activation color/state.
- Batch actions report the selection count.
- A drag preview reports item count and valid destination. An invalid drop gives a reason, not only a blocked cursor.
- All drag operations have menu/keyboard alternatives.
- Settings opens with Command-, and common actions such as Find, Select All, Delete, Quick Look, and Show/Hide Sidebar follow macOS conventions.

## Details and playground

- Do not expose every typographic control at once. Put essentials first, variable axes next, and OpenType/advanced layout in disclosure groups.
- Keep the specimen visible while controls scroll where practical.
- Glyph grids are dense and virtualized; the inspector holds Unicode details.
- Two-font comparison aligns baseline, size, width, and sample text by default so differences are meaningful.

## Motion and materials

- Motion communicates navigation, insertion/removal, or state change; it is not decoration.
- Respect Reduce Motion and Reduce Transparency.
- Avoid parallax, looping gradient motion, animated noise, and auto-playing axis animation.
- Never trade text contrast or scroll performance for blur.

## Accessibility checklist

- Every icon-only control has an accessibility label and help text.
- Mixed, paused, protected, warning, and unavailable states have distinct accessible values.
- Keyboard focus order follows visual order and never becomes trapped in preview/glyph content.
- Test VoiceOver announcements for batch selection and asynchronous completion.
- Test at increased contrast, reduced transparency, reduced motion, grayscale, and multiple sidebar/control sizes.

## Anti-patterns

Do not add:

- a dashboard of vanity statistics before the library;
- a large marketing hero inside the working app;
- all-caps micro-labels;
- nested rounded cards around every section;
- duplicate toolbar and sidebar controls for the same primary action;
- custom scroll physics;
- invisible hover-only essential actions;
- destructive swipe gestures on Mac;
- fake paths for provider assets;
- claims like `Commercial use allowed` when license evidence is incomplete.
