#!/bin/sh
# Build the desk module.
#
#   rustup target add wasm32-unknown-unknown
#   ./build.sh
#
# Then point an item at it, reading the source that runs `emira watch`:
#
#   item "desk" module="wasm" path="~/.config/bario/modules/emira-desk.wasm" {
#     config source="emira"
#   }
set -e
cd "$(dirname "$0")"
cargo build --release --target wasm32-unknown-unknown
mkdir -p ~/.config/bario/modules
cp target/wasm32-unknown-unknown/release/emira_desk.wasm ~/.config/bario/modules/emira-desk.wasm
echo "installed ~/.config/bario/modules/emira-desk.wasm"
