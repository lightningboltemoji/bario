# Testing

## Automated

| Command | What it runs |
| --- | --- |
| `make build` | the WASM engine (cargo, then an XCFramework), then `swift build` |
| `make test` | the engine, then the Swift tests in two passes: everything but `REAL_TIME` in parallel, then the `REAL_TIME` suites one at a time |
| `make app` | a release `dist/Bario.app`, signed with the `bario` certificate when it's in the login keychain, ad hoc otherwise |

Use `make`, not bare `swift build` or `swift test`: SwiftPM can't run cargo, and on a Command Line Tools install `swift test` needs the Testing plugin and rpaths the Makefile adds. CI runs `make build` and `make test` on pull requests, and the release workflow runs both before it publishes.

Most of the suite is pure. Layout, style and the compositor are checked through pixels from `Offscreen`, the same layer tree the screen shows rendered with `CARenderer`; the frame loop runs headlessly on `ManualScheduler` and a `TestClock` the test moves.

A test that waits on the real world (file events, processes, sockets, a Mach port, module tasks on real budgets) belongs in a suite listed in the Makefile's `REAL_TIME`. It waits for the state it needs with `eventually`, never for a fixed time, and blocking calls go through `offPool` or `TestClient`, off the cooperative pool. A test that fails on CI but passes locally is one of these, not a slow runner.

- `#expect` compares a `CGFloat` against a `Double` expression as unrelated types and fails silently. Geometry assertions go through the `Double` accessors at the bottom of `LayoutTests.swift`.
- A test helper that extends a framework type with a property the type already has resolves to itself and recurses until the stack gives out. Give helpers names the framework doesn't use.
- Nothing that reads or presses another app's Accessibility tree, photographs the screen or shows an AppKit window is covered: check those by hand in the VM.

## Looking at the bar without a screen

`--shot` and `--diagnose` need no window and no permissions, so they're the first way to see a change:

- `bario --shot out.png --width 900 --notch 120 [--dark] [--backdrop img.jpg]` renders one bar to a PNG through the compositor.
- `--menu wifi` shows an item's menu open under the bar (`--menu app/1/0` opens submenus too); `--window 10` casts a focused window's shadow 10pt below it; `--mode <name>` holds a mode on.
- `bario --diagnose` prints the resolved scene as text: items, frames, classes.
- `bario palette <image…>` measures pictures as the bar would measure a wallpaper.
- `bario --run --trace-frames` prints one line per frame: what was dirty, what each commit made and drew. An idle bar prints nothing.

## macOS, in the VM

The bar runs in the Tart VM, driven with the `macos-vm-testing` skill (`vmt`), never on the host. The host's menu bar has the user's own bario on it: don't run `bario --run` or open `Bario.app` there, don't send socket verbs or `killall` to it, and don't `make install` or `make uninstall`.

- `tart list` and use the running VM. If none is running, ask; don't start one. Run `vmt setup <vm>` after each guest boot.
- `make release`, then `vmt push <vm> .build/release/bario` and `vmt start <vm> bario '/tmp/vmt/bario --run'`. Started that way it inherits the guest agent's Screen Recording and Accessibility; `Bario.app` opened with `open` is its own client and needs them granted.
- Talk to it with its own verbs, `vmt sh <vm> '/tmp/vmt/bario get'`, before reading pixels. Quit it with `vmt sh <vm> 'pkill -x bario'`.
- Its config and stylesheet are the guest's `~/.config/bario/`; it reloads on save.

Comparing the bar with the real menu bar, as for window shadows: photograph the screen with `screencapture` and divide by bario run with `--no-window-shadows`, which is the desktop without anything windows cast. `screencapture` runs on the terminal's Screen Recording grant and silently writes nothing without it. Measure alpha over a light wallpaper, since a dark one hides a shadow's tail, and check the "without" strip against the wallpaper first: a display that slept mid-run leaves a half-drawn desktop in it.
