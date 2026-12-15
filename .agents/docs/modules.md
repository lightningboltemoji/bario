# Modules and state

Every item is a module rendering state to content, through one protocol (`Module`) with three backends: built-ins in Swift, `exec` running a process, and WASM exporting functions (`spec/wasm.md`). An item's menu is a second render of the same state. A `source` is a module with no bubble: configured and run like an item but never rendered or laid out, so another program's stream of facts lands in the store for any item to read and any mode to watch. That is how another program feeds the bar, an `exec` watch on its own stream (`emira watch`), as niri, sway and Hyprland serve bars: a distributed notification would give a late joiner no snapshot and a shell no way in.

## The store

- One JSON tree, each item's subtree under its name, addressed by the dotted paths the socket's targets use. A merge recurses into objects, replaces scalars and arrays, and deletes on `null`. Under an item's key `content` and `menu` are trees and are replaced whole: two trees merged key by key are neither.
- **A write is what it changed.** One that changes no value bumps no version, notifies nothing and dirties nothing, so a stream that repeats itself costs nothing. One that does dirties the readers of the paths that changed, not of the path written.
- **Renders are cached against the paths they read**, so hover, animation and the hole never call a module. A path a render reads for the first time can't have been recorded before it, so a finished render is checked against every write since its snapshot and runs again if it missed one.
- bario writes two keys of its own: `wallpaper`, each display's palette, and `modifiers`, the modifier keys held.

## The host

- Each instance runs on its own actor. `ModuleHost` polls, delivers events, renders what is dirty, and keeps each item's last result.
- **Budgets:** 50 ms for a render, 2 s for a poll, 250 ms for a menu's render. A module that throws or overruns keeps its last content and wears `.stale`. An overrun render still lands when it finishes, unless a newer one has: under memory pressure every render can overrun, and dropping them froze items.
- **A first render waits for state:** the module's first poll, any write under its key, or 250 ms from the load. Modules start independently, and a load never waits on a module starting or stopping, so one WASM `init` that never returns can't hold up later reloads.
- An item that has never rendered is not laid out. One that rendered nothing is laid out, as `:empty`.
- **Polls share a clock** (`Tick`): a period of N seconds polls just after each multiple of N on the wall clock, so every item on one period reaches the screen in one frame.
- `emit` and `subscribe` take one path, `EventBus`, whether a socket client or a WASM module calls them.
- A result's `displays` gives a display's bar a result of its own (`spec/content.md`). It is still one render, cached as one: the style stage is handed states resolved for its bar, and nothing after it knows an item can differ. A render per display was the alternative, but `exec` and `data` items could never use it, and it would multiply renders and their cache.
- Built-ins push where the system lets them (`front-app`, `battery`, `volume` hear notifications) and poll only what has to be sampled, so an idle bar runs few timers.

## Formats and templates

`format="{icon} {pct}%"` compiles once into literals and slots. An `icon` slot becomes an icon node, so formats mix symbols and text, and every slot keeps its name as a class, so `#battery .pct` addresses it. Every module writes an `icon` key, so no config needs symbol names. A slot's spec formats numbers (`%.1f`), dates (`HH:mm`), truncates (`:20`), or writes `bytes` and fixed-width `rate`, which keeps a rate from changing the item's width every second.

In a `content` template every string is a format, except that a string that is exactly one slot with no spec becomes the value itself, so a graph gets its array and a meter its number. Templates are read-tracked like formats. One that decodes badly at render keeps the last content and wears `.stale`.

Sampling modules take durations: `interval` is the rate, and `windows` and `history` mean the same seconds whatever the rate is. A window is exact, the newest raw snapshot against the one that many samples back, and history is always full length, padded with `null`, so a graph's step never changes as it fills.

## exec

- A JSON object on stdout merges into the item's subtree; anything else lands under `text`. waybar's keys (`text`, `alt`, `tooltip`, `percentage`, `class`) keep their meaning, so waybar scripts work unchanged, and a `content` key is a whole tree.
- Commands see the environment a terminal would give them. A bario launchd started first takes on the login shell's (`LoginShell.adopt`, from `main.swift`), since launchd's `PATH` finds nothing Homebrew or cargo installed. Each command also gets `BARIO_ITEM`, an action's `BARIO_DISPLAY`, and a slider's `BARIO_VALUE`.
- `running=` makes a watch a switch, for a command held for its effect (`caffeinate -d`): `toggle`, `start` and `stop` are its verbs, and it wears `.running`. A watch without `running=` ignores them, because an action's `emit stop` reaches every module.
- Nothing async runs once bario is quitting, so every watch's process group is ended synchronously from `applicationWillTerminate` and the `SIGINT` and `SIGTERM` handlers (`ExecModule.terminateHeld`).
