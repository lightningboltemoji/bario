# Config

What the bar holds and how it behaves is `config.kdl`; how it looks is `style.css`. Two files, as waybar has them, because the audience knows CSS and a config language is a bad place to write a stylesheet. Both are looked for in `~/.config/bario/`, then `~/Library/Application Support/bario/`. `BARIO_CONFIG_DIR` replaces both places and `BARIO_CONFIG` names the config alone. With no config file a built-in default runs, so a first launch shows a bar.

- **Every length about looks is the stylesheet's.** A padding, gap or width in the config would beat the cascade and switch off `transition`, `:hover`, `@media` and themes, so the loader refuses one and names the CSS rule to write instead.
- **KDL 2.0, read by our own parser,** so positions survive from the tokenizer to the typed model. One deviation: bare `true`, `false` and `null` mean `#true`, `#false` and `#null`.
- **A module's options reach it as JSON**, through one mapping, the same bytes a WASM module's `init` gets: properties become keys, child nodes become keys (repeated ones an array), and arguments become `args`, unless the node has nothing else, when it is its one argument or the list of them (`low 20` is `20`). Known keys are lifted into typed fields and checked. An option bario doesn't know belongs to the module and isn't an error.
- **Content in the config is the JSON content tree written as KDL,** decoded by the same `Node` decoder: a node's name is its kind, one argument its value, properties and children its fields, a row's children its children. A canvas's children are its ops, in order, which the general mapping would lose. A string with a `{slot}` makes the block a template, filled from state at every render; `{{` is a literal brace in any content.
- **`bar display="…"`** filters by display, and the most specific match wins: a name, then built-in or external, then none.
- **`wallpaper` and `modifiers`** are bario's own keys in the store, so no item or source may take either name, and a source may not take an item's.

## Reload

A save to either file, `SIGHUP`, the socket's `reload` and the menu bar item take one path. The watcher watches each file's directory as well as the file, since editors replace a file rather than write into it, and a save is one reload however many writes it took. A config or stylesheet that fails keeps the last good one running and shows the error as a bubble at the start of every bar, an ordinary item styled as `item.error`. A config that loads restarts only the modules whose module or options changed, and a restarted item keeps what it showed until its new module renders.
