.PHONY: all release publish test-scripts build transcriber-mlx clean run test eval eval-test setup-signing install uninstall check-deps

APP_NAME = TalkToMyMac
APP_BUNDLE = build/$(APP_NAME).app
# `make release` passes its own copy, with the version and update settings filled in.
INFO_PLIST = Info.plist
SPARKLE = .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework
INSTALL_DIR = /Applications
INSTALLED_APP = $(INSTALL_DIR)/$(APP_NAME).app
SWIFT_BUILD_DIR = .build/release
SWIFT_BINARY = $(SWIFT_BUILD_DIR)/$(APP_NAME)
# Runs models for the Compare Models window in a process of their own.
HELPER = ttm-transcriber
# The same for MLX models. Optional: only `make transcriber-mlx` builds it, since it needs Xcode's
# Metal toolchain. A bundle of its own, so its GPU code sits where MLX looks for it.
MLX_HELPER = ttm-transcriber-mlx
MLX_PRODUCTS = transcriber-mlx/.build/xcode/Build/Products/Release
MLX_APP = build/$(MLX_HELPER).app
CODESIGN_IDENTIFIER = com.talktomymac.dictate
ICON_SOURCE = Resources/AppIcon.png
ICON_ICNS = build/AppIcon.icns
LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Set by `make release`; see the `build` rule.
STRIP =

# Prefer the self-signed "TalkToMyMac Dev" identity created by scripts/setup-signing.sh.
# Ad-hoc signing (`--sign -`) makes the designated requirement the binary's cdhash, so
# every rebuild invalidates the app's Microphone and Accessibility grants in TCC. A real
# signing identity keys the requirement to the certificate instead, which is stable.
SIGN_ID := $(shell security find-identity -v -p codesigning 2>/dev/null | awk '/TalkToMyMac Dev/ {print $$2; exit}')

all: build

# Deliberately phony rather than a rule on $(APP_BUNDLE): the bundle is a directory, so a
# file target would be considered up to date the moment it exists and would never pick up
# source changes. `swift build` already does its own incremental checking.
build: $(ICON_ICNS)
	swift build -c release
	@mkdir -p $(APP_BUNDLE)/Contents/MacOS
	@mkdir -p $(APP_BUNDLE)/Contents/Resources
	@mkdir -p $(APP_BUNDLE)/Contents/Helpers
	@cp $(INFO_PLIST) $(APP_BUNDLE)/Contents/Info.plist
	@cp $(ICON_ICNS) $(APP_BUNDLE)/Contents/Resources/AppIcon.icns
	@cp $(SWIFT_BINARY) $(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)
	@install_name_tool -add_rpath @executable_path/../Frameworks $(APP_BUNDLE)/Contents/MacOS/$(APP_NAME) 2>/dev/null
	@rm -rf $(APP_BUNDLE)/Contents/Frameworks
	@mkdir -p $(APP_BUNDLE)/Contents/Frameworks
	@ditto $(SPARKLE) $(APP_BUNDLE)/Contents/Frameworks/Sparkle.framework
	@cp $(SWIFT_BUILD_DIR)/$(HELPER) $(APP_BUNDLE)/Contents/Helpers/$(HELPER)
	@rm -rf $(APP_BUNDLE)/Contents/Helpers/$(MLX_HELPER).app
	@if [ -d $(MLX_APP) ]; then \
		ditto $(MLX_APP) $(APP_BUNDLE)/Contents/Helpers/$(MLX_HELPER).app; \
	else \
		echo "Without Whisper, Qwen3-ASR and the other MLX models in Compare Models. To add them, run 'make transcriber-mlx' first."; \
	fi
ifeq ($(strip $(SIGN_ID)),)
	@echo "⚠️  No \"TalkToMyMac Dev\" signing identity found — falling back to ad-hoc signing."
	@echo "   Permissions (Microphone, Accessibility) will be revoked on every rebuild."
	@echo "   Run 'make setup-signing' once to fix this permanently."
else
	@echo "Signing $(APP_BUNDLE) with identity $(SIGN_ID)…"
endif
	@# Debug symbols name every source file by its path on this Mac, so releases leave them out.
	@if [ -n "$(STRIP)" ]; then \
		for binary in MacOS/$(APP_NAME) Helpers/$(HELPER) Helpers/$(MLX_HELPER).app/Contents/MacOS/$(MLX_HELPER); do \
			[ ! -f $(APP_BUNDLE)/Contents/$$binary ] || strip -S $(APP_BUNDLE)/Contents/$$binary 2>/dev/null || exit 1; \
		done; \
	fi
	@bash scripts/sign-app.sh $(APP_BUNDLE) $(or $(strip $(SIGN_ID)),-) $(CODESIGN_IDENTIFIER)
	@echo "Built $(APP_BUNDLE)"

