import Foundation

/// The structure of every bar, as parsed from `config.kdl`. Looks live in the stylesheet;
/// this file is only about what exists and in what order. DESIGN.md §11.
public struct Config: Sendable, Equatable {
    public var bars: [BarConfig]
    public var renderers: [RendererConfig]
    /// Providers with no bubble: modules that write state for other items to read, and are
    /// never laid out. DESIGN.md §3.
    public var sources: [ItemConfig]
    public var modes: [ModeConfig]
    /// The source whose state says where windows are drawn when that is not where the window
    /// server has them (`shadows from="…"`), or nil to trust the window server alone.
    /// `DrawnWindow` is what it has to write.
    public var shadowSource: String?

    public init(bars: [BarConfig] = [], renderers: [RendererConfig] = [],
                sources: [ItemConfig] = [], modes: [ModeConfig] = [], shadowSource: String? = nil) {
        self.bars = bars
        self.renderers = renderers
        self.sources = sources
        self.modes = modes
        self.shadowSource = shadowSource
    }

    /// The first item or source of that name, which is the one that runs.
    public func item(named name: String) -> ItemConfig? {
        bars.lazy.flatMap(\.items).flatMap(\.flattened).first { $0.name == name }
            ?? sources.first { $0.name == name }
    }

    /// The bar a display should show: the most specific `bar` node that matches it.
    public func bar(for display: DisplayInfo) -> BarConfig? {
        bars.compactMap { bar in bar.display.score(for: display).map { (bar, $0) } }
            .max { $0.1 < $1.1 }?.0
    }

    /// `display` with its strip as tall as it has to be: over the whole menu bar, which must
    /// stay covered, and down to the bottom of the bar, which may hang past it. DESIGN.md §6.
    public func strip(on display: DisplayInfo) -> DisplayInfo {
        var display = display
        let bar = bar(for: display)?.height(on: display) ?? Double(display.menuBarHeight)
        display.stripHeight = max(display.menuBarHeight, CGFloat(bar))
        return display
    }
}

public enum DisplayFilter: Sendable, Hashable {
    case any
    case builtIn
    case external
    case named(String)

    /// How specific a match this is, or nil for no match. Higher wins.
    public func score(for display: DisplayInfo) -> Int? {
        switch self {
        case .any: return 0
        case .builtIn: return display.isBuiltIn ? 2 : nil
        case .external: return display.isBuiltIn ? nil : 2
        case .named(let name):
            return display.name.compare(name, options: .caseInsensitive) == .orderedSame ? 3 : nil
        }
    }
}

public struct BarConfig: Sendable, Equatable {
    public var display: DisplayFilter = .any
    /// The same on every display, down from the top of the screen. nil means "this display's
    /// menu bar height", which differs from display to display.
    public var height: Double?
    public var align: Align = .center
    public var hole = HoleConfig()
    public var option: OptionRole = .interact
    public var notch: NotchPolicy = .avoid
    /// `position` in the config; `position` here is where the node is in the file.
    public var placement: BarPlacement = .space
    public var fullscreen: FullscreenPolicy = .hide
    public var items: [ItemConfig] = []
    public var position: KDLPosition = .start

    public func height(on display: DisplayInfo) -> Double {
        height ?? Double(display.menuBarHeight)
    }

    /// Whether the bar fits in what a full screen app leaves clear at the top of `display`: the
    /// menu bar's strip on a notched display, where the app sits below the notch, or on any
    /// display while macOS keeps the menu bar over full screen apps (`menuBarStays`). Elsewhere
    /// the app has the whole screen. The strip is as tall as the menu bar's own window, which
    /// is where the app's top edge was measured. DESIGN.md §6.
    public func fitsAboveFullscreenApp(on display: DisplayInfo, menuBarStays: Bool) -> Bool {
        guard display.notch != nil || menuBarStays else { return false }
        return height(on: display) <= Double(display.menuBarWindowHeight ?? display.menuBarHeight)
    }

    /// Whether the bar splits around a real notch on `display`, as layout does: there is one,
    /// and the bar avoids it. Such a bar wears `notched`. DESIGN.md §6.
    public func avoidsNotch(on display: DisplayInfo) -> Bool {
        notch == .avoid && (display.notch?.width ?? 0) > 1
    }
}

/// The probe's knobs, moved into config. DESIGN.md §8.
public struct HoleConfig: Sendable, Equatable {
    public init() {}

    public var radius: Double = 40
    public var feather: Double = 0
    public var proximity: Double = 80
    public var click: HoleClick = .reveal
}

public enum HoleClick: String, Sendable, Equatable {
    /// A click in the bar uncovers everything until the pointer leaves, so menus stay usable.
    case reveal
    case none
}

/// What holding Option over a bar does, which decides what the bar is the rest of the time.
/// DESIGN.md §8.
public enum OptionRole: String, Sendable, Equatable, CaseIterable {
    /// The bar is a lens onto the real menu bar, and Option makes it bario's: the hole eases
    /// shut and the bar takes the pointer.
    case interact
    /// The other way round: the bar is bario's, and Option opens the lens and lets clicks
    /// through to the real menu bar.
    case reveal
}

public enum NotchPolicy: String, Sendable, Equatable, CaseIterable {
    case avoid
    /// Treat the display as having no notch, so only an `always` marker splits the bar.
    case ignore
}

/// What a bar does while Spaces slide: entering or leaving a full screen app, swiping between
/// desktops. DESIGN.md §6.
public enum BarPlacement: String, Sendable, Equatable, CaseIterable {
    /// On every Space, as the menu bar is, so it slides away with the desktop and comes back
    /// with it.
    case space
    /// Fixed to the screen, in a Space of its own above the rest, so it holds still while they
    /// slide past underneath. Where macOS does not offer that, it is `space`.
    case fixed
}

