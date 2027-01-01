import CoreGraphics

/// The style stage: every item and content node of one bar, with its resolved style and no
/// geometry yet.
public struct Styler: Sendable {
    public var cascade: Cascade

    public init(cascade: Cascade) {
        self.cascade = cascade
    }

    /// Which item the pointer is over, and which is being pressed; the control inside it under
    /// the pointer or the press, by its index path in the item's content; and the item a menu
    /// hangs from.
    public struct Interaction: Sendable, Hashable {
        public var hovered: String?
        public var active: String?
        public var hoveredNode: [Int]?
        public var activeNode: [Int]?
        /// The item whose menu is open, and the control in it that opened it: that control is
        /// `:open` rather than the item, when there is one.
        public var open: String?
        public var openNode: [Int]?

        public init(hovered: String? = nil, active: String? = nil, hoveredNode: [Int]? = nil,
                    activeNode: [Int]? = nil, open: String? = nil, openNode: [Int]? = nil) {
            self.hovered = hovered
            self.active = active
            self.hoveredNode = hoveredNode
            self.activeNode = activeNode
            self.open = open
            self.openNode = openNode
        }

        /// The controls under the pointer and the press, in one item's content.
        func nodes(in item: String) -> NodeInteraction {
            NodeInteraction(hovered: hovered == item ? hoveredNode : nil,
                            active: active == item ? activeNode : nil,
                            open: open == item ? openNode : nil)
        }
    }

    /// The control the pointer is over and the one being pressed, by index path in a tree; and
    /// the one whose menu or submenu is open.
    public struct NodeInteraction: Sendable, Hashable {
        public var hovered: [Int]?
        public var active: [Int]?
        public var open: [Int]?

        public init(hovered: [Int]? = nil, active: [Int]? = nil, open: [Int]? = nil) {
            self.hovered = hovered
            self.active = active
            self.open = open
        }
    }

    /// `modes` are the modes that are on: classes on the bar, and what `when` and `unless`
    /// show items by.
    public func style(bar: BarConfig, items: [ItemConfig],
                      states: [String: ModuleHost.ItemState],
                      interaction: Interaction = Interaction(),
                      modes: Set<String> = []) -> StyledBar {
        let barNode = StyleNode(type: "bar", id: nil, classes: modes, states: [])
        let barStyle = cascade.style(for: [barNode]).style
        let shown = Shown(states: states, modes: modes)

        // The notch marker is kept as a position among the items that are shown, so an
        // invisible item before it cannot move the split.
        var marker: (index: Int, mode: NotchMarker)?
        var visible: [ItemConfig] = []
        for item in items {
            if case .notch(let mode) = item.kind {
                marker = (visible.count, mode)
            } else if shown(item) {
                visible.append(item)
            }
        }
        return StyledBar(config: bar, style: barStyle,
                         starting: cascade.startingStyle(for: [barNode]),
                         leaving: cascade.leavingStyle(for: [barNode]),
                         items: siblings(visible, parentPath: [barNode], parentStyle: barStyle,
                                         shown: shown, interaction: interaction),
                         notchMarker: marker, styler: self)
    }

    /// The item again, with one more state. Overflow is the one style input only layout can
    /// know, so layout asks for it here.
    public func restyle(_ item: StyledItem, adding state: StyleState) -> StyledItem {
        var item = item
        item.states.insert(state)
        var path = item.path
        path[path.count - 1].states = item.states
        item.path = path
        item.style = itemStyle(item.config, path: path, parentStyle: item.parentStyle)
        return item
    }

    // MARK: - Items

    /// Whether an item takes part in the bar at all. One a mode leaves out is not there; an
    /// item that has never rendered has nothing to show yet, and a placeholder is exactly what
    /// the first frame waits to avoid; an item whose module says invisible is not there
    /// either, and neither is a group with nothing in it.
    struct Shown {
        var states: [String: ModuleHost.ItemState]
        var modes: Set<String>

        func callAsFunction(_ config: ItemConfig) -> Bool {
            if let mode = config.when, !modes.contains(mode) { return false }
            if let mode = config.unless, modes.contains(mode) { return false }
            switch config.kind {
            case .module:
                guard let state = states[config.name], state.rendered else { return false }
                return state.result.visible
            case .group(let children):
                return children.contains { self($0) }
            case .spacer:
                return true
            case .notch:
                return false
            }
        }
    }

