VERSION ?= 0.3.0
APP := release/Standard Otter.app

.PHONY: build test run clean release
build:
	swift build -c release --arch arm64 --arch x86_64
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp .build/out/Products/Release/StandardOtter "$(APP)/Contents/MacOS/StandardOtter"
	cp StandardOtter.icns "$(APP)/Contents/Resources/StandardOtter.icns"
	cp scripts/Info.plist "$(APP)/Contents/Info.plist"
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" "$(APP)/Contents/Info.plist"
	@for bundle in .build/out/Products/Release/*.bundle; do [ ! -d "$$bundle" ] || cp -R "$$bundle" "$(APP)/Contents/Resources/"; done

run: build
	open "$(APP)"

test:
	swift test

release: build
	tar -C release -cJf release/standard-otter-darwin.$(VERSION).tar.xz "Standard Otter.app"

clean:
	rm -rf .build release
