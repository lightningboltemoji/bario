# Colours from the wallpaper

A bar that is invisible over the wallpaper looks best in the wallpaper's own colours, so the stylesheet can name them. `wallpaper(<slot>)` is a colour really in each display's picture, `wallpaper(seed)` its main hue, and `@scheme` with `scheme(<role>)` a whole theme generated from one seed. The slots borrow Android Palette's ideas and the schemes Material You's, but none of their code, maths or numbers, and matching their colours is not a goal.

## Measuring

- Each display's palette is measured from a small photograph of the wallpaper's own window, never the strip, which includes desktop widgets. Where that window can't be photographed the wallpaper file stands in, which is wrong for an aerial but still a palette.
- It is taken in the backdrop's capture round, when an event says the desktop may have changed or the strip came back different. A picture identical to the last isn't measured again, a locked screen isn't measured at all, and a display a full screen app has keeps its palette, since a full screen Space has no wallpaper.
- **Every slot always has a colour.** One that nothing in the picture fits is made up from its family or the seed, and `wallpaper(<slot>, <fallback>)` takes the fallback instead. Many photographs are nearly grey, so fallbacks are a first-class path, and a picture with almost no colour has no seed: `wallpaper(seed)` is then the accent.
- **Slots promise nothing about contrast with each other.** A family's variants are far enough apart in lightness to tell two fills apart, not to read text on. Anchor on one colour and derive its partner with `on()`, `contrast-color()` or a scheme's `on-` roles; never pair two slots as text and background.
- Slots keep their last pick while it stays close; seeds don't.

## In the cascade

- `wallpaper()` and `scheme()` are substituted like `var()`, into concrete colours, from each bar's own environment. A new palette is a restyle of that display's bar, so a new wallpaper eases in through whatever `transition` the stylesheet already has.
- A display list can't name `wallpaper()` itself, because its raster key holds its custom properties and not the palette. Through a custom property it redraws exactly when its colour changes.
- A scheme belongs to a bar, not a node: its seed may use `wallpaper()`, `accent` and `system()`, but not `currentColor`, `var()` or `scheme()`. Every `on-` role starts crisp and moves only as far as `contrast` needs, the promise `on()` makes, and the fills never move to make room.
- A bar whose stylesheet, socket deltas or inline styles mention `wallpaper()` or `scheme()` waits for its palette before its first frame, so it doesn't come in wearing fallbacks and then ease to the real colours. A rule whose every selector is in a menu doesn't count, since no first frame shows a menu.
- Every palette is also written to the store under `wallpaper`, rounded so an unchanged palette is a write that changes nothing. `bario palette` prints them from a running bar, and `bario palette <image…>` measures files with no bar running, which is how the numbers get tuned.
