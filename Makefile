# SPDX-License-Identifier: GPL-3.0-only
APP := build/KeyFill.app
FLAGS := -fobjc-arc -Wno-deprecated-declarations -framework Cocoa -framework Carbon -framework Security

.PHONY: build test
build:
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp Resources/Info.plist $(APP)/Contents/
	cp Resources/KeyFill.icns Resources/KeyFillMenuTemplate*.png $(APP)/Contents/Resources/
	xcrun clang $(FLAGS) Sources/main.m -o $(APP)/Contents/MacOS/KeyFill
	codesign --force --sign - --options runtime $(APP)
	codesign --verify --strict $(APP)
	plutil -lint Resources/*.plist

test:
	mkdir -p build
	xcrun clang $(FLAGS) Tests/Tests.m -o build/Tests
	./build/Tests

.PHONY: dmg
dmg:
	$(MAKE) build FLAGS="$(FLAGS) -arch arm64 -arch x86_64 -mmacosx-version-min=13.0"
	bash package.sh
