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
	cp StandardOtter.icns "$(APP)/Contents/Resources/StandardOtter.icns"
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
