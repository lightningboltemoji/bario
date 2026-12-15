# Menus

A menu is a second render of an item's state, shown as a one-item scene on a window of its own and run through the same frame as the bars, so the compositor, the animator, raster keys, `transition`, `@starting-style` and `:leaving` all work as they do on a bar. Its content is the item's `menu { … }` in the config, else a tree written under the item's key as `menu`, else the module's default. The defaults other than `front-app`'s are written in KDL in their module's source, so copying one is how to change it.

- **Only `menu` opens a menu.** A click does what its item's `on-click` says and nothing more, and moving onto another item while a menu is open switches only to items whose click is `menu`. The `menu` action runs before the module hears the click, so a busy module can't hold the menu up.
- **`menu <name>` opens another's menu,** a source's included: a module with no bubble, such as `front-app`, still has a menu for an item to open. It hangs from whatever opened it, a control rather than its whole item when a control did.
- **A closed menu costs nothing.** It renders only while open, with its reads tracked apart from its bubble's, so it can show rates the bubble never does without restyling the bubble every second. It opens on its first render, and a render with nothing in it opens nothing. A module whose `preparesMenu` is true reads fresh as its menu opens, and the first render waits for that, up to the menu budget.
- **It is styled as `menu` under its item but inherits from the bar.** The cascade matches `bar › group › item › menu`, while inherited properties come from the bar, not the bubble, so a bubble's colour and icon size stay in the bubble. Matching and inheriting are separate on purpose. Its `opacity` and `transform` are the window's.
- **It looks like the bar, not the system's menus.** The built-in look sets no font or colour of its own and dims from `currentColor`, never from the system's secondary label colours, which are unreadable on a bar restyled in light text over a dark tint. `background: glass` asks for Liquid Glass, an `NSGlassEffectView` behind the panel, since a view can't be a layer in the tree.
- **While a menu is open its bar is shut,** whatever Option says, and the item wears `:open`, or the control that opened it does in the item's place. A click outside bario, on the bar away from the item, Escape, or the item leaving closes it. The window reaches over the bar's edge for its shadow, so a press there is passed to the bar.
- A control's click closes the menu unless it or something around it says `keep-open`. A slider sends `on-change` one at a time with the newest value next, so a drag never queues a process per pixel, and shows where it was dragged until a render after the release says otherwise.

## Submenus

Any node can carry a `submenu`. Open menus are a chain, a window each, closed together. A submenu's content is taken from the root's render, so every render of the root reaches every level, and a submenu closes when its row changes, not only when it goes.

- Only the root's window is ever key, so the keys reach one place. The pointer is routed by where it is, deepest panel first, since a submenu's window overlaps its parent's edge.
- While the pointer heads for an open submenu, the rows it crosses wait a quarter of a second before taking over. Only pointer moves start or extend that wait, never frames.

## The front app's menus

`front-app`'s menu is the frontmost app's own menu bar, read through Accessibility each time it renders, off the main thread, with a short timeout for each message and a deadline for the whole read. The Apple menu is left out. Choosing an item presses it off the module's actor, since an item that opens a modal answers only when the modal ends.

Accessibility marks no Option variants, so bario guesses: an item directly after another with the same key, the same modifiers plus ⌥, and the same first five characters of title (⌘H and ⌥⌘H excepted). A variant is hidden until Option is held, then shown in its place, so rows never move. The open menu hears Option through `modifiers` in the store.

## The menu bar's other items

The cover hides every app's status item and the system's own, so `menu-extras` brings them back as a grid of their pictures. The items are each app's `AXExtrasMenuBar` children, and their pictures are cut from one photograph of the menu bar: macOS 27 draws every item into one window, and macOS 26 gives each a window of its own, which the same photograph takes. It reads only as its menu opens. bario's own item is read and pressed on the main thread, because Accessibility asked of one's own process calls straight into AppKit and pressing it from another thread traps.
