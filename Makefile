SHELL := /bin/bash
BUILD_ROOT ?= $(CURDIR)/.build
APPLE = xcodebuild $(XCODEBUILD_FLAGS) -project ios/FlowcyDraw.xcodeproj -derivedDataPath "$(BUILD_ROOT)/apple" -jobs 8 ARCHS=arm64
.PHONY: setup generate mac ios ios-device clip web api dev migrate test parity test-visual test-projects test-project-sync test-collaboration test-browser onboarding docker release-mac
setup:
	cd web && { test -f .env || cp .env.example .env; }
	cd web && npm ci
	cd web/api && go mod download
	cd ios && swift package resolve
	$(MAKE) generate
generate:
	cd ios && xcodegen generate
mac:
	$(APPLE) -scheme FlowcyDrawMac -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
	./scripts/check-welcome.sh "$(BUILD_ROOT)/apple/Build/Products/Debug/FlowcyDraw.app"
ios:
	$(APPLE) -scheme FlowcyDrawMobile -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
	./scripts/check-welcome.sh "$(BUILD_ROOT)/apple/Build/Products/Debug-iphonesimulator/FlowcyDraw.app"
ios-device:
	$(APPLE) -scheme FlowcyDrawMobile -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
	./scripts/check-welcome.sh "$(BUILD_ROOT)/apple/Build/Products/Release-iphoneos/FlowcyDraw.app"
clip:
	$(APPLE) -scheme FlowcyDrawAppClip -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
	./scripts/measure-clip.sh "$(BUILD_ROOT)/apple/Build/Products/Release-iphoneos/FlowcyDrawAppClip.app"
web:
	cd web && npm run dev
api:
	cd web/api && set -a && source ../.env && set +a && go run ./cmd/server
dev:
	cd web && docker compose up --build
migrate:
	cd web/api && set -a && source ../.env && set +a && go run ./cmd/server migrate
test:
	cd ios && swift test
	cd web && npm run typecheck && npm test
	cd web/api && go test -race ./...
test-projects:
	cd ios && swift test --filter 'discoveryAndReopen|editAndRestart|thousandProjectIndex|mediaAndOfflineLibrary'
test-project-sync:
	cd ios && swift test --filter 'syncMembership|cloudOrderAndAccountIsolation'
test-collaboration:
	cd ios && swift test --filter 'collaboration|browserEnvelope|roomQueue|roomUndo'
	cd web/api && go test -race ./...
	cd web && npm test
test-visual:
	cd web && node tests/visual.mjs "$(BUILD_ROOT)/visual"
	cd ios && FLOWCY_VISUAL="$(BUILD_ROOT)/visual" swift test $(SWIFT_TEST_FLAGS) --filter visualComparison
parity: test-visual
	mkdir -p "$(BUILD_ROOT)/roundtrip"
	cd ios && FLOWCY_ROUNDTRIP="$(BUILD_ROOT)/roundtrip" swift test --filter parity
	FLOWCY_ROUNDTRIP="$(BUILD_ROOT)/roundtrip" $(MAKE) test-browser
test-browser:
	mkdir -p "$(BUILD_ROOT)/browser"
	cd web && API_URL=http://127.0.0.1:8147 npm run build
	cd web/api && go test -c -o "$(BUILD_ROOT)/browser/browser.test" ./internal
	cd web && TMPDIR="$(BUILD_ROOT)/browser" node tests/browser.mjs
onboarding:
	./scripts/welcome.sh
docker:
	cd web && docker compose build
release-mac:
	./scripts/release-mac.sh
