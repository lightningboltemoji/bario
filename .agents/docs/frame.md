# The frame loop

Rendering is retained-mode, and one rule organises it: **inputs only invalidate, and a frame does all the work.** An input names the earliest stage it affects, for every bar or for one, and every later stage is implied. Invalidating records what is dirty and asks for a frame; nothing else builds a scene, starts a transition or touches a layer, so a new kind of input is one more invalidation, never a new route to the screen.

| Stage | Produces | Runs |
| --- | --- | --- |
| render | each item's content | on its module's actor, under its budget; the only asynchronous stage, and never waited for |
| style | a `Style` for every item and node | main actor |
| layout | a rectangle for every item and node: the scene | main actor |
| present | the scene at the frame's timestamp, with the hole and the reveal | main actor |
| commit | the bar's layer tree | main actor |

## Scheduling

- Invalidations in one run-loop turn are one frame, at the end of the turn: a run-loop observer ordered just ahead of Core Animation's commit, so the frame's changes reach the screen in the same pass.
- While anything moves, frames come from a display link at the display's rate, and an invalidation waits for the next one rather than adding a frame. The link is the fastest screen's, not a view's, because a bar waits off screen for its first frame and a screen's link keeps ticking with no window on it. When nothing moves the link stops, and an idle bar does no work.
- A render's result, and anything a frame invalidates itself, such as hover changing under a still pointer, waits for the next refresh rather than the end of the turn. Renders landing milliseconds apart would otherwise each be a whole restyle, and hover that moves an item out from under the pointer would spin.

## Rules that are easy to break

- **What is on screen is a function of time.** The animator holds the target scene and when each transition started, per property, and is asked about now. Progress is read off the clock, a retarget eases from what is on screen, and nothing is stepped per tick.
- **A render that finishes with its item dirty again asks for a frame**, even when its result didn't change, or a write that landed mid-render is lost until something else happens.
- **Commit only what changed.** A bar is committed when it was laid out, is commit-dirty, was moving at the last frame, or its hole or reveal changed. A pointer far from every bar schedules nothing, and a hole too far away to show jumps rather than eases, so Option pressed anywhere else starts no frames.
- **A bar not on screen takes every scene as it is**, so it never comes back mid-transition.
- **A mode is an input like the appearance.** A mode is a named condition over the store and time (`while` a path is truthy, when one has `changed`, and for a `hold` after), worn as a class on `bar`. One flipping restyles every bar, and its holds run on the scheduler's timers so tests drive them with the clock. A path's first value is not a change, so starting up turns nothing on. `when` and `unless` decide only whether an item is laid out: its module runs either way, so it has content the moment it appears. `fullscreen` and `notched` are bario's own, differ by bar, and are added at styling.
- **Hover and the click reveal are per bar**, so two displays showing `clock` don't hover together. Hit testing reads the presented scene, less items on their way out, and what takes the pointer is decided again after every frame, since a sliding item can arrive under a pointer standing still.

## The first frame

A bar is put on screen only once it has something finished to show: after a frame in which every item has rendered once (or failed, or run out of budget), a backdrop exists, and the palette has been looked for if anything is coloured from the wallpaper. After a second it comes in regardless, with the wallpaper file standing in for a capture that hasn't come back. It then eases in from its `@starting-style`.

## Motion

- Transitions are the frame loop's: each frame sets presented values, which are layer properties and no pixels. Core Animation's own animations are only for `animation`, where nothing reads the value back.
- An item that appears is placed where it belongs, not grown out of nothing, and its neighbours slide. While a bubble resizes, its content keeps the size it was measured at, centred and clipped to the bubble, so a growing bubble never paints across a neighbour. A group clips its items only with `overflow: clip`, which is how two items that take turns share one bubble.
- `@starting-style` is what an appearing item transitions from, and `:leaving` what a departing one transitions to, as a ghost the animator presents where it was, taking no space and no clicks. One that comes back turns round from where it had got to, which a Core Animation animation couldn't do. A ghost keeps its name and so its layers: a roll draws nothing.
- The bar comes and goes the same way, its `opacity` and `transform` being the whole bar's, hole included. While it goes it takes no pointer.
- **A node with an `id` moves as an item does, inside its item.** Its own `transition`s ease its style. With `transition: layout` its frame eases too, relative to the item's centre, the point a resizing item keeps its content on, so the two motions add up, and it holds its place while a container around it eases. A node without a layout transition, or one that has just arrived, is carried by the container instead, from the edge or the middle that layout places it from. A new id arrives from its `@starting-style`, except in the item's first content, which is the item appearing. A gone one leaves to its `:leaving` style as a ghost appended after its parent's nodes, so no index path, and so no hover, moves. It takes no clicks, and the nodes inside it go with it. A node without an `id` snaps, since nothing says it's the same node.
