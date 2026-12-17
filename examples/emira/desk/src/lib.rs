//! emira's desktop as a bario module: on each display's bar, every workspace with windows there,
//! and the one shown opened out into its windows, each as its app's icon, the focused one marked.
//! A column's stack unwinds in place, top to bottom, so the strip is flat.
//!
//! It reads the state a `source` running `emira watch` writes. It hears the source change through a
//! state subscription, keeps what it shows under its own key, and renders from that, so a bar redraw
//! never asks emira anything. A click on a workspace runs `emira focus-workspace`, the one thing it
//! asks for: `permissions "exec"`, without which the click is only logged.
//!
//! ```kdl
//! source "emira" module="exec" interval="watch" { command "emira" "watch" }
//! source "app" module="front-app"
//!
//! item "desk" module="wasm" path="~/.config/bario/modules/emira-desk.wasm" {
//!   permissions "exec"
//!   config source="emira" menu="app" {
//!     icons "com.mitchellh.ghostty"="terminal"
//!   }
//! }
//! ```
//!
//! `source` is the key the source writes under. `menu` names the item or source whose menu the
//! focused window opens when clicked. `icons` maps a bundle id to an icon shown in place of the
//! app's own: an SF Symbol name or a file.
//!
//! Every workspace, its number and each window carries an `id` (`ws-<name>`, `n-<name>`,
//! `w-<window>`), so a stylesheet's transitions follow them as they move, come and go.

use bario_pdk::*;
use serde_json::{json, Map, Value};
use std::collections::HashSet;

static mut SOURCE: String = String::new();
static mut MENU: String = String::new();
static mut ICONS: Option<Map<String, Value>> = None;

fn source() -> String {
    let stored = unsafe { (*std::ptr::addr_of!(SOURCE)).clone() };
    if stored.is_empty() { "emira".to_string() } else { stored }
}

#[no_mangle]
pub extern "C" fn init(ptr: i32, len: i32) -> i64 {
    let config = input(ptr, len);
    unsafe {
        SOURCE = config["source"].as_str().unwrap_or("emira").to_string();
        MENU = config["menu"].as_str().unwrap_or("").to_string();
        ICONS = config["icons"].as_object().cloned();
    }
    subscribe_to(&format!("state:{}.*", source()));
    NOTHING
}

/// Once, when the item starts, for whatever the source wrote before `init` subscribed. Everything
/// after arrives as an event.
#[no_mangle]
pub extern "C" fn poll(_ptr: i32, _len: i32) -> i64 {
    let patch = heard();
    if patch.is_null() { NOTHING } else { output(&patch) }
}

#[no_mangle]
pub extern "C" fn on_event(ptr: i32, len: i32) -> i64 {
    let event = input(ptr, len);
    match event["name"].as_str() {
        Some("state") => {
            let patch = heard();
            if patch.is_null() { NOTHING } else { output(&patch) }
        }
        Some("focus") => {
            if let Some(name) = event["payload"]["args"][0].as_str() {
                focus(name);
            }
            NOTHING
        }
        _ => NOTHING,
    }
}

/// Switches to a workspace wherever it lives, as emira's own key binding would.
fn focus(name: &str) {
    let result = run(&["emira", "focus-workspace", name]);
    if let Some(error) = result["error"].as_str() {
        warn(&format!("emira focus-workspace {name}: {error}"));
    } else if result["status"].as_f64() != Some(0.0) {
        warn(&format!("emira focus-workspace {name}: {}", result["stderr"].as_str().unwrap_or("").trim()));
    }
}

/// A render of its own for each display emira lists, whose ids are bario's; a bar on a display
/// emira doesn't list shows the focused display's.
#[no_mangle]
pub extern "C" fn render(ptr: i32, len: i32) -> i64 {
    let state = input(ptr, len);
    let empty = Map::new();
    let displays = state["displays"].as_object().unwrap_or(&empty);
    let Some(focused) = state["focused"].as_str().and_then(|id| displays.get(id)) else {
        // Nothing heard from the source yet: no bubble rather than an empty one.
        return output(&Render::hidden());
    };
    let mut render = strip(focused);
    for (id, display) in displays {
        render = render.on_display(id, strip(display));
    }
    output(&render)
}

