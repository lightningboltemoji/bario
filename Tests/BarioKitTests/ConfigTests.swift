import CoreGraphics
import Foundation
import Testing
@testable import BarioKit

@Suite("Config")
struct ConfigTests {
    func message(_ text: String) -> String {
        do {
            _ = try ConfigLoader.parse(text)
            return "parsed, but should not have"
        } catch {
            return "\(error)"
        }
    }

    @Test("the built-in default config is valid")
    func defaultConfig() throws {
        let config = try ConfigLoader.parse(defaultConfigKDL)
        #expect(config.bars.count == 1)
        let bar = config.bars[0]
        #expect(bar.hole.radius == 40)
        #expect(bar.items.map(\.name) == ["app", "spacer-2", "notch-3", "spacer-4", "clock", "status"])
        #expect(bar.items[0].priority == 10)
        #expect(bar.items[1].sizing.grow == 1)
        #expect(bar.items[2].kind == .notch(.always))
    }

    @Test("the design document's example config loads")
    func designExample() throws {
        let config = try ConfigLoader.parse("""
        bar {
          hole radius=40 feather=0 proximity=80 click="reveal"
          item "app" module="front-app" priority=10 format="{name}"
          item "spaces" module="exec" interval="watch" {
            command "aerospace" "list-workspaces"
          }
          spacer
          notch
          spacer
          item "clock" module="clock" format="EEE d MMM  HH:mm" priority=10
          group "status" {
            item "wifi" module="wifi" format="{icon}"
            item "battery" module="battery" format="{icon} {pct}%" { low 20 }
            item "volume" module="volume" format="{icon}" on-scroll="adjust" on-click="toggle-mute"
          }
          item "weather" module="wasm" path="~/.config/bario/modules/weather.wasm" interval="10m" {
            permissions "net"
            config city="Vancouver" units="metric"
          }
          item "ci" module="data" format="{icon} {status}" hidden-until-set=true
        }
        renderer "ring" path="~/.config/bario/renderers/ring.wasm"
        """)

        let bar = config.bars[0]
        #expect(bar.items.map(\.name) == ["app", "spaces", "spacer-3", "notch-4", "spacer-5",
                                          "clock", "status", "weather", "ci"])
        #expect(bar.items[1].interval == .watch)
        #expect(bar.items[1].options["command"]?.arrayValue?.count == 2)
        #expect(bar.items[5].format == "EEE d MMM  HH:mm")

        let status = bar.items[6]
        #expect(status.children.map(\.name) == ["wifi", "battery", "volume"])
        #expect(status.children[1].options["low"]?.intValue == 20)
        #expect(status.children[2].actions.scroll == "adjust")
        #expect(status.children[2].actions.click == "toggle-mute")

        let weather = bar.items[7]
        #expect(weather.interval == .seconds(600))
        #expect(weather.moduleName == "wasm")
        // Module options reach the module untouched, whatever they are.
        #expect(weather.options["config"] == .object(["city": .string("Vancouver"),
                                                      "units": .string("metric")]))
        #expect(weather.options["permissions"]?.stringValue == "net")

        #expect(bar.items[8].hiddenUntilSet)
        #expect(config.renderers.count == 1)
        #expect(config.renderers[0].nodeType == "ring")
        #expect(config.renderers[0].path.hasSuffix("/.config/bario/renderers/ring.wasm"))
        #expect(!config.renderers[0].path.hasPrefix("~"))
    }

    @Test("a display picks the most specific bar that matches it")
    func displayFilters() throws {
        let config = try ConfigLoader.parse("""
        bar { item "a" module="clock" }
        bar display="built-in" { item "b" module="clock" }
        bar display="DELL U2723QE" { item "c" module="clock" }
        """)
        func pick(_ name: String, builtIn: Bool) -> String? {
            let display = DisplayInfo(displayID: 1, name: name, frame: .zero, scale: 2,
                                      stripHeight: 24, isBuiltIn: builtIn)
            return config.bar(for: display)?.items.first?.name
        }
        #expect(pick("Built-in Retina Display", builtIn: true) == "b")
        #expect(pick("DELL U2723QE", builtIn: false) == "c")
        #expect(pick("Some Other Monitor", builtIn: false) == "a")
    }

    @Test("the strip covers the whole menu bar and reaches the bottom of the bar")
    func strips() throws {
        let config = try ConfigLoader.parse("""
        bar { item "a" module="clock" }
        bar display="built-in" { height 34; item "b" module="clock" }
        """)
        func strip(builtIn: Bool, menuBar: CGFloat) -> CGFloat {
            config.strip(on: DisplayInfo(displayID: 1, name: "T", frame: .zero, scale: 2,
                                         stripHeight: menuBar, isBuiltIn: builtIn)).stripHeight
        }
        #expect(strip(builtIn: true, menuBar: 30) == 34)       // the bar hangs past the menu bar
        #expect(strip(builtIn: true, menuBar: 39) == 39)       // the menu bar is still all covered
        #expect(strip(builtIn: false, menuBar: 30) == 30)      // no height: the menu bar's
        #expect(strip(builtIn: false, menuBar: 39) == 39)
    }

    @Test("shadows follow a source, and only one that is declared")
    func shadowSource() throws {
        let config = try ConfigLoader.parse("""
        shadows from="windows"
        bar { item "app" module="front-app" }
        source "windows" module="exec" interval="watch" { command "wm" "watch" "windows" }
        """)
        #expect(config.shadowSource == "windows")
        #expect(try ConfigLoader.parse(#"bar { item "app" module="front-app" }"#).shadowSource == nil)

        #expect(message("""
        shadows from="windows"
        bar { item "windows" module="front-app" }
        """).contains("no source node declares"))
        #expect(message("""
        shadows
        bar { item "app" module="front-app" }
        """).contains("needs the source"))
        #expect(message("""
        shadows to="windows"
        bar { item "app" module="front-app" }
        """).contains("takes from"))
    }

    @Test("durations")
    func durations() throws {
        #expect(ConfigLoader.parseDuration("500ms") == 0.5)
        #expect(ConfigLoader.parseDuration("2s") == 2)
        #expect(ConfigLoader.parseDuration("10m") == 600)
        #expect(ConfigLoader.parseDuration("1h") == 3600)
        #expect(ConfigLoader.parseDuration("3") == 3)
        #expect(ConfigLoader.parseDuration("soon") == nil)
        let config = try ConfigLoader.parse(#"bar { item "a" module="exec" interval=5 }"#)
        #expect(config.bars[0].items[0].interval == .seconds(5))
    }

    @Test("styling in the config is an error that says where it goes")
    func styling() throws {
        #expect(message("bar { padding 0 8 }").contains("style.css: bar { padding: 0pt 8pt }"))
        #expect(message("bar { gap 6 }").contains("style.css: bar { gap: 6pt }"))
        #expect(message(#"bar { item "a" module="clock" width=40 }"#).contains("#a { width: 40pt }"))
        #expect(message(#"bar { item "a" module="clock" max-width=80 }"#).contains("#a { max-width: 80pt }"))
        #expect(message(#"bar { group "g" gap=2 { item "a" module="clock" } }"#).contains("#g { gap: 2pt }"))
        #expect(message(#"bar { group "g" { gap 2; item "a" module="clock" } }"#).contains("#g { gap: 2pt }"))
    }

    @Test("bar-level notch policy is distinct from the notch marker")
    func notch() throws {
        let config = try ConfigLoader.parse("""
        bar { notch "ignore"
              item "a" module="clock" }
        """)
        #expect(config.bars[0].notch == .ignore)
        #expect(config.bars[0].items.map(\.kind) == [.module("clock")])
    }

    @Test("a notch marker takes \"if-present\" as its mode, not its name")
    func notchMarkerModes() throws {
        let config = try ConfigLoader.parse("""
        bar { notch "ignore"; notch; notch "if-present" }
        """)
        #expect(config.bars[0].notch == .ignore)
        #expect(config.bars[0].items.map(\.kind) == [.notch(.always), .notch(.ifPresent)])
        #expect(config.bars[0].items.map(\.name) == ["notch-1", "notch-2"])
        #expect(message(#"bar { notch "sometimes" }"#).contains("\"if-present\" as a marker"))
    }

    @Test("Option makes a bar interactive, unless the bar says it reveals the real menu bar")
    func optionRole() throws {
        #expect(try ConfigLoader.parse("bar { }").bars[0].option == .interact)
        #expect(try ConfigLoader.parse(#"bar { option "reveal" }"#).bars[0].option == .reveal)
    }

    @Test("a bar rides its Space and stays off full screen apps, unless it says otherwise")
    func spacesAndFullscreen() throws {
        let plain = try ConfigLoader.parse("bar { }").bars[0]
        #expect(plain.placement == .space)
        #expect(plain.fullscreen == .hide)
        let set = try ConfigLoader.parse(#"bar { position "fixed"; fullscreen "show" }"#).bars[0]
        #expect(set.placement == .fixed)
        #expect(set.fullscreen == .show)
        #expect(try ConfigLoader.parse(#"bar { fullscreen "if-room" }"#).bars[0].fullscreen == .ifRoom)
        #expect(message(#"bar { position "sticky" }"#).contains(#"position is one of "space", "fixed""#))
        #expect(message(#"bar { fullscreen "dim" }"#).contains(#"fullscreen is one of "hide", "if-room", "show""#))
    }

    @Test("a bar fits above a full screen app beside a notch, or under a menu bar that stays, if it is short enough")
    func roomAboveFullscreenApp() throws {
        // As measured: the MacBook's inset reads 38 while its menu bar's window, and the top of
        // a full screen app, are at 39; the Studio Display's menu bar is 30 either way.
        let notched = DisplayInfo(displayID: 1, name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
                                  scale: 2, stripHeight: 38, menuBarWindowHeight: 39,
                                  notch: CGRect(x: 790, y: 1131, width: 220, height: 38))
        let plain = DisplayInfo(displayID: 2, name: "Studio", frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
                                scale: 2, stripHeight: 30, menuBarWindowHeight: 30)
        func fits(_ height: Double?, on display: DisplayInfo, stays: Bool = false) -> Bool {
            var bar = BarConfig()
            bar.height = height
            return bar.fitsAboveFullscreenApp(on: display, menuBarStays: stays)
        }

        // Beside a notch the app always leaves the menu bar's strip, all 39pt of it.
        #expect(fits(38, on: notched))
        #expect(fits(39, on: notched))
        #expect(!fits(40, on: notched))
        #expect(fits(nil, on: notched), "a bar as tall as the menu bar")
        #expect(fits(38, on: notched, stays: true))

        // Elsewhere the app has the whole screen, unless the menu bar stays over it.
        #expect(!fits(24, on: plain))
        #expect(!fits(nil, on: plain))
        #expect(fits(30, on: plain, stays: true))
        #expect(!fits(38, on: plain, stays: true))

        // With no menu bar window to go by, the inset is the strip.
        var unknown = notched
        unknown.menuBarWindowHeight = nil
        #expect(fits(38, on: unknown))
        #expect(!fits(39, on: unknown))
    }

    @Test("config errors say what and where")
    func errors() throws {
        #expect(message("").contains("no bar node"))
        #expect(message("baz { }").contains("not a top-level node"))
        #expect(message("bar { item \"a\" }").contains("needs module="))
        #expect(message("bar { sidebar 1 }").contains("not something a bar contains"))
        #expect(message("bar { height 0 }").contains("height takes the bar's height in points"))
        #expect(message("bar { hole wobble=2 }").contains("hole takes radius"))
        #expect(message("bar { hole click=\"maybe\" }").contains("\"reveal\" or \"none\""))
        #expect(message("bar { option \"invert\" }").contains("option is one of \"interact\", \"reveal\""))
        #expect(message("bar { align sideways\n item \"a\" module=\"clock\" }").contains("align is one of"))
        #expect(message("bar { item \"a\" module=\"exec\" interval=\"soonish\" }").contains("not a duration"))
        #expect(message("bar { group \"g\" { } }").contains("no items in it"))
        #expect(message("renderer \"ring\"").contains("needs path="))
        #expect(message("bar { item \"a\" module=\"clock\" on-click=\"key fn+\" }").contains("on-click: key takes a chord"))
        #expect(message("bar {\n  item \"a\" module=\"clock\" on-scroll=\"key cmd+wobble\"\n}").contains(":2:"))
        // The position is the point of all of this.
        #expect(message("bar {\n  item \"a\"\n}").contains(":2:"))
    }

    @Test("an item's content is written as KDL, node for node like the JSON")
    func content() throws {
        let config = try ConfigLoader.parse("""
        bar {
          item "wave" module="data" {
            content {
              raster width=80 height=20 {
                source surface="wave"
              }
            }
          }
          item "battery" module="text" {
            content {
              row gap=4 align="center" class="status" {
                icon "battery.75percent" class="ico"
                text "73%" id="pct"
                meter value=0.73 width=24
                spacer
                graph width=30 {
                  values 1 4 2
                }
                ring value=0.7
              }
            }
          }
        }
        """)
        let items = config.bars[0].items
        #expect(items[0].content == Node(.raster(RasterNode(width: 80, height: 20,
                                                            source: .object(["surface": .string("wave")])))))
        let row = try #require(items[1].content)
        #expect(row == Node.row(gap: 4, align: .center, [
            .icon("battery.75percent", classes: ["ico"]),
            .text("73%", id: "pct"),
            Node(.meter(Meter(value: 0.73, width: 24))),
            Node(.spacer(Spacer())),
            Node(.graph(Graph(values: [1, 4, 2], width: 30))),
            Node(.custom("ring", .object(["value": .number(0.7)]))),
        ], classes: ["status"]))
        // The same tree as the JSON a push would carry.
        let pushed = try JSONDecoder().decode(Node.self, from: Data("""
        {"raster": {"width": 80, "height": 20, "source": {"surface": "wave"}}}
        """.utf8))
        #expect(items[0].content == pushed)
    }

    @Test("a canvas's ops are written as KDL, in order, as the JSON display list")
    func canvas() throws {
        let config = try ConfigLoader.parse("""
        bar {
          item "a" module="text" {
            content {
              canvas width=22 height=21 {
                image "apple.logo" { rect 4 2 13 16 }
                stroke "var(--shine)" width=1.5 cap="round" {
                  move 18 9; line 20 8
                  dash 2 1
                }
                group {
                  opacity 0.5
                  translate 3 4
                  clip { round-rect 0 0 10 10 2 }
                  fill { rect 0 0 4 4 }
                }
                text "70" align="center" { at 11 10 }
              }
            }
          }
        }
        """)
        let pushed = try JSONDecoder().decode(Node.self, from: Data("""
        {"canvas": {"width": 22, "height": 21, "ops": [
          {"image": "apple.logo", "rect": [4, 2, 13, 16]},
          {"stroke": {"color": "var(--shine)", "width": 1.5, "cap": "round", "dash": [2, 1]},
           "path": [["move", 18, 9], ["line", 20, 8]]},
          {"group": [
            {"opacity": 0.5},
            {"translate": [3, 4]},
            {"clip": [["round-rect", 0, 0, 10, 10, 2]]},
            {"fill": {}, "path": [["rect", 0, 0, 4, 4]]}
          ]},
          {"text": "70", "align": "center", "at": [11, 10]}
        ]}}
        """.utf8))
        #expect(config.bars[0].items[0].content == pushed)
    }

    @Test("canvas mistakes are config errors, at the op that has them")
    func canvasErrors() throws {
        func canvas(_ ops: String) -> String {
            message("bar {\n  item \"a\" module=\"text\" {\n    content {\n      canvas width=10 {\n"
                    + ops + "\n      }\n    }\n  }\n}")
        }
        let command = canvas("        fill { rect 0 0 4 4 }\n        stroke { mvoe 1 2 }")
        #expect(command.contains("'mvoe' is not a path command"))
        #expect(command.contains(":6:"), "at the stroke, not the canvas: \(command)")
        #expect(canvas("        clip width=2 { rect 0 0 4 4 }").contains("clip takes only a path"))
        #expect(canvas("        stroke \"red\" \"blue\" { line 1 2 }").contains("takes one colour"))
        #expect(canvas("        fill { line x=1 }").contains("a path command is a name and its numbers"))
        #expect(canvas("        sparkle 3").contains("no op in"))
    }

    @Test("content mistakes are config errors, at the node that has them")
    func contentErrors() throws {
        #expect(message("bar { item \"a\" module=\"text\" { content { text \"a\"; text \"b\" } } }")
                .contains("content holds one node"))
        #expect(message("bar { item \"a\" module=\"text\" { content { meter 0.5 width=10 } } }")
                .contains("not both"))
        #expect(message("bar { item \"a\" module=\"text\" format=\"x\" { content { text \"a\" } } }")
                .contains("both format= and content"))
        #expect(message("bar { group \"g\" { content { text \"a\" }; item \"a\" module=\"text\" } }")
                .contains("only an item has content"))
        let raster = message("""
        bar {
          item "a" module="data" {
            content {
              row {
                text "fine"
                raster height=20
              }
            }
          }
        }
        """)
        #expect(raster.contains("raster needs \"width\" and \"source\""))
        #expect(raster.contains(":6:"), "at the raster, not the row: \(raster)")
    }

    @Test("unknown item properties belong to the module, not to bario")
    func unknownOptions() throws {
        let config = try ConfigLoader.parse(#"bar { item "a" module="weather" city="YVR" units="metric" }"#)
        #expect(config.bars[0].items[0].options["city"]?.stringValue == "YVR")
    }

    @Test("flattened lists every item that owns a state key")
    func flattening() throws {
        let config = try ConfigLoader.parse("""
        bar { group "status" { item "wifi" module="wifi"; item "bat" module="battery" } }
        """)
        #expect(config.bars[0].items[0].flattened.map(\.name) == ["status", "wifi", "bat"])
    }
}
