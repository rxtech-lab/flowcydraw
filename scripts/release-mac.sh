#!/bin/bash
set -euo pipefail
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM}" "${DEVELOPER_ID:?Set DEVELOPER_ID}" "${NOTARY_PROFILE:?Set NOTARY_PROFILE}"
out="$PWD/dist/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$out/stage"
xcodebuild archive -project ios/FlowcyDraw.xcodeproj -scheme FlowcyDrawMac -configuration Release ARCHS=arm64 -archivePath "$out/Mac.xcarchive" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="$DEVELOPER_ID" SPARKLE_FEED_URL="${SPARKLE_FEED_URL:?Set SPARKLE_FEED_URL}" SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:?Set SPARKLE_PUBLIC_ED_KEY}" CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER="${MAC_PROFILE:?Set MAC_PROFILE}"
app="$out/stage/FlowcyDraw.app"
ditto "$out/Mac.xcarchive/Products/Applications/FlowcyDraw.app" "$app"
"$(dirname "$0")/check-welcome.sh" "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$out/application.zip"
xcrun notarytool submit "$out/application.zip" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$app"
ln -s /Applications "$out/stage/Applications"
dmg="$out/FlowcyDraw.dmg"
hdiutil create -srcfolder "$out/stage" -volname FlowcyDraw -format UDZO "$dmg"
codesign -s "$DEVELOPER_ID" --timestamp "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
hdiutil verify "$dmg"
spctl -a -t open --context context:primary-signature -v "$dmg"
