//! emira's workspaces as a bario module: on each display's bar, the name of the workspace that
//! display shows, and nothing else, as a bubble.
//!
//! It reads the state a `source` running `emira watch` writes, and asks for nothing: no network, no
//! files, no processes. It hears the source change through a state subscription, keeps what it needs
//! under its own key, and renders from that, so a bar redraw never asks emira anything.
//!
//! ```kdl
//! source "emira" module="exec" interval="watch" { command "emira" "watch" }
//! renderer "roll" path="~/.config/bario/renderers/roll.wasm"
//!
//! item "workspace" module="wasm" path="~/.config/bario/modules/emira-workspace.wasm" {
//!   config source="emira" roll=#true
//! }
//! ```
//!
//! `source` is the key the source writes under.
//!
//! The item renders once, with a render of its own for each display emira lists: emira's display
//! ids are `CGDirectDisplayID`s, which is how bario names a bar's display. The display emira's verbs
//! act on wears `.focused`, so the stylesheet can set it apart from the others. A bar on a display
//! emira does not list shows the focused display's workspace. `follow="focus"` shows that on every
//! bar instead, the name following focus rather than the display it is drawn on.
//!
//! `roll` draws the name as a `roll` node (`examples/roll`), which turns over as emira pans: to a
//! workspace after the last in key order (`1`…`9`, `0`, `a`…`z`), the old name leaves by the top and
//! the new one comes up from below, and back the other way. Each display's turns when that display
//! pans. With `follow="focus"` it turns only when emira pans, which is when the display now focused
//! shows a workspace it did not before. Focus moving to a display that was already showing its
//! workspace pans nothing, so the name changes still.

use bario_pdk::*;
use serde_json::{json, Map, Value};
use std::collections::HashSet;

/// emira's addresses, in the order its keys sit and its workspaces stack.
const ORDER: &str = "1234567890abcdefghijklmnopqrstuvwxyz";

static mut SOURCE: String = String::new();
static mut ROLL: bool = false;
static mut PER_DISPLAY: bool = true;

fn source() -> String {
    let stored = unsafe { (*std::ptr::addr_of!(SOURCE)).clone() };
    if stored.is_empty() { "emira".to_string() } else { stored }
}

