# Layout

The bar is one horizontal flex row in config order. Left, centre and right are not concepts: they fall out of `[a spacer clock spacer b]`, a spacer being an empty item that grows. An item's natural width is its content plus padding and border, clamped by `width`, `min-width` and `max-width`, and one flex pass hands free space to `grow` and takes it from `shrink`. Layout runs after style and never re-cascades, with one exception: only layout knows which items didn't fit, so it restyles those, and only those, with `:overflow`.

- **Overflow** drops the lowest `priority` first, the rightmost of equal priority first, until the rest fits. A dropped item still renders.
- **The notch** is an exclusion interval, from `NSScreen`'s auxiliary areas. A bar that splits becomes two rows, each its own flex pass, and wears the mode `notched` when it splits around a real notch:

  | | notched display | plain display |
  | --- | --- | --- |
  | `notch` | at the notch | at a gap-wide stand-in at the centre |
  | `notch "if-present"` | at the notch | nowhere: one row |
  | no marker | automatic, around the notch | nowhere: one row |

  The automatic split is one pass over the whole width, where the first item that would end past the notch's left edge starts the right row. A spacer straddling the notch becomes one on each side, so `[a spacer clock spacer b]` leaves the clock hugging the notch rather than under it. `bar { notch "ignore" }` treats every display as plain.
- **Height.** The menu bar's height differs by display and isn't always the same twice, and a bar laid out in whatever it's given can't be designed, so `bar { height }` is the bar's height on every display, hanging from the top of the screen, with items placed by `bar { align }`. Without it the bar is each display's menu bar, and an item too tall is squeezed, with a warning naming the height that would hold it.
- **The cover is as tall as whichever reaches further down.** A menu bar taller than the bar is covered to its bottom by the desktop. A bar taller than the menu bar hangs over the live screen and is drawn in full, but its photograph stops at the menu bar's bottom edge, since it only ever stood in for what the cover hides.
- Frames are in the cover view's coordinates, origin at the bottom left, which is also what the layers and hit testing use.
- Measurement is behind `Metrics`: `CoreTextMetrics` caches by string and font, and `FixedMetrics` lets layout tests assert exact numbers without a font deciding them.
