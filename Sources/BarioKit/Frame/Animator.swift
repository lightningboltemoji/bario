import QuartzCore

/// The present stage for one bar's scene. It holds the target scene and when each transition
/// started, never the scene on screen: ask it about a moment for what should be on screen then.
public struct Animator {
    public private(set) var target: Scene?
    /// Per item name, whatever is still easing toward the target.
    private var motions: [String: Motion] = [:]
    private var bar = StyleMotion()
    /// The bar is on its way off screen, easing to its `:leaving` style, which it is presented
    /// in instead of its own until it has gone or comes back.
    public private(set) var isLeaving = false
    private var ghosts: [String: Ghost] = [:]
    /// Per item, then per node `id`: the nodes still easing, and those on their way out.
    private var nodeMotions: [String: [String: Motion]] = [:]
    private var nodeGhosts: [String: [String: NodeGhost]] = [:]

    public init() {}

    struct Tween<Value> {
        var from: Value
        var start: CFTimeInterval
        var transition: Transition

        var end: CFTimeInterval { start + transition.delay + transition.duration }

        func isActive(at now: CFTimeInterval) -> Bool { now < end }

        func progress(at now: CFTimeInterval) -> Double {
            let elapsed = now - start - transition.delay
            guard elapsed > 0 else { return 0 }
            guard transition.duration > 0, elapsed < transition.duration else { return 1 }
            return transition.easing.evaluate(elapsed / transition.duration)
        }
    }

    struct StyleMotion {
        var tweens: [StyleProperty: Tween<Style>] = [:]

        func isMoving(at now: CFTimeInterval) -> Bool {
            tweens.values.contains { $0.isActive(at: now) }
        }

        func sample(_ target: Style, at now: CFTimeInterval) -> Style {
            var style = target
            for (property, tween) in tweens {
                style.blend(property, from: tween.from, t: tween.progress(at: now))
            }
            return style
        }

        /// Properties still easing toward an unchanged target carry on undisturbed.
        mutating func retarget(from old: Style, to new: Style, at now: CFTimeInterval) {
            let shown = sample(old, at: now)
            for property in StyleProperty.animatable where old.differs(in: property, from: new) {
                if let transition = new.transition(for: property.rawValue),
                   transition.duration + transition.delay > 0 {
                    tweens[property] = Tween(from: shown, start: now, transition: transition)
                } else {
                    tweens[property] = nil
                }
            }
            tweens = tweens.filter { $0.value.isActive(at: now) }
        }
    }

    struct Motion {
        var style = StyleMotion()
        var frame: Tween<CGRect>?

        func isMoving(at now: CFTimeInterval) -> Bool {
            style.isMoving(at: now) || frame?.isActive(at: now) == true
        }
    }

    /// An item that has left, as it was on screen when it went, easing to its `:leaving` style.
    /// `row`, `index` and `parent` are where it sat, so it is presented among the items it left.
    struct Ghost {
        var item: SceneItem
        var style: StyleMotion
        var row: Int
        var index: Int
        /// The group it was in, when that group is still there.
        var parent: String?
    }

    /// A node that has left an item still on the bar, as it was on screen when it went, easing to
    /// its `:leaving` style. Its frames are relative to its item's centre, and `parent` is the id
    /// of the node it was in.
    struct NodeGhost {
        var node: SceneNode
        var style: StyleMotion
        var parent: String?
    }

    public func isMoving(at now: CFTimeInterval) -> Bool {
        bar.isMoving(at: now) || motions.values.contains { $0.isMoving(at: now) }
            || ghosts.values.contains { $0.style.isMoving(at: now) }
            || nodeMotions.values.contains { $0.values.contains { $0.isMoving(at: now) } }
            || nodeGhosts.values.contains { $0.values.contains { $0.style.isMoving(at: now) } }
    }

