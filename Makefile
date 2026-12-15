# --- Swift Testing toolchain wiring -----------------------------------------------------------
# A Command Line Tools install ships Testing.framework and libTestingMacros.dylib but doesn't wire
# them into SwiftPM's explicit-module test build, so when the CLT plugin is there this loads it and
# adds the framework and interop rpaths. Under Xcode or a swift.org toolchain the probe finds
# nothing, and `swift test` runs unmodified.
DEVDIR          := $(shell xcode-select -p 2>/dev/null)
TESTING_PLUGIN  := $(DEVDIR)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
TESTING_FWK     := $(DEVDIR)/Library/Developer/Frameworks
TESTING_INTEROP := $(DEVDIR)/Library/Developer/usr/lib

ifeq ($(wildcard $(TESTING_PLUGIN)),)
  TEST_FLAGS :=
else
  TEST_FLAGS := -Xswiftc -load-plugin-library -Xswiftc $(TESTING_PLUGIN) \
                -Xlinker -rpath -Xlinker $(TESTING_FWK) \
                -Xlinker -rpath -Xlinker $(TESTING_INTEROP)
endif

# --- Linker search-path noise -------------------------------------------------------------------
# The same CLT-only install makes SwiftPM pass `-F $(DEVDIR)/Developer/Library/Frameworks` (and a
# matching `-L .../Developer/usr/lib` for executable products) on every link. That subtree only
# exists inside Xcode.app, so ld warns once per target, burying real diagnostics, and nothing in
# Package.swift can drop SwiftPM's own flags.
#
# So filter narrowly: only `search path ... not found` lines naming that one directory, and only on
# stderr. stdout keeps its tty for the progress line, and a redirect, unlike a pipe, keeps the exit
# status, so a failed build still fails the target. `>(...)` needs bash.
SHELL   := /bin/bash
LD_NOISE = ld: warning: search path '$(DEVDIR)/Developer/.*' not found
QUIET    = 2> >(grep -vE "$(LD_NOISE)" >&2)

.PHONY: build release test clean app icon zip dist install uninstall print-version engine
build: engine
	swift build $(QUIET)

release: engine
	swift build -c release $(QUIET)

# --- The WASM engine ---------------------------------------------------------------------------
# SwiftPM cannot run cargo, so the static library is built here and wrapped as the XCFramework
# Package.swift names as a binary target. An unchanged engine costs a moment, a cold one about a
# minute, and a plain `swift build` works once this has run.
ENGINE     := Engine
ENGINE_LIB := $(ENGINE)/target/bario/libbariowasm.a
ENGINE_XCF := Frameworks/BarioWasm.xcframework

engine: $(ENGINE_XCF)

