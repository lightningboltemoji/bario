# The cover

Each display gets one cover window over its menu bar: a borderless, non-activating panel above the status items, whose view hosts the bar's layer tree and never draws. It doesn't hide the real menu bar. It covers it with a photograph of the desktop, so an invisible bar looks like an empty menu bar strip, and the hole shows the real one through it.

## The photograph

- **It must never contain bario,** or the bar is painted over a photograph of its earlier self and leaves ghosts of old layouts once something moves. So the capture includes only the windows below normal level, the desktop, instead of excluding bario's: an exclusion list has to know every cover, including one waiting off screen for its first frame. That also keeps out an app window moved up under the menu bar, which ScreenCaptureKit composites though the screen doesn't show it.
- **It is taken on events,** when something says the desktop may have changed: a display, a Space, the appearance, wake, unlock, a new wallpaper. Then again a second later, and for as long as each one finds something new, up to ten in a row, and every `--refresh` seconds for wallpapers that change on their own. One identical to the last invalidates nothing.
- **None while the screen is locked.** The lock screen's wallpaper is a window below normal level too, so a capture would settle on it, and unlocking is announced before that window goes.
- A full screen Space has no desktop and photographs black, so a bar not shown there keeps the photograph it had.

## Window shadows

The strip under the cover is one the system draws as transparent, so the shadows windows cast up into it are erased, and the photograph can't hold them: ScreenCaptureKit draws no window shadow in a display filter, whatever its options say. Without them the bar ends in a hard edge exactly where a shadow carries on below it. So bario casts them itself, as Core Animation shadows on whatever shows the backdrop, from the window server's list of windows.

- One Gaussian per window, the key window's and the others' measured apart (the key window's reaches more than twice as far), fitted to the real screen above and beside a window's edge at once. It matches the real menu bar to under one 8-bit level.
- `contrast: auto` reads the same shadow field analytically, so an item over the dark band below a window takes the ink it needs.
- Nothing announces another app's window moving, so the list is polled: four times a second on the timer that already runs, and at the display's rate from a click or an app switch until the windows have held still. Only layer-0 windows cast, since a shadow bario invents is worse than one it leaves out.
- `shadows from="<source>"` takes a source's word on where windows are drawn over the list's, for a window manager that animates with stand-ins. The source speaks the window server's terms (`number`, `bounds`), so neither side knows the other.
- A window overlapping the strip gets its shadow with no window under it, since the photograph doesn't have the window either.

## Spaces and full screen

Neither has a public API, so both are SkyLight's, the window server's private framework, looked up at run time so nothing links against it. Without it, a bar rides its Space and never thinks it is over a full screen app.

- A bar is on every Space and slides with the desktop, as the menu bar does. `position "fixed"` holds it still in a Space of bario's own above the rest, which no collection behaviour does: every combination slid. AppKit moves a window in a Space it doesn't know of back onto the screen when a display changes, so nothing but `fit` moves a cover.
- Which displays have a full screen app is asked when the active Space changes and on the quarter-second timer, since clicking into one on another display announces nothing. A display's visible frame is no guide.
- An app zooming into full screen is drawn over every window, the bar included, before its Space is current. bario hears the window server's zoom event, by number, and takes the display from then, so the bar goes under the zoom rather than coming back over the app.
- `fullscreen "hide"` (the default), `"if-room"` or `"show"`, and while it shows over one the bar wears the mode `fullscreen`. `if-room` shows it only where the app leaves the menu bar's strip clear, which is read from System Settings' key and the menu bar's own window. Either read missing hides the bar rather than covering the app.