    /// A run of shown siblings. `:first-child`, `:last-child`, `:only-child` and
    /// `sibling-index()` count only these, so a hidden item does not leave a hole in a group's
    /// corner radii. Spacers are the space between things, not things, so they do not count either.
    private func siblings(_ configs: [ItemConfig], parentPath: [StyleNode], parentStyle: Style,
                          shown: Shown, interaction: Interaction) -> [StyledItem] {
        let ranked = configs.indices.filter { configs[$0].kind != .spacer }
        return configs.indices.map { index in
            var structural: Set<StyleState> = []
            if index == ranked.first { structural.insert(.firstChild) }
            if index == ranked.last { structural.insert(.lastChild) }
            if ranked.count == 1, index == ranked.first { structural.insert(.onlyChild) }
            return style(configs[index], parentPath: parentPath, parentStyle: parentStyle,
                         shown: shown, interaction: interaction, structural: structural,
                         place: (ranked.firstIndex(of: index) ?? 0) + 1)
        }
    }

    private func style(_ config: ItemConfig, parentPath: [StyleNode], parentStyle: Style,
                       shown: Shown, interaction: Interaction,
                       structural: Set<StyleState>, place: Int) -> StyledItem {
        let state = shown.states[config.name]
        var itemStates = structural
        if interaction.hovered == config.name { itemStates.insert(.hover) }
        if interaction.active == config.name { itemStates.insert(.active) }
        if interaction.open == config.name, interaction.openNode == nil { itemStates.insert(.open) }
        if state?.stale == true { itemStates.insert(.stale) }
        if state?.error != nil { itemStates.insert(.error) }
        if case .module = config.kind, state?.result.content == nil { itemStates.insert(.empty) }

        var classes = Set(state?.result.classes ?? [])
        if state?.error != nil { classes.insert("error") }

        let type: String
        switch config.kind {
        case .group: type = "group"
        case .spacer, .notch: type = "spacer"
        case .module: type = "item"
        }
        let path = parentPath + [StyleNode(type: type, id: config.name, classes: classes,
                                           states: itemStates, index: place)]
        let style = itemStyle(config, path: path, parentStyle: parentStyle)
        var item = StyledItem(config: config, style: style, states: itemStates, classes: classes,
                              tooltip: state?.result.tooltip, path: path, parentStyle: parentStyle)
        // A spacer is the space between things, and has no way in or out to show.
        if !item.isSpacer {
            item.starting = cascade.startingStyle(for: path, inheriting: parentStyle, inline: inlineRules(config))
            item.leaving = cascade.leavingStyle(for: path, inheriting: parentStyle, inline: inlineRules(config))
        }

        switch config.kind {
        case .group(let children):
            item.children = siblings(children.filter { shown($0) },
                                     parentPath: path, parentStyle: style,
                                     shown: shown, interaction: interaction)
        case .module:
            let nodes = interaction.nodes(in: config.name)
            item.content = state?.result.content.map {
                styleNode($0, parentPath: path, parentStyle: style, interaction: nodes)
            }
        case .spacer, .notch:
            break
        }
        return item
    }

    private func itemStyle(_ config: ItemConfig, path: [StyleNode], parentStyle: Style) -> Style {
        cascade.style(for: path, inheriting: parentStyle, inline: inlineRules(config)).style
    }

    private func inlineRules(_ config: ItemConfig) -> [Declaration] {
        guard let style = config.style else { return [] }
        return (try? Stylesheet.parseDeclarations(style)) ?? []
    }

    // MARK: - Content

    /// `structural` is where the node sits among its siblings, so `.stacked text:last-child`
    /// reaches the second line of a column as `group item:last-child` reaches an item. A control
    /// under the pointer or the press is `:hover` or `:active`, found by `index`,
    /// its path in the tree.
    private func styleNode(_ node: Node, parentPath: [StyleNode], parentStyle: Style,
                           structural: Set<StyleState> = [], index: [Int] = [],
                           interaction: NodeInteraction = NodeInteraction()) -> SceneNode {
        var states = structural
        if node.actions.isControl {
            if interaction.hovered == index { states.insert(.hover) }
            if interaction.active == index { states.insert(.active) }
            if interaction.open == index { states.insert(.open) }
        }
        let path = parentPath + [StyleNode(type: node.typeName, id: node.id,
                                           classes: Set(node.classes), states: states,
                                           index: (index.last ?? 0) + 1)]
        let style = cascade.style(for: path, inheriting: parentStyle).style
        var styled = SceneNode(kind: node.kind, style: style, id: node.id, classes: node.classes)
        styled.actions = node.actions
        // Only a node with an `id` is the same node in the next render, so only one can come and go.
        if node.id != nil {
            styled.starting = cascade.startingStyle(for: path, inheriting: parentStyle)
            styled.leaving = cascade.leavingStyle(for: path, inheriting: parentStyle)
        }
        switch node.kind {
        case .row(let container), .column(let container):
            let count = container.children.count
            styled.children = container.children.enumerated().map { position, child in
                var structural: Set<StyleState> = []
                if position == 0 { structural.insert(.firstChild) }
                if position == count - 1 { structural.insert(.lastChild) }
                if count == 1 { structural.insert(.onlyChild) }
                return styleNode(child, parentPath: path, parentStyle: style, structural: structural,
                                 index: index + [position], interaction: interaction)
            }
        default:
            break
        }
        return styled
    }