$(ENGINE_LIB): $(wildcard $(ENGINE)/src/*.rs) $(ENGINE)/Cargo.toml
	cargo build --profile bario --manifest-path $(ENGINE)/Cargo.toml

$(ENGINE_XCF): $(ENGINE_LIB) $(wildcard $(ENGINE)/include/*)
	rm -rf $@
	xcodebuild -create-xcframework -library $(ENGINE_LIB) -headers $(ENGINE)/include -output $@ >/dev/null

# The suites in REAL_TIME wait on something real: file events, processes, sockets, a Mach port,
# module tasks on real budgets. In parallel with the rest they share the machine and its one main
# thread with every other test in the run, and on a hosted runner, several times slower than a
# laptop, a wait that takes a millisecond here can take seconds. So they run afterwards, one at a
# time. A test that waits on the real world belongs in a suite listed here.
REAL_TIME := \.(FileWatcherTests|ExecTests|SocketServerTests|SocketClientTests|SurfaceHandOffTests|ModuleHostTests|WasmModuleTests|WasmDeadlineTests|LoginShellTests)/

test: engine
	swift test $(TEST_FLAGS) --skip '$(REAL_TIME)' $(QUIET)
	swift test $(TEST_FLAGS) --skip-build --no-parallel --filter '$(REAL_TIME)' $(QUIET)

clean:
	swift package clean
	rm -rf $(ENGINE_XCF)
	rm -rf $(DIST)

# --- Version -------------------------------------------------------------------------------------
# The git tag is the only version authority; nothing in the tree carries a number. `app` stamps
# both keys into the bundle's copy of the plist, never the source.
GIT_DESCRIBE := $(shell git describe --tags --match 'v[0-9]*' --dirty 2>/dev/null)
VERSION      ?= $(if $(GIT_DESCRIBE),$(patsubst v%,%,$(GIT_DESCRIBE)),0.0.0)
BUILD        ?= $(shell git rev-list --count HEAD 2>/dev/null || echo 0)

print-version:
	@echo $(VERSION)

# --- bario.app -------------------------------------------------------------------------------
# Assembled by hand rather than by Xcode because there is no GUI to build. `Resources/Info.plist` is
# the source of every key including the bundle identifier, which is why `codesign` is not told one:
# it reads `CFBundleIdentifier` from the plist it just copied, so the identity is stated once. The
# bundle is built into $(DIST), the one directory the release workflow reads from.
APP_NAME := bario
DIST     := dist
BUNDLE   := $(DIST)/Bario.app
CONTENTS := $(BUNDLE)/Contents
RELEASE  := .build/release

# By hash, since codesign matches a name as a substring.
ifeq ($(origin CODESIGN_IDENTITY),undefined)
  BARIO_CERT        := $(shell security find-identity -p codesigning 2>/dev/null | awk '/"bario"/ { print $$2; exit }')
  CODESIGN_IDENTITY := $(or $(BARIO_CERT),-)
  TIMESTAMP         := --timestamp=none
else
  TIMESTAMP         := --timestamp
endif

ifeq ($(CODESIGN_IDENTITY),-)
  SIGN_FLAGS :=
  # SwiftPM ad-hoc signs the binary it builds, so codesign always has a signature to replace and
  # always says so. Nothing to act on, and the fallback below says the only thing worth reading.
  SIGN_FALLBACK := >/dev/null 2>&1 || echo "  (could not codesign)"
else
  SIGN_FLAGS    := --options runtime $(TIMESTAMP)
  SIGN_FALLBACK :=
endif

# --- The app icon --------------------------------------------------------------------------------
# `Resources/bario.icon` is an Icon Composer document: the glasses from `bario.svg` as two layer
# SVGs, the frame thickened by a stroke so Liquid Glass has an edge to catch and the lenses filled
# half-white. Each is its own group with translucency on, so the frame frosts and the plate shows
# through the lenses as tinted glass.
#
# `actool` compiles it into an `Assets.car`, named by `CFBundleIconName`, and a `bario.icns`, named by
# `CFBundleIconFile`; it asks for both keys even at a 26.0 deployment target. Without Xcode the bundle
# gets no icon, which isn't worth failing a build over. `xcrun --find` is the probe: `/usr/bin/actool`
# exists either way and only errors when asked to do something.
#
# The partial plist actool insists on writing names the icon, which `Resources/Info.plist` already
# does. It goes to $(DIST) and is not copied.
ICON   := Resources/$(APP_NAME).icon
ACTOOL := $(shell xcrun --find actool 2>/dev/null)

# Every path actool gets is absolute: it hands the work to `ibtoold`, a daemon shared across checkouts,
# which resolves a relative path against its own working directory, not this one.
icon:
ifeq ($(ACTOOL),)
	@echo "warning: no actool — needs Xcode, not Command Line Tools. Bundle gets no icon."
else
	@$(ACTOOL) $(abspath $(ICON)) --compile $(abspath $(CONTENTS)/Resources) \
		--app-icon $(APP_NAME) --include-all-app-icons \
		--platform macosx --target-device mac \
		--minimum-deployment-target 26.0 --development-region en \
		--output-partial-info-plist $(abspath $(DIST)/icon-partial.plist) \
		--output-format human-readable-text --notices --warnings --errors
endif

app: release
	rm -rf $(BUNDLE)
	mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources
	cp Resources/Info.plist $(CONTENTS)/Info.plist
	@$(MAKE) --no-print-directory icon
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" \
	                        -c "Set :CFBundleVersion $(BUILD)" $(CONTENTS)/Info.plist
	cp $(RELEASE)/$(APP_NAME) $(CONTENTS)/MacOS/$(APP_NAME)
	@codesign --force --sign "$(CODESIGN_IDENTITY)" $(SIGN_FLAGS) $(BUNDLE) $(SIGN_FALLBACK)
	@echo "built $(BUNDLE) — version $(VERSION) ($(BUILD))"

# --- The release archive -------------------------------------------------------------------------
# `ditto`, not `zip`: a bundle carries symlinks, xattrs and a signature that plain zip mangles, and
# it is the format `notarytool` takes. `zip` does not depend on `app` because notarization runs
# between them and a re-sign would discard the stapled ticket — `make dist` is the ordinary path.
ZIP_NAME ?= $(APP_NAME)-$(VERSION).zip
ZIP      := $(DIST)/$(ZIP_NAME)

zip:
	rm -f $(ZIP)
	ditto -c -k --keepParent $(BUNDLE) $(ZIP)
	@shasum -a 256 $(ZIP)

dist: app zip

# Into /Applications, because that is where a permission grant should point: TCC records the
# bundle's path alongside its identity, so granting from a build directory breaks the moment it
# is cleaned.
install: app
	rm -rf /Applications/Bario.app
	cp -R $(BUNDLE) /Applications/
	@echo "installed /Applications/Bario.app"
	@echo "run it with: open -a Bario  — quit it from its menu bar item"

uninstall:
	rm -rf /Applications/Bario.app
