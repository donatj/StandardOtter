VERSION ?= 0.3.0
APP := release/Standard Otter.app

.PHONY: build test run clean release
build:
	swift build -c release --arch arm64 --arch x86_64
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	@set -e; \
	bin_dir="$$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"; \
	cp "$$bin_dir/StandardOtter" "$(APP)/Contents/MacOS/StandardOtter"; \
	for bundle in "$$bin_dir"/*.bundle; do \
		[ ! -d "$$bundle" ] || cp -R "$$bundle" "$(APP)/Contents/Resources/"; \
	done
	rm -rf .build/icon-resources
	mkdir -p .build/icon-resources
	xcrun actool "$(CURDIR)/StandardOtter.icon" --compile "$(CURDIR)/.build/icon-resources" \
		--platform macosx --target-device mac --minimum-deployment-target 26.0 \
		--app-icon StandardOtter --output-format human-readable-text \
		--output-partial-info-plist "$(CURDIR)/.build/icon-info.plist"
	rm -f .build/icon-resources/StandardOtter.icns "$(APP)/Contents/Resources/StandardOtter.icns"
	cp .build/icon-resources/Assets.car "$(APP)/Contents/Resources/Assets.car"
	cp scripts/Info.plist "$(APP)/Contents/Info.plist"
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" "$(APP)/Contents/Info.plist"

run: build
	open "$(APP)"

test:
	swift test

release: build
	tar -C release -cJf release/standard-otter-darwin.$(VERSION).tar.xz "Standard Otter.app"

clean:
	rm -rf .build release
