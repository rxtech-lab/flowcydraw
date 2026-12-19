#!/bin/bash
set -euo pipefail
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM}" "${DEVELOPER_ID:?Set DEVELOPER_ID}" "${NOTARY_PROFILE:?Set NOTARY_PROFILE}"
out="$PWD/dist/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$out/stage"
if [[ ${VERIFY_LOCAL_ONLY:-0} == 1 ]]; then
  settings=(CLOUD_ENABLED=NO FLOWCY_MAC_ENTITLEMENTS=FlowcyDraw/Local.entitlements)
else
  settings=("FLOWCY_MAC_PROFILE=${MAC_PROFILE:?Set MAC_PROFILE}")
fi
if [[ -n "${RELEASE_TAG:-}" ]]; then
  settings+=("MARKETING_VERSION=${RELEASE_TAG#v}" "CURRENT_PROJECT_VERSION=${GITHUB_RUN_NUMBER:?}")
fi
# Only the main app uses the iCloud profile. Quick Look has its own bundle ID.
xcodebuild archive -quiet -skipPackagePluginValidation \
  -project ios/FlowcyDraw.xcodeproj -scheme FlowcyDrawDirect -configuration Release \
  -destination 'generic/platform=macOS' ARCHS=arm64 -archivePath "$out/Mac.xcarchive" \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="$DEVELOPER_ID" \
  SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-}" SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-}" \
  CODE_SIGN_STYLE=Manual \
  "${settings[@]}"
app="$out/stage/FlowcyDraw.app"
ditto "$out/Mac.xcarchive/Products/Applications/FlowcyDrawDirect.app" "$app"
"$(dirname "$0")/check-welcome.sh" "$app"

# Retain Xcode's entitlements when re-sealing the app after nested signing.
codesign -d --entitlements "$out/signed.plist" --xml "$app"
sign() {
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$@"
}
sparkle="$app/Contents/Frameworks/Sparkle.framework"
for helper in "$sparkle"/Versions/Current/{XPCServices/*.xpc,Updater.app,Autoupdate}; do
  sign "$helper"
done
sign "$sparkle"

# Apple's notary service also inspects Mach-O executables inside npm tarballs.
tools="$app/Contents/Resources/MotionSwift_MotionCompiler.bundle/Contents/Resources/Resources/Toolchains"
for archive in "$tools"/{esbuild,typescript-typescript}-darwin-*.tgz; do
  unpacked=$(mktemp -d "$out/toolchain.XXXXXX")
  tar -xzf "$archive" -C "$unpacked"
  case "${archive##*/}" in
    esbuild-*) binary="$unpacked/package/bin/esbuild" ;;
    typescript-*) binary="$unpacked/package/lib/tsc" ;;
  esac
  echo "Signing ${archive##*/}"
  sign "$binary"
  codesign --verify --strict "$binary"
  COPYFILE_DISABLE=1 tar -czf "$unpacked/signed.tgz" -C "$unpacked" package
  mv "$unpacked/signed.tgz" "$archive"
done

if [[ ${VERIFY_LOCAL_ONLY:-0} != 1 ]]; then
  /usr/libexec/PlistBuddy -c 'Print :com.apple.developer.icloud-container-identifiers:0' "$out/signed.plist" | grep -Fx iCloud.app.flowcy.draw
  /usr/libexec/PlistBuddy -c 'Print :com.apple.developer.associated-domains' "$out/signed.plist" | grep -F applinks:draw.flowcy.app
fi
sign --entitlements "$out/signed.plist" "$app"
codesign --verify --deep --strict "$app"
codesign -d --entitlements "$out/resealed.plist" --xml "$app"
diff -u "$out/signed.plist" "$out/resealed.plist"

notarize() {
  local result="$1.notary.json"
  local auth=(--keychain-profile "$NOTARY_PROFILE")
  if [[ -n "${NOTARY_KEYCHAIN:-}" ]]; then
    auth+=(--keychain "$NOTARY_KEYCHAIN")
  fi
  xcrun notarytool submit "$1" "${auth[@]}" --wait --output-format json > "$result"
  cat "$result"
  if [[ $(plutil -extract status raw "$result") != Accepted ]]; then
    xcrun notarytool log "$(plutil -extract id raw "$result")" "${auth[@]}"
    exit 1
  fi
}
ditto -c -k --keepParent "$app" "$out/application.zip"
notarize "$out/application.zip"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl -a -t execute -v "$app"
ln -s /Applications "$out/stage/Applications"
dmg="$out/FlowcyDraw.dmg"
hdiutil create -srcfolder "$out/stage" -volname FlowcyDraw -format UDZO "$dmg"
codesign -s "$DEVELOPER_ID" --timestamp "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
hdiutil verify "$dmg"
spctl -a -t open --context context:primary-signature -v "$dmg"
