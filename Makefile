HEAD := $(shell git describe --tags 2>/dev/null || git rev-parse --short HEAD 2>/dev/null || echo unknown)
ifneq ($(shell test -n "$$(git status --porcelain --untracked-files=normal 2>/dev/null)" && echo dirty),)
HEAD := $(HEAD)-dirty
endif
VERSION ?= $(or $(shell git describe --tags 2>/dev/null | sed -nE 's/^v?([0-9]+\.[0-9]+\.[0-9]+)(-.*)?$$/\1/p'),$(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' scripts/Info.plist))
APP := release/Standard Otter.app
CODESIGN_IDENTITY ?= Developer ID Application: JESSE GORDON DONAT (NBWN497MH2)
NOTARY_PROFILE ?= notarytool-profile
NOTARY_IMAGE := release/notarization.dmg
RELEASE_IMAGE := release/standard-otter-darwin.$(HEAD).dmg

.PHONY: build
build:
	rm -rf "$(APP)"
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

.PHONY: run
run: build
	open "$(APP)"

.PHONY: test
test:
	swift test

.PHONY: release
release: build
	rm -f "$(NOTARY_IMAGE)" "$(RELEASE_IMAGE)"
	codesign --force --timestamp --options runtime --sign "$(CODESIGN_IDENTITY)" "$(APP)"
	codesign --verify --deep --strict --verbose=2 "$(APP)"
	hdiutil create -volname "Standard Otter" -srcfolder "$(APP)" -format UDZO "$(NOTARY_IMAGE)"
	codesign --timestamp --sign "$(CODESIGN_IDENTITY)" --identifier com.donatstudios.StandardOtter.dmg "$(NOTARY_IMAGE)"
	codesign --verify --strict --verbose=2 "$(NOTARY_IMAGE)"
	xcrun notarytool submit "$(NOTARY_IMAGE)" --keychain-profile "$(NOTARY_PROFILE)" --wait
	xcrun stapler staple "$(NOTARY_IMAGE)"
	xcrun stapler validate "$(NOTARY_IMAGE)"
	mv "$(NOTARY_IMAGE)" "$(RELEASE_IMAGE)"

.PHONY: clean
clean:
	rm -rf .build release