    // MARK: - Menus

    /// An item's open menu. It is selected under its item, as
    /// `bar › group › item#name.classes › menu`, so `#wifi menu` and `#battery.charging menu`
    /// reach it; but it inherits from the bar, so a bubble's colour and sizes stay in the bubble.
    /// A submenu `depth` levels down is one more `menu` for each, so every `menu` rule reaches it
    /// and `menu menu` reaches only submenus.
    public func style(menu content: Node, of item: String, bar: BarConfig, states: [String: ModuleHost.ItemState],
                      interaction: NodeInteraction = NodeInteraction(), modes: Set<String> = [],
                      depth: Int = 0) -> StyledMenu {
        let barNode = StyleNode(type: "bar", id: nil, classes: modes, states: [])
        let barStyle = cascade.style(for: [barNode]).style
        var path = [barNode]
        // The groups the item is in, if it is on this bar; a source's is selected by its name alone.
        for ancestor in Styler.ancestry(of: item, in: bar.items) ?? [] {
            var classes = Set(states[ancestor.name]?.result.classes ?? [])
            if states[ancestor.name]?.error != nil { classes.insert("error") }
            let type = ancestor.name == item ? "item" : "group"
            path.append(StyleNode(type: type, id: ancestor.name, classes: classes,
                                  states: ancestor.name == item ? [.open] : []))
        }
        if path.count == 1 {
            path.append(StyleNode(type: "item", id: item, classes: Set(states[item]?.result.classes ?? []),
                                  states: [.open]))
        }
        for _ in 0...max(0, depth) {
            path.append(StyleNode(type: "menu", id: nil, classes: [], states: []))
        }
        let style = cascade.style(for: path, inheriting: barStyle).style
        return StyledMenu(item: item, style: style,
                          starting: cascade.startingStyle(for: path, inheriting: barStyle),
                          leaving: cascade.leavingStyle(for: path, inheriting: barStyle),
                          content: styleNode(content, parentPath: path, parentStyle: style,
                                             interaction: interaction))
    }

    /// The item called `name` and the groups it is in, outermost first.
    static func ancestry(of name: String, in items: [ItemConfig]) -> [ItemConfig]? {
        for item in items {
            if item.name == name { return [item] }
            if let inner = ancestry(of: name, in: item.children) { return [item] + inner }
        }
        return nil
    }
}

/// An open menu after the style stage: what its layout works from.
public struct StyledMenu: Sendable {
    /// Whose menu it is.
    public var item: String
    /// The `menu` element's: the window's opacity and transform, and the panel's chrome.
    public var style: Style
    /// What it comes in from and goes out to, if the stylesheet says.
    public var starting: Style?
    public var leaving: Style?
    /// The menu's tree, styled, with no frames yet.
    public var content: SceneNode
}

/// One bar after the style stage: what layout works from.
public struct StyledBar: Sendable {
    public var config: BarConfig
    public var style: Style
    /// What the bar transitions from when it comes on screen, and to when it goes off it, if
    /// the stylesheet says.
    public var starting: Style?
    public var leaving: Style?
    /// In config order, without the notch marker.
    public var items: [StyledItem]
    /// Where an explicit `notch` marker splits `items`, and on which displays.
    public var notchMarker: (index: Int, mode: NotchMarker)?
    /// The styler that produced this, for the one restyle layout needs.
    public var styler: Styler
}

/// One item after the style stage. Its content nodes carry their styles and no frames yet.
public struct StyledItem: Sendable {
    public var config: ItemConfig
    public var style: Style
    public var states: Set<StyleState>
    public var classes: Set<String>
    public var tooltip: String?
    public var content: SceneNode?
    public var children: [StyledItem] = []
    /// What it transitions from when it appears, and to when it leaves, if the stylesheet says.
    public var starting: Style?
    public var leaving: Style?
    /// What the item was cascaded from, so it can be restyled with one more state.
    var path: [StyleNode]
    var parentStyle: Style

    init(config: ItemConfig, style: Style, states: Set<StyleState>, classes: Set<String>,
         tooltip: String?, path: [StyleNode], parentStyle: Style) {
        self.config = config
        self.style = style
        self.states = states
        self.classes = classes
        self.tooltip = tooltip
        self.path = path
        self.parentStyle = parentStyle
    }

    public var isSpacer: Bool { if case .spacer = config.kind { return true } else { return false } }
    public var isGroup: Bool { if case .group = config.kind { return true } else { return false } }
}
