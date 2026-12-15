# WASM

WASM modules and renderers run on wasmtime's Pulley interpreter, behind the `WasmEngine` protocol, through `Engine/`: the Rust crate `bariowasm`, a narrow C ABI shaped like that protocol and nothing more. What a guest sees is `spec/wasm.md`.

- **wasmtime, because a runaway call has to stop.** Epoch interruption stops a guest past its deadline where it stands. A module that can't be interrupted leaks a thread until bario exits, and a renderer in an infinite loop would hang the main thread.
- **Pulley, not the JIT.** An interpreter has no executable memory, so the hardened runtime needs no `allow-jit` or `allow-unsigned-executable-memory` entitlement, which would give up write-xor-execute for all of bario. Guests that compute run several times slower than JITted; widget-sized work stays far inside every budget. Pulley's tail-call dispatch is faster, but stable Rust doesn't promise the tail calls, and without them a long loop overflows the stack.
- **A narrow C ABI, not wasmtime's own C API,** which would mean driving dozens of functions and its value and error types from Swift. The host imports stay in Swift (`WasmHost`), registered through one C callback.
- SwiftPM can't run cargo, so `make engine` builds the static library and wraps it as `Frameworks/BarioWasm.xcframework`, the binary target `Package.swift` names. `Frameworks/` is a build output.

## Calls

- One deadline covers a whole call: `alloc`, the export and both `dealloc`s. The engine ticks the epoch once a millisecond, and only while a call is running, so an idle bar doesn't wake for it.
- **The engine interrupts guest code, not a host import the guest is blocked in** (`http`, `exec`, a `get` waiting on the store). So a module also stops waiting at the same budget and discards the instance, and the import finishes alone. Closing that leak for good needs imports that don't block, effects out and results back as events, which is an ABI change.
- Because an abandoned call may still be running, it keeps its instance to itself: the instance is discarded before the next call, and the bytes stashed for `read` and the guest's requests (its timer, frames, subscriptions) belong to the instance, not the item.
- **Calls into one instance run one at a time,** queued on the module. The actor alone doesn't ensure that, since it is re-entrant across the wait on a call's budget, and two calls in one instance cross their `get` and `read` and write into each other's buffers. A queued call's budget starts when it does.
- Renderers are called synchronously from layout and commit, so a renderer is a locked instance, not an actor. Each draw is interrupted at its deadline and also timed, which catches one that ran long inside an import. Three overruns drop the renderer, and its nodes wear `.stale`.

## Without a toolchain

A file that doesn't start with `\0asm` is assembled as WebAssembly text at load, so `examples/counter.wat` and `examples/ring.wat` run with nothing installed, and the tests' guests are written in WAT. The PDKs can't be compiled in a test run, so `PDKTests` checks that each declares exactly the host's imports.
