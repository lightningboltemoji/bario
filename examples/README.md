# Examples

Everything here runs as-is: bario assembles a `.wat` file at load, so nothing in this
directory needs a toolchain installed. The Rust versions in `../pdk/rust` are what you would
actually write; these are the same contracts with the sugar taken off.

| file | what it shows |
|---|---|
| `counter.wat` | the whole module lifecycle: `init`, `poll`, `set_timer`, `render` |
| `ring.wat` | a renderer module that registers a node type, measures it, and draws it |
| `weather/` | the design's worked example, in Rust: `http`, permissions, state, render |
| `surface/` | a native process drawing into shared IOSurfaces with Metal, shown with no copy |
| `emira/` | another program's stream as a source, a mode that takes part of the bar over, a roll, and Rust modules rendering from the source, one of them every window as its app's glyph |
| `ping/` | one source feeding several items: an app's Dock badge per item, its state as classes for the stylesheet |
| `roll/` | a Rust renderer whose node turns its text over as on a drum, animated with `request_frame()` |
| `themes/` | two stylesheets coloured from each display's wallpaper: one on its slots, one on a generated scheme |

## counter.wat

```kdl
item "ticks" module="wasm" path="~/.config/bario/modules/counter.wat" interval="1s"
```

Counts its own polls, writes the count into the state store (`bario get ticks`), asks to be
polled again a second later with `set_timer`, and renders a timer icon beside the number.

## ring.wat

```kdl
renderer "ring" path="~/.config/bario/renderers/ring.wat"
```

From then on any module's content tree may say `{"ring": {"value": 0.7}}`, including from a
shell script:

```sh
bario content cpu '{"ring": {"value": 0.7}}'
```

and it is themed entirely from the outside, by a stylesheet the renderer knows nothing about:

```css
#cpu ring  { color: system(systemGreenColor); stroke-width: 3pt; }
:root      { --track: rgba(255, 255, 255, 0.22); }
```

`draw` is called by two stages: layout calls it with `"measure": true` for the natural width,
and commit calls it for the drawing, with the node's size in a frame at 0, 0. Commit calls it
again only when the payload, the node's style or its size changes, or when the renderer called
`request_frame()` while it drew; otherwise its last drawing stays on screen, however much moves
around it. The colours it names (`currentColor`, `var(--track)`) are resolved against that
node's own style when the host rasterizes them.

## weather

```sh
rustup target add wasm32-unknown-unknown
cd weather && ./build.sh
```

```kdl
item "weather" module="wasm" path="~/.config/bario/modules/weather.wasm" interval="10m" {
  permissions "net"
  config city="Vancouver" units="metric"
}
```

Fetches through the gated `http` import and writes what it found into the store; `render`
reads the store, so a failed fetch still shows the last good reading, marked `.stale`. It
never touches the filesystem, a socket or a process — `permissions "net"` is all it asks for
and all it gets.

## surface

```kdl
item "wave" module="data" {
  content {
    raster width=80 height=20 {
      source surface="wave"
    }
  }
}
```

```sh
swift run surface-example wave 30
```

The item's content is in the config, so it survives a restart. (`bario content wave` with the
same tree as JSON does the same thing for an item that has none, until bario restarts.)

A Swift program, built from this package, that hands a running bar two IOSurfaces under the
name `wave` and then draws a moving wave into them with Metal for thirty seconds. Each frame it
draws into the surface that is not showing and sends `frame` over the socket; bario makes that
surface the node's layer contents, so nothing is copied and nothing on the bar is drawn. When it
exits, its surfaces go with it.

`SurfaceProducer` in BarioKit is the whole producing side: `next` is the surface to draw into,
`present()` says it is drawn. A producer in another language sends the same Mach message
(`bario_surfaces_hand_off` in `Sources/CBarioShim` is the reference) and the same `frame` line.

## emira

