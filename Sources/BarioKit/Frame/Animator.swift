import QuartzCore

/// The present stage for one bar's scene (DESIGN.md §10). It holds the target scene and when
/// each transition started, never the scene on screen: asking it about a moment gives what
/// should be on screen then, so retargeting mid-transition eases from exactly what is showing
/// and progress is read off the clock rather than accumulated per tick.
public struct Animator {
    /// The scene layout produced last.
    public private(set) var target: Scene?
    /// Per item name, whatever is still easing toward the target.
    private var motions: [String: Motion] = [:]
    /// The bar's own style, which transitions like an item's.
    private var bar = StyleMotion()
    /// The bar is on its way off screen, easing to its `:leaving` style, which it is presented
    /// in instead of its own until it has gone or comes back.
    public private(set) var isLeaving = false
    /// Per item name, items that have left the scene and are easing to their `:leaving` style.
    private var ghosts: [String: Ghost] = [:]

    public init() {}

    struct Tween<Value> {
        var from: Value
        var start: CFTimeInterval
        var transition: Transition

        var end: CFTimeInterval { start + transition.delay + transition.duration }

        func isActive(at now: CFTimeInterval) -> Bool { now < end }

        /// Eased progress, 0 until the delay has passed and 1 from the end on.
        func progress(at now: CFTimeInterval) -> Double {
            let elapsed = now - start - transition.delay
            guard elapsed > 0 else { return 0 }
            guard transition.duration > 0, elapsed < transition.duration else { return 1 }
            return transition.easing.evaluate(elapsed / transition.duration)
        }
    }

    /// Style transitions for one item: per property, the value it started from and when.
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

        /// Start a transition for every property whose target changed and which has one.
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

    /// An item that has left: where it was on screen when it went, with its `:leaving` style as
    /// its target, and where it sat, so it is presented among the items it left. It takes no
    /// part in layout and none in hit testing, and it is gone once its transitions end.
    struct Ghost {
        var item: SceneItem
        var style: StyleMotion
        var row: Int
        var index: Int
        /// The group it was in, when that group is still there.
        var parent: String?
    }

    public func isMoving(at now: CFTimeInterval) -> Bool {
        bar.isMoving(at: now) || motions.values.contains { $0.isMoving(at: now) }
            || ghosts.values.contains { $0.style.isMoving(at: now) }
    }

    /// Point the animation at a new scene. With `animated` false, or with nothing on screen
    /// before, the scene is simply taken: a bar that is not on screen has nothing to ease from.
    public mutating func retarget(_ scene: Scene, at now: CFTimeInterval, animated: Bool = true) {
        defer { target = scene }
        guard animated, let old = target else {
            motions = [:]
            bar = StyleMotion()
            isLeaving = false
            ghosts = [:]
            return
        }

        bar.retarget(from: barStyle(of: old), to: barStyle(of: scene), at: now)
        let before = Dictionary(old.allItems.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let after = Set(scene.allItems.map(\.name))
        ghosts = ghosts.filter { $0.value.style.isMoving(at: now) }
        leave(old, keeping: after, at: now)

        var next: [String: Motion] = [:]
        for (item, layout) in Animator.layoutTransitions(of: scene) {
            // An item that was not there before is placed where it belongs rather than grown
            // out of nothing; its neighbours still slide to make room. It transitions from its
            // `@starting-style`, or from where it was on its way out.
            guard let previous = before[item.name] else {
                if let motion = arrive(item, layout: layout, at: now) { next[item.name] = motion }
                continue
            }
            var motion = motions[item.name] ?? Motion()
            motion.style.retarget(from: previous.style, to: item.style, at: now)

            if previous.frame != item.frame {
                // Content arriving for the first time is the item appearing, not resizing.
                let appearing = previous.states.contains(.empty) && !item.states.contains(.empty)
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
    }

    /// Every item, depth-first as `allItems`, with the transition that moves and resizes it: its
    /// own `transition: layout …`, or else its group's, or else the bar's. A group's items take
    /// the group's unless they name their own, so they keep to its box while it moves.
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
                // It goes from where it is on screen, mid-transition or not.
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

    /// What the bar's own style is easing to: its `:leaving` style while it goes.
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

    /// The scene as it should be on screen at `now`.
    public func presented(at now: CFTimeInterval) -> Scene? {
        guard var scene = target else { return nil }
        scene.style = bar.sample(barStyle(of: scene), at: now)
        guard !motions.isEmpty || !ghosts.isEmpty else { return scene }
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

    /// Put `item` among the children of the group called `parent`, wherever that group is.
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
        guard let motion = motions[item.name] else { return item }

        if motion.style.isMoving(at: now) {
            let target = item.style
            item.style = motion.style.sample(target, at: now)
            item.content = item.content.map { Animator.inherit($0, from: target, as: item.style) }
        }
        if let tween = motion.frame, tween.isActive(at: now) {
            item = Animator.move(item, to: Animator.sample(tween, to: item.frame, at: now))
        }
        return item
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

    /// Put an item at an in-between frame. While a bubble resizes, its content keeps the size
    /// it was measured at and stays centred in the bubble.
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
