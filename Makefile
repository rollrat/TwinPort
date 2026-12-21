APP := build/TwinPort.app
BIN := $(APP)/Contents/MacOS/TwinPort

.PHONY: all check
all: $(BIN)

$(BIN): Sources/TwinPort.m Info.plist Makefile
	mkdir -p $(APP)/Contents/MacOS
	plutil -lint Info.plist
	cp Info.plist $(APP)/Contents/
	xcrun clang -fobjc-arc -Wall -O2 -mmacosx-version-min=13.0 $< \
		-framework Carbon -framework IOKit -framework Cocoa -framework ServiceManagement -o $@
	codesign --force --sign - $(APP)
	codesign --verify --strict $(APP)

check: all
	$(BIN) --check

.PHONY: test
test:
	mkdir -p build
	xcrun clang -fobjc-arc -Wall -mmacosx-version-min=13.0 Tests/Guide.m \
		-framework Carbon -framework IOKit -framework Cocoa -framework ServiceManagement -o build/GuideTests
	build/GuideTests
