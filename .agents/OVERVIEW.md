# Overview

bario is a menu bar for macOS in the spirit of waybar. On every display it covers the real menu bar with a photograph of the desktop and draws its own bubbles on that, laid out from `config.kdl` and styled by `style.css`. A hole that follows the pointer shows the real menu bar underneath, and holding Option makes the bar itself clickable. Modules fill the bubbles: built in, shell commands, other processes over a socket, or sandboxed WASM.

## Tenets

When two goals collide, these decide:

1. **Content is a pure function of state.** Providers write state, modules render it to content, and bario styles, lays out and draws the content. A poll and a push are the same write.
2. **Inputs only invalidate, and a frame does all the work.** Nothing but the frame builds a scene, starts a transition or touches a layer, so a new input is one more invalidation, never a new route to the screen.
3. **A frame costs what changed.** An idle bar does no work, moving the hole draws nothing, and a node is drawn again only when its raster key changes.
4. **Inert until asked.** Without Option the bar takes no pointer: nothing hovers, and every click falls through to the real menu bar.
5. **One vocabulary.** The content tree and the state patch are the same JSON in Swift, over the socket and through WASM memory, so a bubble prototyped in shell becomes a WASM module without its config or styling changing.
6. **Nothing takes the bar down.** A module that throws, overruns or hangs keeps its last content and wears `.stale`; a broken config keeps the last good one live and shows the error on the bar.
7. **The errors are the product.** The KDL and CSS parsers are ours so that every mistake is reported at its line and column.

Not doing: Now Playing or Spaces as built-in modules (no public API; they're `exec`'s), another process's window in a slot on the bar (the hole couldn't cut through it), and a browser's CSS (no flow properties: what's on the bar and in what order is config).

## Shape

A **bar** is the strip on one display, and an **item** one bubble on it: chrome around **content**, a small tree of nodes. A **group** is an item whose content is items, a **source** a module with no bubble, a **mode** a named condition the bar is in or not, and a **scene** one bar laid out.

One process. `bario --run`, which is what opening `Bario.app` does, is the bar; every other verb is a client of it over a Unix socket. `BarioKit` holds all the logic and the executables are thin.

```
 providers               state store       modules                the frame
 built-in pollers ──┐
 exec and sources ──┼──▶  battery.pct ──▶  render(state),   ──▶  style → layout → present → commit ──▶ window server
 socket clients   ──┤     wifi.rssi        cached by what
 WASM modules     ──┘     wallpaper        it read
```

The store is an actor, and every module instance runs on an actor of its own, so a slow module stalls neither a frame nor another module. Style, layout and commit run on the main actor, and the window server composites. The WASM runtime is wasmtime's Pulley interpreter in a Rust static library (`Engine/`), and `Sources/CBarioShim` holds the few calls Swift can't make.

## Map

Where each area's code is, and what to read before changing it. This is the only place code and docs are linked. `spec/` and `schema/` are contracts with code outside bario; `.agents/docs/` describes how ours works.

| Area | Code | Read |
| --- | --- | --- |
| Config: KDL, the config model, reload | `Sources/BarioKit/Config/`, `Sources/BarioKit/App/RunOptions.swift`, `Sources/BarioKit/Support/FileWatcher.swift` | `.agents/docs/config.md` |
| State, modules, content | `Sources/BarioKit/`: `Model/`, `Runtime/`, `Modules/`, `Support/LoginShell.swift` | `schema/content.json`, `spec/content.md`, `.agents/docs/modules.md` |
| Style: the CSS subset, colour | `Sources/BarioKit/Style/`, `Sources/BarioKit/Paint/ColorResolver.swift` | `.agents/docs/style.md` |
| Colours from the wallpaper | `Sources/BarioKit/Palette/`, `Sources/BarioKit/Capture/PaletteCapture.swift` | `.agents/docs/palette.md` |
| Layout: flex, the notch, heights | `Sources/BarioKit/Layout/` | `.agents/docs/layout.md` |
| The frame loop, motion, modes | `Sources/BarioKit/Frame/` | `.agents/docs/frame.md` |
| Compositor and painting, shared surfaces | `Sources/BarioKit/`: `Compositor/`, `Paint/`, `IPC/Surfaces.swift`; `Sources/CBarioShim/surfaces.c` | `.agents/docs/compositor.md` |
| The cover: windows, capture, shadows, full screen | `Sources/BarioKit/`: `App/BarCover.swift`, `App/BarView.swift`, `App/BarController.swift`, `Capture/`, `Support/SkyLight.swift`, `Support/Support.swift` | `.agents/docs/cover.md` |
| Interaction: Option, events, actions | `Sources/BarioKit/`: `App/BarController.swift`, `App/BarEvent.swift`, `App/KeyChord.swift`, `App/NotificationCenterPanel.swift`, `Frame/Lens.swift` | `.agents/docs/interaction.md` |
| Menus | `Sources/BarioKit/`: `Frame/Menu.swift`, `Layout/MenuLayout.swift`, `App/MenuPanel.swift`, `Support/AppMenus.swift`, `Support/AppMenuReader.swift`, `Support/MenuExtras.swift`, `Support/MenuExtrasReader.swift`, `Modules/MenuExtrasModule.swift` | `.agents/docs/menus.md` |
| Socket and CLI | `Sources/BarioKit/IPC/`, `Sources/BarioKit/App/CLI.swift`, `Sources/bario/` | `spec/socket.md` |
| WASM modules and renderers | `Sources/BarioKit/Wasm/`, `Engine/`, `pdk/` | `spec/wasm.md`, `.agents/docs/wasm.md` |
| Examples | `examples/` | `examples/README.md` |
| Builds, the app bundle, release | `Makefile`, `Package.swift`, `Resources/`, `.github/workflows/` | `.agents/docs/build.md` |
