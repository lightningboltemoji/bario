# Interaction

The hole is a lens onto the real menu bar, and it cuts through the bar's background and every bubble alike. Apart from the hole the bar doesn't react to the pointer at all: nothing hovers, nothing gets out of the way, and every click falls through. A bar you are peeking through should be as inert as the photograph it is, and a bubble that glows under a pointer aimed at the real menu bar reads as clickable when it isn't.

- **Holding Option over a bar makes it bario's.** Its hole eases shut, it takes clicks, scrolls and hover, items match `:hover` and `:active`, and their shortcuts run. The cover is a non-activating panel, so the app you were in keeps focus and its menu bar. Let go, or move off, and it is a lens again.
- **`bar { option "reveal" }` turns that round:** at rest the bar is shut and takes the pointer, and Option opens the lens and lets clicks through.
- **A click that falls through reveals the bar** (`hole click="reveal"`) until the pointer leaves it, and a revealed bar takes no events, in either mode. So the menu the click opened stays usable, and under `reveal` letting go of Option doesn't put the bar back over it.
- **Transparency doesn't pass clicks through on macOS:** a click on a fully transparent pixel still reaches the window. So the cover switches `ignoresMouseEvents`, and Option is what switches it.
- **Option is noticed three ways**, since each alone misses a case: the modifiers on pointer events; a global `flagsChanged` monitor, which delivers only with Accessibility permission; and, only while the pointer rests on a bar, a poll of the modifier state, which catches Option pressed over a still pointer without that permission. A `CGEventTap` would replace the poll but needs Input Monitoring permission.

## Events and actions

- An item's pointer events go to three places at once: its module as an event, socket subscribers as `click:<item>`-style topics, and the item's own `on-click`, `on-right-click` or `on-scroll`. Nodes take the same keys, and a node with one is a control: the pointer hits it, it matches `:hover` and `:active`, and its action runs as its item's would.
- bario's own verbs are `exec`, `emit`, `set`, `reload`, `key`, `menu` and `send`. Any other verb goes to the item's own module as an event of that name, which is how `on-scroll="adjust"` is `volume`'s business and needs nothing from the config layer.
- In content a WASM module wrote, every verb but `menu` goes back to that module instead, since bario's own would let it out of its sandbox. A slot filled into an action is single-quoted, so a network called `x; rm -rf ~` is one argument.
- An action's `exec` runs detached through `/bin/sh -c`, with `BARIO_DISPLAY`, the decimal display id of the bar it came from. The id is current rather than stable: for using at once, never for writing down.
- `key` sends a shortcut as if typed, for what only a keyboard can do, and needs Accessibility. Notification Center is why it exists: it has no URL scheme, intent or scripting, its own toggle refuses clients without Apple's entitlements, and pressing the clock through Accessibility opens it for a third of a second. `key fn+n` isn't sent while the panel is out, because the press has already dismissed it and the shortcut would throw it back half way.
