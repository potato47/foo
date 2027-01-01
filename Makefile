CONFIG ?= Debug
DERIVED := build
XCODEBUILD := xcodebuild -project Foo.xcodeproj -scheme Foo -derivedDataPath $(DERIVED) -destination 'platform=macOS,arch=arm64' -quiet
APP := $(DERIVED)/Build/Products/$(CONFIG)/Foo.app
TYPESCRIPT := sidecar sdk examples scripts

.PHONY: sidecar gen build test bun-version run stop install format lint e2e dist publish clean

sidecar: ## Bundle the program for AI models and the SDK for plugins, which needs Bun
	@rm -rf $(DERIVED)/sidecar $(DERIVED)/sdk
	@cd sidecar && bun install --frozen-lockfile --ignore-scripts --silent
	@cd sidecar && bun run --silent build >/dev/null
	@cd sdk && bun run --silent build --outdir ../$(DERIVED)/sdk

gen: sidecar ## Generate Foo.xcodeproj from project.yml
	@xcodegen generate --quiet

build: gen ## Build the app (CONFIG=Debug|Release)
	@$(XCODEBUILD) -configuration $(CONFIG) build

test: bun-version ## Check the translations and the TypeScript, and run the unit tests
	@python3 scripts/strings.py
	@bun fmt --check $(TYPESCRIPT)
	@bun lint --max-warnings=0 $(TYPESCRIPT)
	@cd sidecar && bun install --frozen-lockfile --ignore-scripts --silent && bun check && bun test
	@cd sdk && bun check && bun test && bun run --silent build --outdir ../$(DERIVED)/sdk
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

format: bun-version ## Format the Swift and the TypeScript
	@swiftformat App CLI Packages scripts
	@bun fmt $(TYPESCRIPT)

lint: bun-version ## Fix what Bun can in the TypeScript, and show the rest
	@bun lint --fix --max-warnings=0 $(TYPESCRIPT)

# Another version may format and check differently, and plugins run with this one.
bun-version:
	@bun scripts/bun-version.ts

clean:
	@rm -rf $(DERIVED) Foo.xcodeproj