# The helper for the Compare Models window's MLX models. Run it once, and again when
# `transcriber-mlx/` or `Sources/TranscriberLoop` changes; `make build` then includes it.
transcriber-mlx:
	@xcrun metal --version >/dev/null 2>&1 || { \
		echo "Xcode's Metal toolchain is missing. Install it with: xcodebuild -downloadComponent MetalToolchain"; exit 1; }
	cd transcriber-mlx && xcodebuild build -quiet -scheme TranscriberMLX -configuration Release \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath .build/xcode \
		-skipPackagePluginValidation -skipMacroValidation \
		OTHER_CFLAGS='$$(inherited) -ffile-prefix-map=$(CURDIR)/='
	@rm -rf $(MLX_APP)
	@mkdir -p $(MLX_APP)/Contents/MacOS $(MLX_APP)/Contents/Resources
	@cp transcriber-mlx/Info.plist $(MLX_APP)/Contents/Info.plist
	@cp $(MLX_PRODUCTS)/$(MLX_HELPER) $(MLX_APP)/Contents/MacOS/$(MLX_HELPER)
	@cp -R $(MLX_PRODUCTS)/*.bundle $(MLX_APP)/Contents/Resources/
	@echo "Built $(MLX_APP). Run 'make build', 'make run' or 'make install' to include it."

# A real file target, so the .icns is only rebuilt when the master PNG changes.
# To change the artwork, edit scripts/generate-icon.swift and re-run it, or drop in any
# 1024×1024 PNG at $(ICON_SOURCE).
$(ICON_ICNS): $(ICON_SOURCE)
	@rm -rf build/AppIcon.iconset
	@mkdir -p build/AppIcon.iconset
	@for size in 16 32 128 256 512; do \
		sips -z $$size $$size $< --out build/AppIcon.iconset/icon_$${size}x$${size}.png >/dev/null; \
		sips -z $$((size * 2)) $$((size * 2)) $< --out build/AppIcon.iconset/icon_$${size}x$${size}@2x.png >/dev/null; \
	done
	@iconutil -c icns build/AppIcon.iconset -o $@
	@rm -rf build/AppIcon.iconset

# Verifies macOS, Xcode (opening its App Store page if it's missing), the active developer
# directory, the Xcode license and first-launch components. Run before `install` and `run`.
check-deps:
	@bash scripts/check-dependencies.sh

# One-time setup: creates a self-signed code-signing certificate so TCC permissions
# survive rebuilds. Prompts for your login password. Safe to re-run.
setup-signing:
	@bash scripts/setup-signing.sh

# First-time and repeat installs alike: ensure a signing identity exists, build, and copy
# the signed app into /Applications so it shows up with its icon in Finder, Spotlight,
# Launchpad and System Settings (Privacy & Security, Login Items).
#
# `build` runs via a recursive $(MAKE) because SIGN_ID is resolved when the Makefile is
# parsed — a plain prerequisite would still see the pre-setup (empty) identity and fall
# back to ad-hoc signing on the very first install. The running app is quit before building.
install: check-deps
	-@pkill -x $(APP_NAME) && sleep 0.5 || true
	@bash scripts/setup-signing.sh
	@$(MAKE) --no-print-directory build
	@echo "Installing to $(INSTALLED_APP)…"
	@rm -rf "$(INSTALLED_APP)"
	@ditto $(APP_BUNDLE) "$(INSTALLED_APP)"
	@$(LSREGISTER) -f "$(INSTALLED_APP)"
	@echo "✅ Installed $(INSTALLED_APP)"
	open "$(INSTALLED_APP)"

uninstall: check-deps
	-@pkill -x $(APP_NAME) && sleep 0.5 || true
	@if [ -d "$(INSTALLED_APP)" ]; then \
		$(LSREGISTER) -u "$(INSTALLED_APP)"; \
		rm -rf "$(INSTALLED_APP)"; \
		echo "Removed $(INSTALLED_APP)"; \
	else \
		echo "$(INSTALLED_APP) is not installed."; \
	fi
	@echo "Settings, recordings, and the signing certificate were left in place."

# `open` only re-activates an already-running instance, which would silently keep the old
# binary alive — quit it before building so the fresh build is what actually launches.
# `build` runs via $(MAKE) so the quit is guaranteed to happen first.
run: check-deps
	-@pkill -x $(APP_NAME) && sleep 0.5 || true
	@$(MAKE) --no-print-directory build
	open $(APP_BUNDLE)

test:
	swift test

# Tests the installer and the release checks. Installs nothing outside a temporary folder.
test-scripts:
	@bash scripts/test-install.sh
	@bash scripts/test-release.sh

# `make release VERSION=1.2.3` builds a release into build/release; `make publish` then puts it on
# GitHub, where the app finds it as an update. See docs/releasing.md.
release:
	@bash scripts/release.sh "$(VERSION)"

publish:
	@bash scripts/publish.sh "$(VERSION)"

# Prompt evals (standalone package in evals/, not part of the app). Runs a prompt over
# evals/cases/$(SUITE).jsonl with the on-device model and your dictionary. Extra flags go in
# ARGS, e.g. `make eval SUITE=coding ARGS="--judge --prompt draft.md"`. See evals/README.md.
SUITE ?= coding
eval:
	swift run --package-path evals ttm-eval evals/cases/$(SUITE).jsonl $(ARGS)

eval-test:
	swift test --package-path evals

clean:
	rm -rf build/
	rm -rf .build/ transcriber-mlx/.build/