[emira](https://github.com/lightningboltemoji/emira)'s names guide in the bar: while the desktop
changes, the app name rolls away and a row of the focused strip's columns rolls in, centred
between the Apple logo and the notch, and it all rolls back 700ms after things settle. Nothing in
bario knows about emira; this is config, a stylesheet, and `names/`, a module that reads what the
source wrote. It needs an emira with `emira watch`.

```sh
rustup target add wasm32-unknown-unknown
names/build.sh          # installs ~/.config/bario/modules/emira-names.wasm
```

Then in `config.kdl`:

```kdl
// emira's desktop, a snapshot per change, under `emira` in the store. No bubble.
// `emira watch` exits at once while the daemon is down, so retry often: back within 5s of it.
source "emira" module="exec" interval="watch" max-backoff="5s" {
  command "emira" "watch"
}

// On while the desktop moves, and for 700ms after the last change or movement.
mode "guide" {
  while "emira.moving"
  changed "emira.focus" "emira.displays"
  hold "700ms"
}

bar {
  item "apple" module="text" { content { icon "apple.logo" } }
  item "app" module="front-app" format="{name}" unless="guide"
  spacer when="guide"
  // Reads `emira`, asks for no permissions; `max` keeps the 7 columns nearest focus.
  item "names" module="wasm" path="~/.config/bario/modules/emira-names.wasm" when="guide" {
    config source="emira" max=7
  }
  spacer
  notch
  // …
}
```

and in `style.css`:

```css
#app, #names {
  transition: transform 280ms ease-in-out, opacity 220ms ease-in;
}
@starting-style {
  #app, #names { transform: perspective(40pt) translateY(20pt) rotateX(-90deg); opacity: 0; }
}
#app:leaving, #names:leaving {
  transform: perspective(40pt) translateY(-20pt) rotateX(90deg); opacity: 0;
}
#names         { padding: 3pt 5pt; }
#names .column { padding: 0pt 7pt; border-radius: 12pt; }
#names .focused { background: rgba(255, 255, 255, 0.16); }
#names .app    { text-transform: lowercase; }
#names .more   { opacity: 0.5; padding: 0pt 4pt; }
```

`bario --diagnose --mode guide` prints the arrangement without emira moving anything, and
`--shot` draws it.

With no Rust toolchain, `names.jq` makes the same row from a second `emira watch`, through the
`jq` that ships with macOS; copy it to `~/.config/bario/emira/` and make the item

```kdl
  item "names" module="exec" interval="watch" when="guide" {
    command "emira watch | jq -c --unbuffered --argjson max 7 -f ~/.config/bario/emira/names.jq"
  }
```

The stylesheet is the same for both, since both draw the same tree.

`workspace/` reads the same source for a workspace's name alone, a bubble that stays through the
guide: on each display's bar, the workspace that display shows. `workspace/build.sh` installs it,
and

```kdl
  item "workspace" module="wasm" path="~/.config/bario/modules/emira-workspace.wasm" {
    config source="emira"
  }
```

It renders once, with a render of its own for each display emira lists (`displays` in the render
result; emira's display ids are bario's). The display emira's verbs act on wears `.focused`:

```css
#workspace         { opacity: 0.55; }
#workspace.focused { opacity: 1; }
```

`follow="focus"` puts the focused display's workspace on every bar instead.

With `roll=#true` it draws the name as a `roll` node (below), which turns over as emira pans:
the old name leaves by the top and the new one comes up from below for a workspace later in key
order (`1`…`9`, `0`, `a`…`z`), and the other way for an earlier one. Each display's turns when
that display pans, and another display panning leaves it still. Under `follow="focus"` it turns
only when the display now focused shows a workspace it was not showing; focus moving to a display
already showing its workspace changes the name still.

```kdl
renderer "roll" path="~/.config/bario/renderers/roll.wasm"
```

```css
/* Turn in the bubble's whole inside, clipped where the border begins. */
#workspace { padding: 0pt 12pt; }
#workspace roll { --roll-height: 21pt; }
```

`desk/` shows the whole desktop at once, with no mode: on each display's bar, every workspace with
windows there, and the one shown opened out into its windows, each its app's icon, the focused one
marked. A column's stack unwinds in place, top to bottom, and a click on a workspace switches to
it. `desk/build.sh` installs it, and

```kdl
// The front app's menu, with no bubble of its own: the focused window opens it.
source "app" module="front-app"

bar {
  // `exec` runs `emira focus-workspace` for a click; without it a click is only logged.
  item "desk" module="wasm" path="~/.config/bario/modules/emira-desk.wasm" {
    permissions "exec"
    config source="emira" menu="app" {
      icons "com.mitchellh.ghostty"="terminal"
    }
  }
}
```

`icons` puts an SF Symbol or a file in place of an app's own icon. Under the default
`icon-rendering: monochrome` an app's icon is its glyph, as the system's tinted style draws it,
so the strip reads as one colour. Each workspace, its number and each window carries an `id`, so
transitions follow them as they move, arrive and leave:

```css
#desk { padding: 0 6pt; }
#desk .ws {
  padding: 0 6pt;
  gap: 4pt;
  border-radius: 12pt;
  opacity: 0.5;
  transition: layout 240ms ease-out, background 200ms ease-out, opacity 200ms ease-out;
}
#desk .ws.shown { opacity: 1; background: rgba(255, 255, 255, 0.12); }
#desk .ws:hover { opacity: 1; background: rgba(255, 255, 255, 0.2); }
#desk .window {
  padding: 3pt;
  border-radius: 11pt;
  opacity: 0.6;
  transition: layout 240ms ease-out, background 200ms ease-out, opacity 200ms ease-out,
    transform 240ms ease-out;
}
#desk .window.focused { opacity: 1; background: rgba(255, 255, 255, 0.2); }
#desk .glyph { icon-size: 16pt; }
@starting-style { #desk .window { opacity: 0; transform: scale(0.4); } }
```

The pieces are general. `source` puts any program's stream in the store, `mode` turns a
condition into an arrangement, and `@starting-style` and `:leaving` animate whatever comes and
goes. The modules and the filter are the only parts that know emira's schema.

## roll

```sh
roll/build.sh           # installs ~/.config/bario/renderers/roll.wasm
```

A renderer for `{"roll": {"text": "2", "from": "1", "direction": "up", "since": <epoch ms>}}`: the
old text slides out of the node's box one way while the new slides in from the other, clipped to
the box, on a critically damped spring (emira's own `smooth`). The module that knows about the
change says when it was, so the renderer keeps no state: it asks for frames while the spring is
moving and draws the text still once it settles. `--roll-height` sizes the box, `--roll-stiffness`
the spring, and `--roll-advance` a character's width in ems, since a renderer cannot measure text
(0.6, every character of `ui-monospace`).

A renderer is loaded once per path: `bario reload` keeps the instance it has, so a rebuilt
`roll.wasm` is picked up when bario restarts.

## ping

[Ping](https://github.com/lightningboltemoji/Ping)'s reading of the Dock in the bar: an app's icon
beside its badge, the count or word the Dock shows, or a dot. What state the badge is in is a
class, so how it looks is the stylesheet's business. Nothing in bario reads the Dock or needs
Accessibility; Ping does, and `ping-dot-app watch` streams what it read. It needs a Ping with
`watch`.

```sh
rustup target add wasm32-unknown-unknown
ping/badge/build.sh     # installs ~/.config/bario/modules/ping-badge.wasm
```

Then in `config.kdl`, one source and an item per app:

```kdl
// Ping's reading of the Dock, under `ping`: every app's badge, and whether it was acknowledged
// or snoozed. No bubble. `watch` exits at once while Ping is down, so retry often.
source "ping" module="exec" interval="watch" max-backoff="5s" {
  command "/Applications/Ping.app/Contents/MacOS/ping-dot-app" "watch"
}

bar {
  // A group with nothing shown in it is not drawn, so it goes with the last quiet app.
  group "badges" {
    item "slack" module="wasm" path="~/.config/bario/modules/ping-badge.wasm" on-click="exec open -a Slack" {
      config app="Slack" warn=5 critical=10 hide="quiet"
    }
    item "messages" module="wasm" path="~/.config/bario/modules/ping-badge.wasm" on-click="exec open -a Messages" {
      config app="Messages" hide="quiet"
    }
  }
  // …
}
```

`app` is the title under the icon in the Dock. `warn` and `critical` are counts; `hide="clear"`
hides an app while it has no badge, and `hide="quiet"` also while Ping has it acknowledged or
snoozed. `icon` takes an SF Symbol name in place of the app's own icon, and `dot` what a bare dot
shows. The item wears one of `.clear`, `.dot`, `.count` and `.text`, `.badged` with any but the
first, and `.warn`, `.critical`, `.acknowledged`, `.snoozed`, `.absent` (not in the Dock) and
`.silent` (Ping stopped answering, so this is the last thing it said). In `style.css`:

```css
/* The app's own icon in colour while it has something to say, its glyph alone while it has not,
   and the count in red once it is worth dropping things for. */
#badges .app { icon-rendering: multicolor; icon-size: 15pt; }
#badges .clear .app { icon-rendering: monochrome; }
#badges .badge { font-weight: bold; }
#badges .warn .badge { color: rgb(255, 190, 90); }
#badges .critical .badge { color: rgb(255, 95, 85); }
#badges .acknowledged, #badges .snoozed, #badges .silent { opacity: 0.5; }
```

The icon is `{"icon": {"file": "/Applications/Slack.app"}}`, from the path Ping publishes: a file
icon naming an app draws the app's icon, as Finder does, so it follows the system's icon style, and
under `monochrome` draws its glyph, as the system's tinted style does.

Where emira's module renders one row from the whole source, this one renders one app, and each
item keeps only its own app's part of the source under its own key, so a badge on Slack does not
re-render Messages.

## dispctl

[dispctl](https://github.com/lightningboltemoji/dispctl)'s displays in a menu. Each display in
the current setup gets a row, with a check while it's on. Clicking a row switches the display,
and dispctl remembers that for the setup, as `dispctl toggle` always does. bario never switches a
display itself. A process that completes a display configuration stops seeing later display
changes, and bario's bars depend on seeing them. dispctl switches displays in its own process,
and `dispctl watch` streams what it sees. This needs a dispctl with `watch`. Nothing here needs a
module: the source writes dispctl's JSON into the store, and the menu is a template over it.

```kdl
// The current setup, a snapshot per change, under `dispctl`. No bubble.
source "dispctl" module="exec" interval="watch" max-backoff="5s" {
  command "dispctl" "watch"
}

// Only while there's more than one display to switch.
mode "multi-display" { while "dispctl.switchable" }

bar {
  item "displays" module="text" on-click="menu" when="multi-display" {
    content { icon "display.2" }
    menu {
      each "/dispctl.displays" {
        // A display dispctl would refuse to switch: no on-click, so it doesn't hover or click.
        if "locked" {
          row class="{state} locked" { icon "checkmark" class="check"; text "{name}" }
        }
        if "!locked" {
          row class="{state}" on-click="exec dispctl toggle {id}" keep-open=#true {
            icon "checkmark" class="check"; text "{name}"
          }
        }
      }
      if "!/dispctl.watchdog" {
        separator
        row on-click="exec dispctl install" { text "Install watchdog" }
      }
    }
  }
  // …
}
```

and in `style.css`:

```css
/* The built-in look shows .check only on .selected; dispctl's `state` is the row's class. */
menu .on .check { opacity: 1; }
menu .locked    { opacity: 0.5; }
```

`locked` means `dispctl toggle` would refuse the display: switching it off would leave no display
on, or it's the built-in display and the watchdog isn't running to bring it back. dispctl works
that out, not the config, so the menu never offers a click that would fail silently. Each row
gets `{id}` filled in quoted, as every slot in an action is.

A command an action runs gets `BARIO_DISPLAY`: the display its bar is on (for a menu, the bar it
hangs from), as the decimal display ID dispctl also uses. So a right-click can switch off the
display it was made on:

```kdl
  item "displays" module="text" on-click="menu" on-right-click="exec dispctl off $BARIO_DISPLAY" …
```

The ID belongs to that moment. A display can come back under another ID after a replug or a
restart, so never write a number into the config. To name a display there, use what dispctl
accepts: `internal`, `external`, or part of its name.

## themes

Two stylesheets that colour the bar from each display's wallpaper, measured by bario on every
change of wallpaper and eased in through their own transitions. Copy either to
`~/.config/bario/style.css`; each cascades over the built-in look, so it only says what it
changes.

`slots.css` uses colours really in the picture. Bubbles are a wash of its darker muted colour
with ink from `on()`, which keeps that colour's hue and reads at 4.5:1 or better, and the clock
takes the vibrant colour, or the accent when the picture has none:

```css
:root { --lead: wallpaper(vibrant, accent); }
#clock { background: var(--lead); color: on(var(--lead)); }
```

`schemes.css` generates a theme from the picture's main hue instead, light or dark as the system
is, and pairs every fill with the role made to be read on it:

```css
@scheme --pop { seed: wallpaper(seed); harmony: complementary; chroma: 1.2; }
item     { background: scheme(primary-container); color: scheme(on-primary-container); }
#battery { background: scheme(--pop tertiary-container); color: scheme(--pop on-tertiary-container); }
```

`bario palette` prints what a running bar measured on each display, and `bario palette
<image…>` what it would measure in any picture, with no bar running. `--shot` takes its palette
from its `--backdrop`, so `bario --style examples/themes/slots.css --shot out.png --backdrop
~/Pictures/some.jpg` shows a theme over a wallpaper without setting it.

## menus

What drops down from an item when it is clicked, if its `on-click` is `menu`.
`front-app`, `wifi`, `volume`, `battery` and `brightness` bring their own; `bario --shot out.png
--menu wifi` shows one without a running bar.
This one is a control centre under the Apple logo: brightness and sound as sliders, reading other
items' state with `/` and moving it with `send`, a keep-awake switch, and the Apple menu's
commands.

```kdl
source "brightness" module="brightness"

bar {
  item "apple" module="exec" interval="watch" running=#false on-click="menu" on-right-click="toggle" {
    command "exec caffeinate -d -w $PPID"
    content { icon "apple.logo" }
    menu {
      if "/brightness.has-display" {
        row { icon "sun.max.fill" class="glyph"; slider value="{/brightness.display}" on-change="send brightness set-display" }
      }
      if "/brightness.has-keyboard" {
        row { icon "light.max" class="glyph"; slider value="{/brightness.keyboard}" on-change="send brightness set-keyboard" }
      }
      row { icon "{/volume.level-icon}" class="glyph"; slider value="{/volume.fraction}" on-change="send volume set-level" }
      row class="awake" on-click="toggle" keep-open=#true {
        icon "cup.and.saucer.fill" class="glyph"; text "Keep awake"; spacer; icon "checkmark" class="check"
      }
      separator
      row on-click="exec open 'x-apple.systempreferences:com.apple.SystemProfiler.AboutExtension'" { text "About This Mac" }
      row on-click="exec open -b com.apple.systempreferences" { text "System Settings…" }
      separator
      row on-click="exec pmset sleepnow" { text "Sleep" }
      row on-click=#"exec osascript -e 'tell app "loginwindow" to «event aevtrrst»'"# { text "Restart…" }
      row on-click=#"exec osascript -e 'tell app "loginwindow" to «event aevtrsdn»'"# { text "Shut Down…" }
      separator
      row on-click="key ctrl+cmd+q" { text "Lock Screen" }
    }
  }
  spacer
  item "volume" module="volume" format="{icon}"
}
```

```css
/* Checked while caffeinate runs, which is when the item is .running. */
#apple.running menu .awake .check { opacity: 1; }

/* Bubbles in a colour of their own, and menus to match: the same tint, made solid as the bubble
   shows over the wallpaper, since a menu hangs over windows; the same border and corners. A row
   under the pointer lights from the text's own colour. */
:root {
  --tint: wallpaper(muted-dark);
  --line: color-mix(in oklch, wallpaper(muted-light) 25%, transparent);
}
bar { color: on(var(--tint)); }
item { background: color-mix(in oklch, var(--tint) 85%, transparent); border: 1.5pt var(--line); border-radius: 12pt; }
menu {
  background: color-mix(in srgb, var(--tint) 85%, wallpaper(dominant));
  border: 1.5pt var(--line);
  border-radius: 14pt;
  shadow: none;
}
menu row:hover { background: color-mix(in oklch, currentColor 16%, transparent); }
menu .separator { background: var(--line); }
```

The look is the stylesheet's: `menu` is the panel, every node in it is styled as on the bar, and
only a node with an `on-…` action hovers, so `menu row:hover` lights up controls and nothing else.
The built-in look draws a menu as one more bubble, in the bar's type and colour, so a bar that
restyles its bubbles gives `menu` the same tint, border and corners, as above. `background: glass`
is the system's Liquid Glass, for a menu that wants it.
Lists come from `each "outputs" { row on-click="output {id}" … }`, and a tree written under an
item's key as `menu` (by `exec`, `bario set` or a WASM module's `set`) is shown when the config has
none.
