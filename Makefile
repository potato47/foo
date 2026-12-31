CONFIG ?= Debug
DERIVED := build
XCODEBUILD := xcodebuild -project Foo.xcodeproj -scheme Foo -derivedDataPath $(DERIVED) -destination 'platform=macOS,arch=arm64' -quiet
APP := $(DERIVED)/Build/Products/$(CONFIG)/Foo.app

.PHONY: sidecar gen build test run stop install format e2e dist publish clean

sidecar: ## Bundle the program for AI models and the SDK for plugins, which needs Bun
	@rm -rf $(DERIVED)/sidecar $(DERIVED)/sdk
	@cd sidecar && bun install --frozen-lockfile --ignore-scripts --silent
	@cd sidecar && bun run --silent build >/dev/null
	@cp sidecar/runtime.json $(DERIVED)/sidecar/
	@cd sdk && bun run --silent build --outdir ../$(DERIVED)/sdk

gen: sidecar ## Generate Foo.xcodeproj from project.yml
	@xcodegen generate --quiet

build: gen ## Build the app (CONFIG=Debug|Release)
	@$(XCODEBUILD) -configuration $(CONFIG) build

test: ## Check the translations and run the unit tests
	@python3 scripts/strings.py
	@cd sidecar && bun install --frozen-lockfile --ignore-scripts --silent && bun run --silent check && bun test
	@cd sdk && bun run --silent check && bun test && bun run --silent build --outdir ../$(DERIVED)/sdk
	@cd Packages/FooKit && xcodebuild test -scheme FooKit-Package -destination 'platform=macOS,arch=arm64' -derivedDataPath ../../$(DERIVED)/tests -quiet

run: build stop ## Build and launch the app
	@open $(APP)

stop: ## Quit the development build
	@pkill -f "$(abspath $(APP))/Contents/MacOS/Foo" || true

install: ## Build Release and copy it to /Applications
	@$(MAKE) build CONFIG=Release
	@osascript -e 'if application id "dev.semicoder.foo" is running then tell application id "dev.semicoder.foo" to quit' >/dev/null 2>&1 || true
	@ditto $(DERIVED)/Build/Products/Release/Foo.app /Applications/Foo.app
	@open /Applications/Foo.app

e2e: ## Drive the development build through its CLI
	@scripts/e2e.sh $(APP)

dist: ## Test, then build the notarized disk image and its appcast in build/release
	@scripts/release.sh dist

publish: ## Publish what `make dist` has built on GitHub
	@scripts/release.sh publish

format:
	@swiftformat App CLI Packages scripts

clean:
	@rm -rf $(DERIVED) Foo.xcodeproj
