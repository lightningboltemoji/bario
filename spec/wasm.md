# WASM modules

A bario module is a core WebAssembly module for wasm32, or the same in WebAssembly text, which bario assembles at load: a file that doesn't begin with `\0asm` is read as text. Everything that crosses the boundary is UTF-8 JSON, the same documents the socket carries (`socket.md`), and a render result is a document of `schema/content.json`. The PDKs in `pdk/` implement this contract in Rust, C and WAT.

## Memory and calls

- The module exports its linear memory as `memory`.
- It exports `alloc(len: i32) -> i32`, which returns a buffer of `len` bytes for the host to write into. It may export `dealloc(ptr: i32, len: i32)`; if it does, the host calls it on every buffer it was handed and every answer it has read.
- An export that takes input is called with `(ptr: i32, len: i32)` of a buffer from `alloc`; an empty input is `(0, 0)`.
- An export that answers returns one `i64`: `(ptr << 32) | len`, a buffer the guest allocated. `0` means nothing to say.

## Guest exports

| Export | Input | Answer |
| --- | --- | --- |
| `init` | the item's `config` block, or all its options without one | none |
| `poll` | the item's state | a state patch, merged into the item's subtree |
| `on_event` | `{"name": …, "payload": …}` | a state patch |
| `render` | the item's state | a render result |
| `draw` | `{"type", "node", "frame", "measure", "style"}` | `{"ops": […]}`, `{"raster": {…}}`, or `{"width", "height"}` when measuring |

A module must export `render`; the rest are optional. A renderer, registered with `renderer "<type>" path="…"`, must export `draw`, and is called for every node of its type. `poll` runs on the item's `interval`. `on_event` receives the events delivered to the module: its own item's pointer events (`click`, `right-click`, `scroll`) and actions, and the topics it subscribed to.

## Host imports

All in the module `bario`. An import that answers returns the answer's length in bytes and holds the bytes; the guest allocates that much and calls `read(ptr)` to have them copied in. The host never calls into the guest from inside an import.

| Import | Signature | Meaning |
| --- | --- | --- |
| `log` | `(level: i32, ptr, len)` | A message for bario's log; level 2 and above is a warning. |
| `now` | `() -> i64` | Milliseconds since the Unix epoch. |
| `set` | `(ptr, len)` | A state patch, merged into the item's subtree. A renderer's subtree is `renderer.<type>`. |
| `get` | `(ptr, len) -> i32` | A path relative to the item, as a JSON string, or `{"key": path, "absolute": true}`. The answer is the value there. |
| `read` | `(ptr)` | Copies the pending answer into guest memory. |
| `emit` | `(ptr, len)` | `{"name": …, "payload": …}`, to the socket and subscribed modules. |
| `subscribe` | `(ptr, len)` | A topic, a list of them, or `{"topics": […]}`, in the socket's topic syntax. |
| `set_timer` | `(ms: i32) -> i32` | The next poll in `ms`, in place of the interval, once. Returns 0. |
| `request_frame` | `()` | From `draw`: draw this node again in the next frame. Ignored while measuring. |
| `exec` | `(ptr, len) -> i32` | An argv array; answers `{"status", "stdout", "stderr"}`. Needs `exec`. |
| `read_file` | `(ptr, len) -> i32` | A path, or `{"path"}`; answers `{"text"}`. Needs `fs` covering the path. |
| `http` | `(ptr, len) -> i32` | `{"method", "url", "headers", "body", "timeout"}`; answers `{"status", "body"}`. Needs `net`. |

A failure answers `{"error": "<message>"}`. A gated import is defined whether or not it was granted, so every module links, and called without its permission it answers an error naming the permission.

## Permissions

An item grants them in its config: `permissions "net" "exec"`, and `fs "<path>" …`, whose paths are prefixes compared after resolving symlinks. A module granted nothing can only compute.

## Budgets

| Call | Budget |
| --- | --- |
| `render`, `on_event`, `draw` | 50 ms |
| `poll`, `init` | 2 s; a renderer's `init`, 1 s |
| the start function | 1 s |

An item may set `render-budget`, `poll-budget` and `memory-limit` (16 MB by default). A call over its budget is interrupted; the item keeps its last content and wears `.stale`, and the instance is discarded and made again on a later call, with backoff. A renderer that overruns three times is dropped and its nodes wear `.stale`.

## Drawing

`draw` gets the node's payload as `node` and its resolved `style`: colours as `#rrggbbaa`, `font` as `{family, size, weight}`, and custom properties under `custom` as their source text. Measuring, `measure` is true, `frame` has width 0 and the bar's content height, and the answer says `width` and optionally `height`. Drawing, `frame` is node-local: `x` and `y` are 0, and `width` and `height` the node's size. The answer is a display list (`content.md`), whose `currentColor` and `var()` resolve against that same style, or a raster. `draw` is called again only when the payload, the style, the size or the scale changes, or after `request_frame`.
