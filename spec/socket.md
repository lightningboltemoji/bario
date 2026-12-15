# The socket

How any process talks to a running bar: a Unix domain socket carrying newline-delimited JSON, since every language has both. The `bario` CLI is a one-for-one client of it, and a WASM module sees the same verbs as host imports (`wasm.md`).

## Transport

- The path is `$TMPDIR/bario/sock`, in a directory of mode 0700, or `BARIO_SOCK` when it's set. A `$TMPDIR` too long for `sun_path` gives `/tmp/bario-<uid>/sock` instead.
- One UTF-8 JSON object per line, in both directions, of at most 8 MB. A longer line closes the connection.
- Anyone who can reach the socket can do anything the config can, which already runs commands, so there is no authentication beyond the directory's mode.

## Requests

`{"op": "<verb>", "id": <any>, …fields}`. A request with an `id` gets exactly one reply, echoing it: `{"id": …, "ok": true, "value": …}`, or `{"id": …, "ok": false, "error": "<message>"}`. A request without one gets no reply, so a one-shot `set` is a write and a close. A line that isn't a JSON object with an `op` gets an error reply without an `id`. An unknown op or a missing field is an error, never a partial write.

| Op | Fields | Effect |
| --- | --- | --- |
| `set` | `target`, `data` | Merge `data` into the store at `target`, a dotted path such as `battery` or `weather.temp`. Objects merge recursively, anything else replaces, and `null` deletes. |
| `content` | `target`, `content`, `classes?`, `tooltip?`, `visible?` | Replace the content tree under `target`, whole, for a `data` item to show. The tree is checked against `schema/content.json` before anything is written. |
| `get` | `target?` | Reply with the value at `target`, or the whole store; an error if nothing is there. |
| `emit` | `name`, `payload?` | Post an event to the modules and connections subscribed to `event:<name>`. |
| `subscribe` | `topics`: a string or a list | Stream matching events back on this connection. |
| `unsubscribe` | `topics?` | Stop those topics, or every topic without one. |
| `style` | `css` | Layer a stylesheet delta over the running stylesheet. A later `@keyframes` or `@scheme` of the same name wins. |
| `reload` | | Re-read the config and the stylesheet. |
| `menu` | `target?` | Open the item's or source's menu, or close it if it is open; with no target, close whatever menu is open. |
| `frame` | `surface`, `index?` | A shared surface's producer drew into one of its pair: show that one (0 or 1), or the other one without `index`. |
| `ping` | | Reply `{"ok": true, "version": "…", "pid": …}`. |

## Events

A subscribed connection receives lines `{"event": <kind>, "topic": <topic>, …}`:

| Kind | Topic | Fields |
| --- | --- | --- |
| `state` | `state:<path>` | `target`, the path that changed, and its `value` |
| `click`, `right-click`, `scroll` | `<kind>:<item>` | `target` and `item`; `x`, `y` relative to the item; `dx`, `dy` for a scroll; `modifiers`; `node`, the control's `id` or index path, when a control took it; `menu: true` for a click in a menu |
| any `emit` name | `event:<name>` | `name`, `payload` |

A topic pattern is a kind, a colon, and a dotted glob: `state:battery.*`, `click:volume`. A pattern without a colon is every event of that kind, and `*` is everything.