    /// With `animated` false, or with nothing before it, the scene is simply taken: a bar that
    /// is not on screen has nothing to ease from.
    public mutating func retarget(_ scene: Scene, at now: CFTimeInterval, animated: Bool = true) {
        defer { target = scene }
        guard animated, let old = target else {
            motions = [:]
            bar = StyleMotion()
            isLeaving = false
            ghosts = [:]
            nodeMotions = [:]
            nodeGhosts = [:]
            return
        }

        bar.retarget(from: barStyle(of: old), to: barStyle(of: scene), at: now)
        let before = Dictionary(old.allItems.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let after = Set(scene.allItems.map(\.name))
        ghosts = ghosts.filter { $0.value.style.isMoving(at: now) }
        leave(old, keeping: after, at: now)

        var next: [String: Motion] = [:]
        var nextNodes: [String: [String: Motion]] = [:]
        var nextGhosts: [String: [String: NodeGhost]] = [:]
        for (item, layout) in Animator.layoutTransitions(of: scene) {
            // Placed where it belongs rather than grown out of nothing.
            guard let previous = before[item.name] else {
                if let motion = arrive(item, layout: layout, at: now) { next[item.name] = motion }
                continue
            }
            var motion = motions[item.name] ?? Motion()
            motion.style.retarget(from: previous.style, to: item.style, at: now)
            // Content arriving for the first time is the item appearing, not resizing, and not
            // its nodes arriving.
            let appearing = previous.states.contains(.empty) && !item.states.contains(.empty)
            if !appearing {
                let (nodes, leaving) = retargetNodes(of: item, from: previous, at: now)
                if !nodes.isEmpty { nextNodes[item.name] = nodes }
                if !leaving.isEmpty { nextGhosts[item.name] = leaving }
            }

            if previous.frame != item.frame {
                if let layout, layout.duration + layout.delay > 0, !appearing {
                    let shown = motion.frame.map { Animator.sample($0, to: previous.frame, at: now) }
                        ?? previous.frame
                    motion.frame = Tween(from: shown, start: now, transition: layout)
                } else {
                    motion.frame = nil
                }
            } else if motion.frame?.isActive(at: now) == false {
                motion.frame = nil
            }
            if motion.isMoving(at: now) { next[item.name] = motion }
        }
        motions = next
        nodeMotions = nextNodes
        nodeGhosts = nextGhosts
    }

    // MARK: - Nodes

    /// The nodes in `item` that are still easing, and those on their way out, by `id`: the same
    /// node in the next scene, as it is the same layer. A node's frame eases relative to its
    /// item's centre, where `move` keeps content while the item resizes, so the two compose.
    private func retargetNodes(of item: SceneItem, from previous: SceneItem,
                               at now: CFTimeInterval) -> ([String: Motion], [String: NodeGhost]) {
        let old = Animator.identified(previous.content)
        let new = Animator.identified(item.content)
        let moving = nodeMotions[item.name] ?? [:]
        var returning = nodeGhosts[item.name] ?? [:]
        var motions: [String: Motion] = [:]

        // What is on screen: a node in a container still easing is where that has carried it.
        let presented = Animator.identified(presentNodes(of: previous, at: now).content)
        func shown(_ id: String, or frame: CGRect) -> CGRect {
            presented[id].map { Animator.relative($0.node.frame, to: previous.frame) } ?? frame
        }
        func moves(_ id: String) -> Bool {
            guard let was = old[id]?.node, let node = new[id]?.node else { return false }
            return Animator.relative(was.frame, to: previous.frame) != Animator.relative(node.frame, to: item.frame)
        }

        for (id, entry) in new {
            let node = entry.node
            let target = Animator.relative(node.frame, to: item.frame)
            var motion = moving[id] ?? Motion()
            if let was = old[id]?.node {
                motion.style.retarget(from: was.style, to: node.style, at: now)
                // A node whose container sets off while it stays put eases too, from its place to
                // the same place, or the container would carry it off and back.
                let isCarried = motion.frame?.isActive(at: now) != true && entry.ancestors.contains(where: moves)
                if moves(id) || isCarried {
                    if let layout = node.style.layoutTransition, layout.duration + layout.delay > 0 {
                        let from = shown(id, or: Animator.relative(was.frame, to: previous.frame))
                        motion.frame = Tween(from: from, start: now, transition: layout)
                    } else {
                        motion.frame = nil
                    }
                } else if motion.frame?.isActive(at: now) == false {
                    motion.frame = nil
                }
            } else if let ghost = returning.removeValue(forKey: id) {
                // Back before it had gone: it turns round from wherever it has got to.
                motion = Motion(style: ghost.style)
                motion.style.retarget(from: ghost.node.style, to: node.style, at: now)
                if let layout = node.style.layoutTransition, layout.duration + layout.delay > 0,
                   ghost.node.frame != target {
                    motion.frame = Tween(from: ghost.node.frame, start: now, transition: layout)
                }
            } else {
                motion = Motion()
                if let starting = node.starting { motion.style.retarget(from: starting, to: node.style, at: now) }
            }
            if motion.isMoving(at: now) { motions[id] = motion }
        }

        // A node goes with whatever it is in: only the outermost of those that went leaves.
        var ghosts = returning.filter { $0.value.style.isMoving(at: now) }
        for (id, entry) in old where new[id] == nil && entry.ancestors.allSatisfy({ new[$0] != nil }) {
            guard let leaving = entry.node.leaving else { continue }
            var style = moving[id]?.style ?? StyleMotion()
            style.retarget(from: entry.node.style, to: leaving, at: now)
            guard style.isMoving(at: now) else { continue }
            let from = shown(id, or: Animator.relative(entry.node.frame, to: previous.frame))
            var ghost = Animator.offset(entry.node, by: CGSize(width: from.minX - entry.node.frame.minX,
                                                                height: from.minY - entry.node.frame.minY))
            ghost.style = leaving
            ghosts[id] = NodeGhost(node: ghost, style: style, parent: entry.ancestors.last)
        }
        return (motions, ghosts)
    }

    /// Each node with an `id`, the first of each as the compositor counts them, with the ids of
    /// the nodes around it, outermost first.
    static func identified(_ root: SceneNode?) -> [String: (node: SceneNode, ancestors: [String])] {
        var found: [String: (node: SceneNode, ancestors: [String])] = [:]
        func visit(_ node: SceneNode, _ ancestors: [String]) {
            var inside = ancestors
            if let id = node.id, found[id] == nil {
                found[id] = (node, ancestors)
                inside.append(id)
            }
            for child in node.children { visit(child, inside) }
        }
        if let root { visit(root, []) }
        return found
    }

    /// `frame` relative to the centre of `item`'s.
    static func relative(_ frame: CGRect, to item: CGRect) -> CGRect {
        frame.offsetBy(dx: -item.midX, dy: -item.midY)
    }

    /// `item`'s content with its easing nodes where they are now, and those on their way out
    /// put back where they were, after the nodes that stayed so no index path moves.
    private func presentNodes(of item: SceneItem, at now: CFTimeInterval) -> SceneItem {
        let motions = nodeMotions[item.name] ?? [:]
        let ghosts = (nodeGhosts[item.name] ?? [:]).filter { $0.value.style.isMoving(at: now) }
        guard var content = item.content, !motions.isEmpty || !ghosts.isEmpty else { return item }
        let centre = CGSize(width: item.frame.midX, height: item.frame.midY)
        var seen: Set<String> = []

        func visit(_ node: SceneNode, shift: CGSize, align: Align) -> SceneNode {
            var node = node
            let target = node.frame
            node.frame = target.offsetBy(dx: shift.width, dy: shift.height)
            var inner = shift
            var align = align
            switch node.kind {
            case .row(let container), .column(let container): align = container.align ?? align
            default: break
            }
            if let id = node.id, seen.insert(id).inserted, let motion = motions[id] {
                if motion.style.isMoving(at: now) {
                    let goal = node.style
                    node.style = motion.style.sample(goal, at: now)
                    node.children = node.children.map { Animator.inherit($0, from: goal, as: node.style) }
                }
                // One whose tween is over keeps to its own place, whatever it is in still does.
                if let tween = motion.frame {
                    let goal = Animator.relative(target, to: item.frame)
                    node.frame = Animator.sample(tween, to: goal, at: now)
                        .offsetBy(dx: centre.width, dy: centre.height)
                    inner = Animator.carry(node.kind, align: align, from: target, to: node.frame)
                }
            }
            node.children = node.children.map { visit($0, shift: inner, align: align) }
            return node
        }
        content = visit(content, shift: .zero, align: .center)

        for ghost in ghosts.sorted(by: { $0.key < $1.key }).map(\.value) {
            var node = Animator.offset(ghost.node, by: centre)
            node.style = ghost.style.sample(ghost.node.style, at: now)
            node.children = node.children.map { Animator.inherit($0, from: ghost.node.style, as: node.style) }
            node.isLeaving = true
            Animator.append(node, into: ghost.parent, in: &content)
        }
        var item = item
        item.content = content
        return item
    }

    /// How far a container easing its frame carries the nodes in it: as far as the edge, or the
    /// middle, that layout places them from has gone.
    private static func carry(_ kind: NodeKind, align: Align, from target: CGRect, to frame: CGRect) -> CGSize {
        let (left, middle, right) = (frame.minX - target.minX, frame.midX - target.midX, frame.maxX - target.maxX)
        let (bottom, centre, top) = (frame.minY - target.minY, frame.midY - target.midY, frame.maxY - target.maxY)
        if case .column = kind {
            switch align {
            case .start, .stretch: return CGSize(width: left, height: top)
            case .end: return CGSize(width: right, height: top)
            case .center, .baseline: return CGSize(width: middle, height: top)
            }
        }
        switch align {
        case .start: return CGSize(width: left, height: top)
        case .end: return CGSize(width: left, height: bottom)
        case .center, .baseline, .stretch: return CGSize(width: left, height: centre)
        }
    }

    /// `node` as the last child of the node with id `parent`, or of the root without one. Nowhere,
    /// when there is no such node or it holds no children.
    private static func append(_ node: SceneNode, into parent: String?, in root: inout SceneNode) {
        var placed = false
        func visit(_ candidate: inout SceneNode) {
            guard !placed else { return }
            if parent == nil || candidate.id == parent {
                placed = true
                switch candidate.kind {
                case .row, .column: candidate.children.append(node)
                default: break
                }
                return
            }
            for index in candidate.children.indices { visit(&candidate.children[index]) }
        }
        visit(&root)
    }

    /// Every item, depth-first as `allItems`, with the transition that moves and resizes it: its
    /// own `transition: layout …`, else its group's, so it keeps to the group's box while that
    /// moves, else the bar's.
    static func layoutTransitions(of scene: Scene) -> [(item: SceneItem, layout: Transition?)] {
        func visit(_ items: [SceneItem], _ inherited: Transition?) -> [(item: SceneItem, layout: Transition?)] {
            items.flatMap { item -> [(item: SceneItem, layout: Transition?)] in
                let layout = item.style.layoutTransition ?? inherited
                return [(item, layout)] + visit(item.children, layout)
            }
        }
        return visit(scene.items, scene.style.layoutTransition)
    }

    /// Ghosts for the items of `old` that are not in the next scene and have somewhere to go:
    /// a `:leaving` style with a transition to it. A group goes as one, its items with it.
    private mutating func leave(_ old: Scene, keeping after: Set<String>, at now: CFTimeInterval) {
        func visit(_ items: [SceneItem], row: Int, parent: String?) {
            for (index, item) in items.enumerated() {
                guard !after.contains(item.name) else {
                    visit(item.children, row: row, parent: item.name)
                    continue
                }
                guard item.kind != .spacer, let leaving = item.leaving else { continue }
                let shown = present(item, at: now)
                var style = motions[item.name]?.style ?? StyleMotion()
                style.retarget(from: item.style, to: leaving, at: now)
                guard style.isMoving(at: now) else { continue }
                var ghost = shown
                ghost.style = leaving
                ghost.states.insert(.leaving)
                ghosts[item.name] = Ghost(item: ghost, style: style, row: row, index: index, parent: parent)
            }
        }
        for (row, items) in old.rows.map(\.items).enumerated() { visit(items, row: row, parent: nil) }
    }

    // MARK: - The bar coming and going

    /// The bar comes on screen: back from wherever it had got to on its way off, or from its
    /// `@starting-style`, or, with neither, as it is. Returns whether its style changed.
    @discardableResult
    public mutating func arrive(at now: CFTimeInterval) -> Bool {
        guard let target else { return false }
        if isLeaving {
            bar.retarget(from: barStyle(of: target), to: target.style, at: now)
            isLeaving = false
            return true
        }
        guard let starting = target.starting else { return false }
        bar = StyleMotion()
        bar.retarget(from: starting, to: target.style, at: now)
        return true
    }

    /// The bar goes off screen, easing to its `:leaving` style from wherever it is. Returns
    /// whether its style changed.
    @discardableResult
    public mutating func leave(at now: CFTimeInterval) -> Bool {
        guard !isLeaving, let target, let leaving = target.leaving else { return false }
        bar.retarget(from: target.style, to: leaving, at: now)
        isLeaving = true
        return true
    }

    /// Whether the bar is still easing to its `:leaving` style, and so still has to be on
    /// screen. With no transition to it, it never was.
    public func isOnItsWayOut(at now: CFTimeInterval) -> Bool {
        isLeaving && bar.isMoving(at: now)
    }

    /// The bar went off screen. Whatever it was easing to, it is not there to ease, and it
    /// comes back from its `@starting-style`.
    public mutating func gone() {
        bar = StyleMotion()
        isLeaving = false
    }

    private func barStyle(of scene: Scene) -> Style {
        isLeaving ? scene.leaving ?? scene.style : scene.style
    }

    /// The motion an item that was not in the last scene starts with, if any.
    private mutating func arrive(_ item: SceneItem, layout: Transition?, at now: CFTimeInterval) -> Motion? {
        var motion = Motion()
        if let ghost = ghosts.removeValue(forKey: item.name) {
            // Back before it had gone: it turns round from wherever it has got to.
            motion.style = ghost.style
            motion.style.retarget(from: ghost.item.style, to: item.style, at: now)
            if let layout, layout.duration + layout.delay > 0, ghost.item.frame != item.frame {
                motion.frame = Tween(from: ghost.item.frame, start: now, transition: layout)
            }
        } else if let starting = item.starting {
            motion.style.retarget(from: starting, to: item.style, at: now)
        }
        return motion.isMoving(at: now) ? motion : nil
    }

    public func presented(at now: CFTimeInterval) -> Scene? {
        guard var scene = target else { return nil }
        scene.style = bar.sample(barStyle(of: scene), at: now)
        guard !motions.isEmpty || !ghosts.isEmpty || !nodeMotions.isEmpty || !nodeGhosts.isEmpty else { return scene }
        scene.rows = scene.rows.map { row in
            var row = row
            row.items = row.items.map { present($0, at: now) }
            return row
        }
        for ghost in ghosts.values.sorted(by: { $0.item.name < $1.item.name })
        where ghost.style.isMoving(at: now) && !scene.rows.isEmpty {
            var item = ghost.item
            item.style = ghost.style.sample(ghost.item.style, at: now)
            item.content = item.content.map { Animator.inherit($0, from: ghost.item.style, as: item.style) }
            let row = min(ghost.row, scene.rows.count - 1)
            if let parent = ghost.parent,
               Animator.insert(item, at: ghost.index, into: parent, in: &scene.rows[row].items) {
                continue
            }
            scene.rows[row].items.insert(item, at: min(ghost.index, scene.rows[row].items.count))
        }
        return scene
    }

    private static func insert(_ item: SceneItem, at index: Int, into parent: String,
                               in items: inout [SceneItem]) -> Bool {
        for position in items.indices {
            if items[position].name == parent {
                items[position].children.insert(item, at: min(index, items[position].children.count))
                return true
            }
            if insert(item, at: index, into: parent, in: &items[position].children) { return true }
        }
        return false
    }

    private func present(_ item: SceneItem, at now: CFTimeInterval) -> SceneItem {
        var item = item
        // The items in a group follow their own rectangles, which already include the group's
        // movement, so a group never moves its children itself.
        item.children = item.children.map { present($0, at: now) }
        if let motion = motions[item.name] {
            if motion.style.isMoving(at: now) {
                let target = item.style
                item.style = motion.style.sample(target, at: now)
                item.content = item.content.map { Animator.inherit($0, from: target, as: item.style) }
            }
            if let tween = motion.frame, tween.isActive(at: now) {
                item = Animator.move(item, to: Animator.sample(tween, to: item.frame, at: now))
            }
        }
        return presentNodes(of: item, at: now)
    }

    /// Where a moving frame is at `now`. Over when its time is, not when its eased progress
    /// first reaches 1: an easing that overshoots carries the frame past its place and back.
    static func sample(_ tween: Tween<CGRect>, to target: CGRect, at now: CFTimeInterval) -> CGRect {
        guard tween.isActive(at: now) else { return target }
        let t = tween.progress(at: now)
        return CGRect(x: lerp(tween.from.minX, target.minX, t),
                      y: lerp(tween.from.minY, target.minY, t),
                      width: max(0, lerp(tween.from.width, target.width, t)),
                      height: max(0, lerp(tween.from.height, target.height, t)))
    }

    /// Content inherits from its item, so an item's colour easing has to reach the text that
    /// took its colour from the item. A node that set its own value keeps it.
    static func inherit(_ node: SceneNode, from target: Style, as shown: Style) -> SceneNode {
        var node = node
        for property in StyleProperty.animatable where property.isInherited {
            if !node.style.differs(in: property, from: target) {
                node.style.take(property, from: shown)
            }
        }
        node.children = node.children.map { inherit($0, from: target, as: shown) }
        return node
    }

    /// The content keeps the size it was measured at, centred in the new frame.
    static func move(_ item: SceneItem, to frame: CGRect) -> SceneItem {
        guard frame != item.frame else { return item }
        var item = item
        let delta = CGSize(width: frame.midX - item.frame.midX, height: frame.midY - item.frame.midY)
        item.frame = frame
        item.content = item.content.map { offset($0, by: delta) }
        return item
    }

    static func offset(_ node: SceneNode, by delta: CGSize) -> SceneNode {
        var node = node
        node.frame = node.frame.offsetBy(dx: delta.width, dy: delta.height)
        node.children = node.children.map { offset($0, by: delta) }
        return node
    }
}
