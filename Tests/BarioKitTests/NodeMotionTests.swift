import AppKit
import Testing
@testable import BarioKit

@Suite("Nodes in motion")
@MainActor
struct NodeMotionTests {
    static let fade = "text { opacity: 1; transition: opacity 100ms linear }\n"

    /// One item whose content is whatever the test renders, on screen and settled.
    func started(_ first: String, css: String) async throws -> Harness {
        ModuleRegistry.register("render-test") { _ in RenderModule() }
        let h = try Harness(#"item "a" module="render-test""#, css: css)
        try await render(h, first)
        await h.start()
        h.loop.setBackdrop(EnterExitTests.checker, for: 1)
        await h.settle()
        #expect(h.surface.visible)
        return h
    }

    func render(_ h: Harness, _ content: String) async throws {
        await h.host.store.merge(.object(["render": .object(["content": try JSONValue(parsing: content)])]), at: "a")
        await h.settle()
    }

    var item: (Harness) -> SceneItem? {
        { $0.surface.presentations.last?.scene.allItems.first { $0.name == "a" } }
    }

    func node(_ h: Harness, _ id: String) -> SceneNode? {
        item(h)?.content?.selfAndDescendants.first { $0.id == id }
    }

    /// Where a node is from its item's centre, which is what its frame eases relative to.
    func offset(_ h: Harness, _ id: String) -> Double? {
        guard let item = item(h), let node = node(h, id) else { return nil }
        return node.frame.minX - item.frame.midX
    }

    func tick(_ h: Harness, _ seconds: Double) {
        h.scheduler.advance(by: seconds)
        h.scheduler.run()
    }

    @Test("a node with an id eases its style from one render to the next, and one without snaps")
    func style() async throws {
        let h = try await started(#"{"row": [{"text": "a", "id": "x"}, {"text": "b"}]}"#,
                                  css: NodeMotionTests.fade + "text.off { opacity: 0 }")
        try await render(h, #"{"row": [{"text": "a", "id": "x", "class": "off"}, {"text": "b", "class": "off"}]}"#)
        #expect(node(h, "x")?.style.opacity == 1)
        #expect(item(h)?.content?.children[1].style.opacity == 0)

        tick(h, 0.05)
        #expect(abs((node(h, "x")?.style.opacity ?? 0) - 0.5) < 0.01)
        tick(h, 0.06)
        #expect(node(h, "x")?.style.opacity == 0)
        #expect(h.scheduler.pending == nil, "and frames stop")
    }

    @Test("a node's frame eases with its own layout transition, from its item's centre")
    func layout() async throws {
        let h = try await started(#"{"row": [{"text": "aa", "id": "a"}, {"text": "b", "id": "b"}]}"#,
                                  css: "#b { transition: layout 100ms linear }")
        let before = try #require(offset(h, "b"))
        try await render(h, #"{"row": [{"text": "aaaaaa", "id": "a"}, {"text": "b", "id": "b"}]}"#)
        tick(h, 0.05)
        let halfway = try #require(offset(h, "b"))
        tick(h, 0.06)
        let after = try #require(offset(h, "b"))
        #expect(after != before)
        #expect(abs(halfway - (before + after) / 2) < 0.5)
        #expect(h.scheduler.pending == nil)
    }

    @Test("a node that arrives in an item already there transitions from its @starting-style")
    func arrives() async throws {
        let both = #"{"row": [{"text": "a", "id": "a"}, {"text": "c", "id": "c"}]}"#
        let h = try await started(both, css: NodeMotionTests.fade + "@starting-style { #c { opacity: 0 } }")
        #expect(node(h, "c")?.style.opacity == 1, "not with its item's first content")

        try await render(h, #"{"row": [{"text": "a", "id": "a"}]}"#)
        #expect(node(h, "c") == nil, "without a :leaving style it goes at once")
        try await render(h, both)
        #expect(node(h, "c")?.style.opacity == 0)
        tick(h, 0.05)
        #expect(abs((node(h, "c")?.style.opacity ?? 0) - 0.5) < 0.01)
    }

    @Test("a node that leaves eases to :leaving where it was, after the rest and out of reach")
    func leaves() async throws {
        let h = try await started(#"{"row": [{"text": "c", "id": "c", "on-click": "hello"}, {"text": "a", "id": "a"}]}"#,
                                  css: NodeMotionTests.fade + "#c:leaving { opacity: 0 }")
        let was = try #require(offset(h, "c"))
        try await render(h, #"{"row": [{"text": "a", "id": "a"}]}"#)

        let ghost = try #require(node(h, "c"))
        #expect(ghost.isLeaving)
        #expect(ghost.style.opacity == 1)
        #expect(offset(h, "c") == was, "it goes from where it was")
        #expect(item(h)?.content?.children.map(\.id) == ["a", "c"], "after the node that stayed, so its path holds")
        #expect(item(h)?.content?.control(at: CGPoint(x: ghost.frame.midX, y: ghost.frame.midY)) == nil)

        tick(h, 0.05)
        #expect(abs((node(h, "c")?.style.opacity ?? 0) - 0.5) < 0.01)
        tick(h, 0.06)
        #expect(node(h, "c") == nil)
        #expect(h.scheduler.pending == nil)
    }

    @Test("a node goes with the node it is in")
    func leavesInside() async throws {
        let h = try await started(#"{"row": [{"row": [{"text": "x", "id": "x"}], "id": "g"}, {"text": "a", "id": "a"}]}"#,
                                  css: NodeMotionTests.fade + "#g:leaving, #x:leaving { opacity: 0 } row { transition: opacity 100ms linear }")
        try await render(h, #"{"row": [{"text": "a", "id": "a"}]}"#)
        let nodes = item(h)?.content?.selfAndDescendants ?? []
        #expect(nodes.filter { $0.id == "g" }.count == 1)
        #expect(nodes.filter { $0.id == "x" }.count == 1, "inside its ghost, not a ghost of its own")
    }

    @Test("a node that moves into another keeps its identity, and eases across")
    func moves() async throws {
        let h = try await started(
            #"{"row": [{"row": [{"text": "m", "id": "m"}], "id": "p"}, {"row": [{"text": "qq"}], "id": "q"}]}"#,
            css: "#m { transition: layout 100ms linear }")
        let before = try #require(offset(h, "m"))
        try await render(h, #"{"row": [{"row": [], "id": "p"}, {"row": [{"text": "qq"}, {"text": "m", "id": "m"}], "id": "q"}]}"#)
        tick(h, 0.05)
        let halfway = try #require(offset(h, "m"))
        tick(h, 0.06)
        let after = try #require(offset(h, "m"))
        #expect(after > before)
        #expect(abs(halfway - (before + after) / 2) < 0.5)
    }

    /// A box that eases its frame, 10pt bigger all round when it is `big`.
    static let box = "#p { transition: layout 100ms linear } #p.big { padding: 10pt 10pt }\n"

    func boxed(_ inside: String, big: Bool, align: String = "center") -> String {
        """
        {"row": [{"row": {"align": "\(align)", "children": [\(inside)]}, "id": "p", "class": "\(big ? "big" : "")"}]}
        """
    }

    @Test("a node with a layout transition holds its place while what it is in eases around it")
    func holds() async throws {
        // What p gives up q takes, so the item is as wide, and x is 5pt into it, either way.
        let css = """
        #p, #q, #x { transition: layout 100ms linear }
        #p.big { padding: 5pt 35pt 5pt 5pt } #p { margin: 0 0 0 5pt } #p.big { margin: 0 }
        #q { width: 45pt } #q.small { width: 10pt }
        """
        func content(big: Bool) -> String {
            """
            {"row": [{"row": [{"text": "x", "id": "x"}], "id": "p", "class": "\(big ? "big" : "")"},
                     {"row": [], "id": "q", "class": "\(big ? "small" : "")"}]}
            """
        }
        let h = try await started(content(big: true), css: css)
        let rest = try #require(node(h, "x")?.frame)
        let wide = try #require(node(h, "p")?.frame.width)
        try await render(h, content(big: false))
        #expect(node(h, "x")?.frame == rest)
        tick(h, 0.05)
        #expect(node(h, "x")?.frame == rest)
        #expect(try #require(node(h, "p")?.frame.width) < wide)
        tick(h, 0.06)
        #expect(node(h, "x")?.frame == rest)
        #expect(h.scheduler.pending == nil)
    }

    @Test("a node done easing before what it is in stays where it got to")
    func holdsAfter() async throws {
        let css = NodeMotionTests.box + "#x { transition: layout 40ms linear }"
        let x = #"{"text": "x", "id": "x"}"#
        let h = try await started(#"{"row": [{"row": [\#(x)], "id": "p"}, {"text": "bbbb"}]}"#, css: css)
        try await render(h, #"{"row": [{"row": [{"text": "aaaa"}, \#(x)], "id": "p"}, {"text": "bbbb"}]}"#)
        tick(h, 0.05)
        let reached = try #require(offset(h, "x"))
        tick(h, 0.06)
        #expect(offset(h, "x") == reached)
    }

    @Test("a container easing its frame carries its nodes from where its align puts them",
          arguments: ["start", "center", "end"])
    func carries(align: String) async throws {
        let css = NodeMotionTests.box + "#x { margin: 2pt }"
        let h = try await started(boxed("", big: true), css: css)
        try await render(h, boxed(#"{"text": "x"}"#, big: false, align: align))
        for _ in 0..<2 {
            let box = try #require(node(h, "p")?.frame)
            let inside = try #require(node(h, "p")?.children.first?.frame)
            let (above, below) = (Double(box.maxY - inside.maxY), Double(inside.minY - box.minY))
            switch align {
            case "start": #expect(abs(above) < 0.01)
            case "end": #expect(abs(below) < 0.01)
            default: #expect(abs(above - below) < 0.01)
            }
            #expect(abs(Double(inside.minX - box.minX)) < 0.01, "a row is filled from its start")
            tick(h, 0.05)
        }
    }

    @Test("a column easing its frame carries its nodes from its top")
    func carriesColumn() async throws {
        let h = try await started(#"{"column": [{"text": "a"}], "id": "p"}"#, css: NodeMotionTests.box)
        try await render(h, #"{"column": [{"text": "a"}, {"text": "b"}, {"text": "c"}], "id": "p"}"#)
        let box = try #require(node(h, "p"))
        let first = try #require(box.children.first)
        #expect(abs(Double(box.frame.maxY - first.frame.maxY)) < 0.01)
    }
}