/// Whether a bar shows over a native full screen app. DESIGN.md §6.
public enum FullscreenPolicy: String, Sendable, Equatable, CaseIterable {
    case hide
    /// Shown only where the app leaves the bar room, so it never covers the app: beside the
    /// notch, or below a menu bar macOS keeps over full screen apps. See
    /// `BarConfig.fitsAboveFullscreenApp`.
    case ifRoom = "if-room"
    /// Shown, and wearing `fullscreen` as a class, so the stylesheet can dim it there.
    case show
}

/// When a `notch` marker splits the bar. DESIGN.md §6.
public enum NotchMarker: String, Sendable, Equatable {
    /// At the notch on a notched display and at the screen's centre on any other, so one
    /// config keeps its two halves apart on both.
    case always
    /// Only on a notched display; elsewhere the bar is one row, as if the marker were not there.
    case ifPresent = "if-present"
}

/// A named condition over the state store and time. While it holds, the bar wears its name as
/// a class and items shown `when` it appear; DESIGN.md §6.
public struct ModeConfig: Sendable, Equatable {
    public var name: String
    /// On while any of these paths holds a truthy value.
    public var whilePaths: [String] = []
    /// On when any of these paths changes value; a path's first value is not a change.
    public var changed: [String] = []
    /// How long it stays on after the last thing that turned it on, in seconds.
    public var hold: Double = 0
    public var position: KDLPosition = .start

    /// Modes bario turns on itself, which `when` and `unless` can name without a mode node,
    /// each with when it is on. They are the ones that differ from bar to bar.
    public static let builtIn: [String: String] = [
        "fullscreen": "on for a bar while a full screen app has its display",
        "notched": "on for a bar while it splits around its display's notch",
    ]

    public init(name: String, position: KDLPosition = .start) {
        self.name = name
        self.position = position
    }

    /// Every path the mode is decided from.
    public var paths: [String] { whilePaths + changed }
}

public struct RendererConfig: Sendable, Equatable {
    public var nodeType: String
    public var path: String
    public var options: JSONValue
    public var position: KDLPosition
}

/// One entry on a bar. A group is an item whose content is other items; a spacer is an empty
/// item with `grow` 1; the notch marker is where the bar splits in two.
public struct ItemConfig: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case module(String)
        case group([ItemConfig])
        case spacer
        case notch(NotchMarker)
    }

    public init(name: String, kind: Kind, position: KDLPosition = .start) {
        self.name = name
        self.kind = kind
        self.position = position
    }

    public var name: String
    public var kind: Kind
    public var format: String?
    public var priority: Int = 0
    public var sizing = Sizing()
    public var interval: Interval?
    public var actions = Actions()
    /// A one-off stylesheet body for this item, `style="color: red"`.
    public var style: String?
    /// Stay out of the layout until a provider writes something under this item's key.
    public var hiddenUntilSet = false
    /// Laid out only while this mode is on, or only while it is off. The module runs either
    /// way, so an item a mode brings in has its content ready.
    public var when: String?
    public var unless: String?
    /// A content tree written in the config: what an item shows in place of its format, and
    /// what a `data` item shows until something is pushed to it.
    public var content: Node?
    /// A content tree with slots in it, filled from the item's state on every render; what a
    /// `content` block is when any string in it names a slot.
    public var template: ContentTemplate?
    /// What drops down when the item is clicked.
    public var menu: MenuConfig?
    public var align: Align?
    /// The whole config node as JSON — what the module receives from `init(config)`. Not the
    /// menu, which is bario's to render and not the module's to read.
    public var options: JSONValue = .object([:])
    public var position: KDLPosition = .start

    public var moduleName: String? {
        if case .module(let name) = kind { return name } else { return nil }
    }

    public var children: [ItemConfig] {
        if case .group(let items) = kind { return items } else { return [] }
    }

    /// Depth-first, self first: every item that owns a state key.
    public var flattened: [ItemConfig] {
        [self] + children.flatMap(\.flattened)
    }
}

/// An item's `menu { … }`: a content tree filled from the item's state while the menu is open,
/// as `content` is filled for its bubble.
public struct MenuConfig: Sendable, Equatable {
    public var content: Node?
    public var template: ContentTemplate?
    /// Which of the item's edges the menu's lines up with: `start` (the left, as the menu bar's
    /// own menus do), `center` or `end`.
    public var align: Align = .start
    public var position: KDLPosition = .start

    public init(content: Node? = nil, template: ContentTemplate? = nil, align: Align = .start,
                position: KDLPosition = .start) {
        self.content = content
        self.template = template
        self.align = align
        self.position = position
    }

    /// The tree for this state: the content as written, or the template filled.
    public func render(_ state: StateReader) throws -> Node? {
        if let content { return content }
        return try template?.render(state)
    }

    /// A built-in module's default menu, written in KDL as a config would write it. A mistake in
    /// one is bario's, so it is said once and the module has no menu.
    public static func builtIn(_ kdl: String, for module: String) -> MenuConfig? {
        do {
            let nodes = try KDL.parse(kdl, source: "<\(module)'s menu>")
            let (content, template) = try KDLNode.menuContent(nodes, at: nodes.first?.position ?? .start)
            return MenuConfig(content: content, template: template)
        } catch {
            warn("\(module)'s built-in menu: \(error)")
            return nil
        }
    }
}

public struct Sizing: Sendable, Equatable {
    public var grow: Double = 0
    public var shrink: Double = 1
}

public enum Interval: Sendable, Equatable {
    case seconds(Double)
    /// Keep the process running and read lines as they come (waybar's continuous `exec`).
    case watch
}

public struct Actions: Sendable, Equatable {
    public init() {}

    public var click: String?
    public var rightClick: String?
    public var scroll: String?
}
