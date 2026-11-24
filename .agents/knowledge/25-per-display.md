# 25 — An item that differs from display to display

DESIGN.md §2. Every display has a bar of its own, but an item is one module rendering once, and
until now every bar drew that one render. Some things a bar shows mean something different on each
display, and the case that asked for this is emira's workspace: on each display's bar, the
workspace that display shows, not the focused one everywhere.

## The shape

A render result may carry `displays`, what the bar on a particular display shows instead, by
display id: the `CGDirectDisplayID`, in decimal, which is `Bar.id`, what `bario get wallpaper`
lists under `id`, and what emira's `watch` names its displays by.

```json
{ "content": { "text": "1" },
  "displays": { "1": { "content": { "text": "1" }, "classes": ["focused"] },
                "3": { "content": { "text": "4" } } } }
```

- An entry replaces the rest **whole**: its content, classes, tooltip and visibility. A field by
  field merge was the alternative, but `visible` and `classes` have defaults, so an entry could not
  say "the rest's classes" apart from "no classes" without a second, optional-everything type.
- A bar whose display has no entry shows the rest.
- **One level deep.** A `displays` inside an entry is dropped on decoding; it would mean nothing.
- A key that is not a number is refused when decoding, naming the key: a display's name is the
  likely mistake, and a render that silently never matches would be worse than `.stale`.

## Why in the render result, and not a render per display

The other design was to render each item once per bar, handing the module the display. It was
turned down:

- **It only reaches modules with code at render time.** `exec` renders the last line a process
  printed and a `data` item renders what was pushed; neither could ever differ by display. A
  `displays` key is data, and data travels the same way over every path (§2's "one vocabulary").
- **It multiplies renders and their cache.** Dependencies are tracked per item; per display they
  would be per (item, display), and a change would cost a render per bar.
- **The module already knows the displays.** What differs by display comes from a source that
  names displays (emira lists each one with its workspace). A module that has nothing per display
  in its state has nothing to say per display either.

So it is still one render, cached as one, and still a pure function of state.

## Where it is resolved

`RenderResult.on(_:)` picks a display's entry; `ModuleHost.ItemState.on(_:)` and
`[String: ItemState].on(_:)` lift it to the states the style stage reads. The style stage is
handed states already resolved for its bar, in the four places it is called: `FrameLoop`'s bar
styling and menu styling, `SceneBuilder.build` (so `--shot` and `--diagnose`, whose pretend display
is id 1), and `--shot --menu`. Nothing after that knows an item can differ: layout, the animator,
the compositor and hit testing all read the bar's own scene already.

A render whose `displays` changed is a new result, so it invalidates style on every bar the item is
on, as any new result does. A bar whose own entry did not change lays out to the same scene, and
its raster keys hold, so it draws nothing.

Not done: `exec` lines and `data` pushes do not read a `displays` key yet. Under an item's key the
store merges key by key, and two content trees merged key by key are neither (§3), so a
`displays.<id>.content` would need the same whole-tree rule `content` and `menu` have. An item's
menu has no per-display form either.

## The emira workspace module

`examples/emira/workspace` keeps, under its own key, each display's workspace and its last turn
(`displays.<id>`: `workspace`, `from`, `direction`, `since`), and which display is focused. A
display whose workspace changed turns from what it showed; one that did not is left out of the
patch, so its last turn stays as it was drawn; one emira no longer lists is removed. It renders
the focused display's workspace as the rest, as it always did, and an entry per display, the
focused one wearing `.focused`. `follow="focus"` leaves the entries out, which is the old meaning.

## Tests

`NodeTests`: decoding by id, an entry shown whole, the round trip, `displays` omitted when empty,
nesting dropped, a name refused. `FrameLoopTests.perDisplay`: two bars, one render, each bar shows
its own (classes included), and a change to one display's entry reaches only that bar.

## Seen live

In the `golden-gate-base2` VM (macOS 27.2, one display, id 1), with the user's config and a
stand-in `emira watch` listing display 1 and a phantom display 2:

- display 1 on workspace 3 with focus on display 2's 1: the bar shows 3;
- display 1 panning 3 → 5: it rolls up; display 2 panning 1 → 7: display 1's stays still;
- focus moving to display 1: `.focused` comes on (styled red by a live `bario style`), and off again
  when it leaves, with no turn;
- `follow="focus"`, and the module built before this change, both show 7, the focused display's;
- display 2 gone from the snapshot: its entry is removed, and display 1 still turns.
