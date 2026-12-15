# Content

What a module hands back, whatever it is written in: a render result, holding a content tree. Its shape is `schema/content.json`, and bario's decoder rejects exactly what the schema rejects. This page is what the schema leaves to prose. The same document travels over the socket (`socket.md`), through WASM memory (`wasm.md`), and out of an `exec` command as a `content` key.

## Nodes

- A node has exactly one kind key. A kind bario doesn't know is a node type for a renderer module, and its payload is passed to that renderer untouched; with no renderer registered for it, it takes no space.
- `class` (a string of space-separated names, or a list) and `id` are how the stylesheet addresses a node: `#battery .pct`. An `id` is also a node's identity from one render to the next within its item, and only a node with one transitions: give it one, unique in the item, to animate it.
- A node with `on-click`, `on-right-click`, `on-scroll` or, on a slider, `on-change` is a control: the pointer hits it, it matches `:hover` and `:active`, and its action runs as its item's own would. A slider's `on-change` carries `value`, from 0 to 1.
- An action is a string. bario's verbs are `exec <shell command>`, `emit <name> [json]`, `set <target> <json>`, `reload`, `key <chord>`, `menu [item]` and `send <item> <verb> [args…]`. Any other first word is delivered to the item's own module as an event of that name, with any further words as `args`. In content a WASM module wrote, every verb but `menu` is delivered back to that module.

## Render results

- `classes` are state classes on the item itself, `#battery.charging`.
- `visible: false` hides the item without stopping its renders.
- `menu`, written under an item's key in the store, is what drops down from the item when its config has no menu of its own.
- `displays` maps a display id, the `CGDirectDisplayID` in decimal as `bario get wallpaper` lists it, to a whole render result shown on that display's bar in place of this one. A display not listed shows this one. It is one level deep, and a key that isn't a number is refused. The id is current, not stable: a display replugged can get another. Only a module's render result carries `displays`; an `exec` line or a `data` push doesn't.

## Canvas

`{"canvas": {"width": w, "height": h, "ops": […]}}` is a vector display list the host draws. Coordinates are points from the node's top left, and `height` defaults to the bar's content height. Ops run in order:

| Op | Shape |
| --- | --- |
| fill | `{"fill": paint, "path": […]}` |
| stroke | `{"stroke": paint, "path": […]}` |
| text | `{"text": "70", "at": [x, y], "align": "start" \| "center" \| "end", "valign": "top" \| "middle" \| "bottom" \| "baseline", "font": "9pt monospace", "color": …}`; `text` may be a list of runs, strings and `{"icon": …}` |
| image | `{"image": "<symbol>" \| {"file": path} \| {"app": bundle id}, "rect": [x, y, w, h]}`, or `at` and `size` |
| clip | `{"clip": […]}`, a path, for the rest of the group |
| transform | `{"transform": [a, b, c, d, tx, ty]}`, or `{"translate": [x, y], "rotate": degrees, "scale": s \| [sx, sy]}` |
| opacity | `{"opacity": a}`, for the rest of the group |
| group | `{"group": [ops…]}`, with state saved and restored around it |

A paint is a colour string, or `{"color", "width", "cap": "butt" | "round" | "square", "join", "dash": [...]}`. Path commands are arrays: `["move", x, y]`, `["line", x, y]`, `["quad", cx, cy, x, y]`, `["curve", c1x, c1y, c2x, c2y, x, y]`, `["arc", cx, cy, r, from, to]` in degrees from three o'clock, clockwise, `["rect", x, y, w, h]`, `["round-rect", x, y, w, h, r]` and `["close"]`.

Colours are CSS colour strings resolved against the node's own style, so `currentColor`, `var(--name)`, `accent` and `system(<NSColor name>)` all work; `wallpaper()` doesn't, but a custom property holding one does. A font is the CSS `font` shorthand over the node's font. A malformed op is dropped with a warning and the rest is drawn.

## Raster

`{"raster": {"width": w, "height": h, "source": …}}` is finished pixels, premultiplied BGRA at the node's size in points times the display's scale:

| Source | |
| --- | --- |
| `{"png": "<base64>"}`, `{"path": "<file>"}` | decoded once and cached by source |
| `{"ptr": p, "len": n}` | in the renderer's own WASM memory, read every frame |
| `{"shm": "/name"}` | a POSIX shared memory object, reused frame to frame and read every frame |
| `{"surface": "<name>"}` | a pair of IOSurfaces a native process handed over, shown with no copy; the producer names the one it drew with the socket's `frame` |