fn strip(display: &Value) -> Render {
    let none = Vec::new();
    let workspaces = display["workspaces"].as_array().unwrap_or(&none);
    if workspaces.is_empty() {
        return Render::hidden();
    }
    let windows = display["windows"].as_array().unwrap_or(&none);
    let children: Vec<Value> = workspaces
        .iter()
        .map(|workspace| {
            let name = workspace["name"].as_str().unwrap_or("");
            let shown = workspace["shown"] == true;
            let mut inside = vec![json!({ "text": name, "id": format!("n-{name}"), "class": "number" })];
            if shown {
                inside.extend(windows.iter().map(window));
            }
            // The piece rather than its number, for a target wider than one digit. The focused
            // window's menu is a control inside it, and the innermost wins.
            json!({
                "row": { "align": "center", "children": inside },
                "id": format!("ws-{name}"),
                "class": if shown { "ws shown" } else { "ws" },
                "on-click": format!("focus {name}"),
            })
        })
        .collect();
    Render::new(json!({ "row": { "align": "center", "children": children }, "class": "desk" }))
}

fn window(window: &Value) -> Value {
    let bundle = window["bundle"].as_str().unwrap_or("");
    let custom = unsafe { (*std::ptr::addr_of!(ICONS)).as_ref().and_then(|icons| icons.get(bundle).cloned()) };
    let icon = custom.unwrap_or_else(|| json!({ "app": bundle }));
    let focused = window["focused"] == true;
    let mut node = json!({
        "row": { "children": [{ "icon": icon, "class": "glyph" }] },
        "id": format!("w-{}", window["id"]),
        "class": if focused { "window focused" } else { "window" },
    });
    let menu = unsafe { (*std::ptr::addr_of!(MENU)).clone() };
    if focused && !menu.is_empty() {
        node["on-click"] = json!(format!("menu {menu}"));
    }
    node
}

/// The source's latest snapshot as a patch: per display, its workspaces with windows (and the one
/// shown, empty or not) in address order, and the shown one's windows, flat. Null while the source
/// holds nothing.
fn heard() -> Value {
    let desktop = get_state_absolute(&source());
    let Some(displays) = desktop["displays"].as_array() else { return Value::Null };
    let none = Vec::new();
    let workspaces = desktop["workspaces"].as_array().unwrap_or(&none);
    let before = get_state("displays");
    let mut patch = Map::new();
    let mut present = HashSet::new();
    let mut focused = Value::Null;
    for display in displays {
        let Some(id) = id_of(&display["id"]) else { continue };
        if display["focused"] == true {
            focused = json!(id);
        }
        present.insert(id.clone());
        let mine: Vec<Value> = workspaces
            .iter()
            .filter(|w| id_of(&w["display"]).as_deref() == Some(id.as_str()))
            .filter(|w| w["shown"] == true || w["windows"].as_u64().unwrap_or(0) > 0)
            .map(|w| json!({ "name": w["name"], "shown": w["shown"] }))
            .collect();
        // The focused window; on a display without focus, the top of the column emira would focus.
        let columns = display["columns"].as_array().unwrap_or(&none);
        let has_focus = columns
            .iter()
            .flat_map(|c| c["windows"].as_array().unwrap_or(&none))
            .any(|w| w["focused"] == true);
        let mut windows = Vec::new();
        for column in columns {
            for (index, w) in column["windows"].as_array().unwrap_or(&none).iter().enumerate() {
                let focused = if has_focus { w["focused"] == true } else { column["focused"] == true && index == 0 };
                windows.push(json!({ "id": w["id"], "bundle": w["bundle"], "focused": focused }));
            }
        }
        patch.insert(id, json!({ "workspaces": mine, "windows": windows }));
    }
    for gone in before.as_object().into_iter().flat_map(Map::keys).filter(|k| !present.contains(*k)) {
        patch.insert(gone.clone(), Value::Null);
    }
    json!({ "displays": Value::Object(patch), "focused": focused })
}

/// An id as a key: emira's are strings, but a number would do as well.
fn id_of(value: &Value) -> Option<String> {
    match value {
        Value::String(id) => Some(id.clone()),
        Value::Number(id) => Some(id.to_string()),
        _ => None,
    }
}
