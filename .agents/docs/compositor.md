# Compositor

Each bar is a tree of Core Animation layers mirroring its scene, one per item and node, brought up to date by commit, the frame's last stage. The window server composites on the GPU, and bario rasterizes a node only when its pixels change. A painter with caches in front of it would still redraw every bubble whenever the hole moved, and a Metal renderer of our own would own text quality, symbol atlases, tessellation and colour management while encoding a GPU frame whenever anything moved. A bar is mostly still content under compositor-level motion, which is what Core Animation is for. `Offscreen` renders the same tree with `CARenderer`, so `--shot`, the pixel tests and the screen share one renderer.

- **Identity is stable.** An item's layer is its name, a node's its `id` or else its index path. The same identity in the next scene is the same layer updated in place, so neither a re-render nor a transition throws pixels away.
- **Every style property lands in exactly one place,** and this is the rule easiest to break:

  | Style | Becomes |
  | --- | --- |
  | frame, `opacity`, `margin`, a colour `background`, `border`, `border-radius`, `shadow`, `transform` | layer properties, no pixels |
  | a gradient `background` | a gradient layer |
  | `background: backdrop` | the capture through `contentsRect`; its `blur()` and `saturate()` made once per capture |
  | `color` and `icon-color` on text, monochrome symbols and app glyphs | the tint over a coverage mask, so a colour transition draws nothing |
  | a meter's value, `fill` and `track` | two layers; the value is a width |
  | text and its font, an icon's name, size, weight and other renderings, a graph's values, canvas ops, a renderer's drawing, a raster's pixels | the node's raster key |

- **The raster key is the only thing that decides a redraw.** A stale pixel means an input missing from the key: add it there, never a flag set by whoever changed something. Colour must not reach a coverage key, directly or through a field that happens to carry it, or hovering would draw every word on the bar.
- **An app under `monochrome` is its glyph,** not its alpha, which would fill as a rounded square. The glyph is the foreground of the system's tinted icon style, from IconServices' private API looked up at runtime. Its plate is taken off where it came out lit, and it's trimmed to its ink so it fills its box as a symbol does. It's cached per bundle until the bundle changes. Without the API it falls back to the whole icon.
- **Nothing animates implicitly.** Every layer's delegate returns no action and every commit runs with actions disabled; a layer that slides where it should snap goes unnoticed otherwise. A property is set only when it differs from the layer's model value.
- **Content moving is not content changing.** A layout transition moves layers every frame and draws nothing until it stops.
- **The hole is the bar's mask:** a lens image centred on the pointer, rendered once per radius, feather and scale, four opaque bands around it, and a strength layer. Moving it sets a handful of properties and draws nothing, and everything bario shows, every plugin's layer included, is under it.

## Plugins

Plugins describe, and the host rasterizes and composites. A canvas, a renderer's node and a raster each get a layer and a raster key of their own, so a plugin's cost is its own and the pointer moving over it redraws nothing. Layout calls a renderer's `draw` only to measure; commit calls it for the drawing, with a node-local frame, and again only when its payload, its style's raster rows, its size or the scale change, or when it asked for a frame. That request makes the bar commit-dirty, never layout-dirty, so an animated renderer costs its own `draw` and raster and nothing else. Motion that only turns, moves or fades is cheaper still as a CSS `animation`, which costs no frames.

## Shared surfaces

A native process draws with Metal into a pair of IOSurfaces it handed bario under a name, and sends `frame` over the socket; bario makes that surface the node's layer contents, with nothing drawn or copied. It takes a pair because new pixels in a surface a layer already shows never reach the screen. A surface crosses processes only as a Mach port, and an app a user opens has no launchd-given service to listen on, so bario publishes its port with `bootstrap_register`, deprecated but working. Everything else is a plain Mach message and a dead-name notification, all in `CBarioShim/surfaces.c`; if the call is ever removed, a helper LaunchAgent brokering the same message replaces it and producers don't change. `SurfaceProducer` is the producing side, and `examples/surface` draws with it. To see whether a surface really reaches the screen, watch it with a ScreenCaptureKit stream: a screenshot re-reads the surface and shows pixels the screen never does.
