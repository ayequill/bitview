#!/bin/bash
# Packages the verified Release app as build/dist/BitView-<version>.dmg with a SHA-256 file.
# Run scripts/verify.sh on a committed tree first; this refuses any other build.
#
# Must stay compatible with the bash 3.2 that ships with macOS.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/release/Build/Products/Release/BitView.app"
# Written by verify.sh when everything passes: the commit and the signature hash of the app.
STAMP="build/release/verified"

die() {
    printf 'error: %s\n' "$1" >&2
    exit 1
}

changes=$(git status --porcelain)
[ -z "$changes" ] || die "the tree has uncommitted changes; commit them and run scripts/verify.sh again."
[ -d "$APP" ] || die "there is no Release app at $APP; run scripts/verify.sh first."
[ -s "$STAMP" ] || die "the app has not passed verification; run scripts/verify.sh first."
read -r verified_commit verified_hash <"$STAMP"
[ "$verified_commit" = "$(git rev-parse HEAD)" ] ||
    die "verification was for commit $verified_commit, not HEAD; run scripts/verify.sh again."
# Check the copy that goes into the image, so a build running meanwhile cannot slip in.
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
app="$staging/BitView.app"
ditto "$APP" "$app"

[ -z "$(find "$app" -name '*.debug.dylib' -o -name '__preview.dylib')" ] || die "$app is a Debug build."
codesign --verify --deep --strict "$app" || die "the signature of $app is not valid."
hash=$(codesign -dvvv "$app" 2>&1 | awk -F= '/^CDHash=/ { print $2 }')
[ "$hash" = "$verified_hash" ] || die "$app is not the app that was verified; run scripts/verify.sh again."

# project.yml is the one place the version is set.
version=$(awk -F '"' '/^ *MARKETING_VERSION:/ { print $2 }' project.yml)
build=$(awk -F '"' '/^ *CURRENT_PROJECT_VERSION:/ { print $2 }' project.yml)
for bundle in "$app" "$app/Contents/PlugIns/BitViewQuickLook.appex"; do
    found=$(plutil -extract CFBundleShortVersionString raw "$bundle/Contents/Info.plist")
    found_build=$(plutil -extract CFBundleVersion raw "$bundle/Contents/Info.plist")
    [ "$found ($found_build)" = "$version ($build)" ] ||
        die "${bundle##*/} is version $found ($found_build); project.yml says $version ($build)."
    archs=$(lipo -archs "$bundle/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$bundle/Contents/Info.plist")")
    [ "$archs" = "arm64" ] || die "${bundle##*/} is built for '$archs'; this release is Apple silicon (arm64) only."
done

# Exact entitlements, no web or network code, no fonts, licences included.
scripts/verify.sh --app "$app" || die "the bundle checks failed."

name="BitView-$version.dmg"
ln -s /Applications "$staging/Applications"
mkdir -p build/dist
rm -f "build/dist/$name" "build/dist/$name.sha256"
hdiutil create -quiet -volname "BitView $version" -srcfolder "$staging" -fs HFS+ -format UDZO "build/dist/$name"
(cd build/dist && shasum -a 256 "$name" >"$name.sha256")

printf '\nbuild/dist/%s (version %s, build %s, Apple silicon)\n' "$name" "$version" "$build"
cat "build/dist/$name.sha256"