#[no_mangle]
pub extern "C" fn init(ptr: i32, len: i32) -> i64 {
    let config = input(ptr, len);
    unsafe {
        SOURCE = config["source"].as_str().unwrap_or("emira").to_string();
        ROLL = config["roll"].as_bool().unwrap_or(false);
        PER_DISPLAY = config["follow"].as_str() != Some("focus");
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
    if input(ptr, len)["name"] != "state" {
        return NOTHING;
    }
    let patch = heard();
    if patch.is_null() { NOTHING } else { output(&patch) }
}

#[no_mangle]
pub extern "C" fn render(ptr: i32, len: i32) -> i64 {
    let state = input(ptr, len);
    let name = match state["workspace"].as_str() {
        Some(name) if !name.is_empty() => name,
        // Nothing heard from the source yet: no bubble rather than an empty one.
        _ => return output(&Render::hidden()),
    };
    let mut render = Render::new(node(name, &state));
    if unsafe { PER_DISPLAY } {
        let empty = Map::new();
        for (id, display) in state["displays"].as_object().unwrap_or(&empty) {
            let Some(name) = display["workspace"].as_str().filter(|name| !name.is_empty()) else { continue };
            let mut own = Render::new(node(name, display));
            if state["focused"].as_str() == Some(id) {
                own = own.class("focused");
            }
            render = render.on_display(id, own);
        }
    }
    output(&render)
}

/// A workspace's name, turning over if `turn` says it just changed and `roll` is on.
fn node(name: &str, turn: &Value) -> Value {
    if !unsafe { ROLL } {
        return text(name);
    }
    let mut roll = json!({ "text": name });
    if let (Some(from), Some(direction)) = (turn["from"].as_str(), turn["direction"].as_str()) {
        roll["from"] = json!(from);
        roll["direction"] = json!(direction);
        roll["since"] = turn["since"].clone();
    }
    json!({ "roll": roll })
}

/// The source's latest snapshot, as a patch for this item's own state: the focused display's
/// workspace, and each display's, with how each turns when it changes. Null while the source holds
/// nothing.
///
/// The focused display's workspace, not `focus.workspace`: an empty workspace focuses no window, so
/// `focus` is null there, and the bubble would keep the workspace just left.
fn heard() -> Value {
    let desktop = get_state_absolute(&source());
    let empty = Vec::new();
    let displays = desktop["displays"].as_array().unwrap_or(&empty);
    let display = displays.iter().find(|d| d["focused"] == true);
    let Some(name) = display.and_then(|d| d["workspace"].as_str()).or_else(|| desktop["focus"]["workspace"].as_str())
    else {
        return Value::Null;
    };
    let focused = display.and_then(|d| id(&d["id"]));
    // What each display showed before this snapshot, which says which of them emira panned.
    let before = get_state("displays");

    let mut patch = json!({
        "workspace": name,
        "focused": focused.clone().map_or(Value::Null, Value::String),
        "displays": shown(displays, &before),
    });

    let was = get_state("workspace");
    let Some(was) = was.as_str().filter(|was| *was != name) else { return patch };
    let before = focused.and_then(|id| before[&id]["workspace"].as_str().map(str::to_string));
    match turn(before.as_deref(), name) {
        Some(direction) => {
            patch["from"] = json!(was);
            patch["direction"] = json!(direction);
            patch["since"] = json!(epoch_ms());
        }
        None => {
            patch["from"] = Value::Null;
            patch["direction"] = Value::Null;
            patch["since"] = Value::Null;
        }
    }
    patch
}

/// Each display's workspace as a patch over `before`, what this item last kept of them. A display
/// that changed turns from what it showed; one that did not is left out, so its last turn stays as
/// it was drawn; one that is gone is removed.
fn shown(displays: &[Value], before: &Value) -> Value {
    let mut patch = Map::new();
    let mut present = HashSet::new();
    for display in displays {
        let (Some(id), Some(name)) = (id(&display["id"]), display["workspace"].as_str()) else { continue };
        present.insert(id.clone());
        let was = before[&id]["workspace"].as_str();
        if was == Some(name) {
            continue;
        }
        let mut entry = json!({ "workspace": name });
        match (was, turn(was, name)) {
            (Some(was), Some(direction)) => {
                entry["from"] = json!(was);
                entry["direction"] = json!(direction);
                entry["since"] = json!(epoch_ms());
            }
            // Shown before: its last turn is not this one. A display new to this item has none.
            (Some(_), None) => {
                entry["from"] = Value::Null;
                entry["direction"] = Value::Null;
                entry["since"] = Value::Null;
            }
            (None, _) => {}
        }
        patch.insert(id, entry);
    }
    for id in before.as_object().into_iter().flat_map(Map::keys).filter(|id| !present.contains(*id)) {
        patch.insert(id.clone(), Value::Null);
    }
    Value::Object(patch)
}

/// Which way a name turns going from `before` to `after`: up to one later in key order, down to
/// one earlier. None when either is not a key, or they are the same.
fn turn(before: Option<&str>, after: &str) -> Option<&'static str> {
    let before = rank(before.filter(|before| *before != after)?)?;
    Some(if rank(after)? > before { "up" } else { "down" })
}

fn rank(name: &str) -> Option<usize> {
    if name.chars().count() == 1 { ORDER.find(name) } else { None }
}

/// A display's id as a key: emira's are strings, but a number would do as well.
fn id(value: &Value) -> Option<String> {
    match value {
        Value::String(id) => Some(id.clone()),
        Value::Number(id) => Some(id.to_string()),
        _ => None,
    }
}
