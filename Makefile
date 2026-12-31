SWIFTC = xcrun swiftc -module-cache-path build/cache -enable-bare-slash-regex -target arm64-apple-macosx27.0
APP = build/Sentinel Beeps.app
CORE = Sources/Monitor.swift Sources/Speaker.swift Sources/Siren.swift Sources/Messages.swift Sources/ReplyInbox.swift Sources/ReplyChallenge.swift
SIGN_IDENTITY ?= -

.PHONY: all app test probe verify
all: app test verify

app: build/SentinelBeeps build/Sentinel.icns Resources/Info.plist Resources/Message.applescript Resources/Entitlements.plist
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp build/SentinelBeeps "$(APP)/Contents/MacOS/"
	cp Resources/Info.plist "$(APP)/Contents/"
	cp Resources/Message.applescript build/Sentinel.icns "$(APP)/Contents/Resources/"
	codesign --force --options runtime --sign "$(SIGN_IDENTITY)" --entitlements Resources/Entitlements.plist "$(APP)"

build/SentinelBeeps: $(wildcard Sources/*.swift)
	mkdir -p build
	$(SWIFTC) -O $^ -o $@

build/Sentinel.icns: Tools/Icon.swift
	mkdir -p build/Sentinel.iconset
	$(SWIFTC) $< -o build/icon
	build/icon build/Sentinel.iconset
	iconutil -c icns build/Sentinel.iconset -o $@

test: build/tests
	build/tests

build/tests: $(CORE) Tests/Tests.swift Tests/ReplyTests.swift
	mkdir -p build
	$(SWIFTC) $^ -o $@

probe: build/probe
	build/probe

build/probe: $(CORE) Tests/Probe.swift
	mkdir -p build
	$(SWIFTC) $^ -o $@

verify: app
	plutil -lint "$(APP)/Contents/Info.plist" Resources/Entitlements.plist
	codesign --verify --strict --verbose=2 "$(APP)"
