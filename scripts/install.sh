#!/bin/bash
# Builds BitView from this clone and installs it. Running it again updates the installed copy.
# Needs no sudo, and changes no security setting.
#
#   scripts/install.sh                   check, build, install into /Applications, register
#   scripts/install.sh --check           only check this Mac
#   scripts/install.sh --set-default     open .md and .markdown files with the installed app
#                                        (ask the Mac's user first)
#   scripts/install.sh --uninstall       remove the installed app
#   --install-dir <folder>               use another folder than /Applications, with any of the above
#
# Must stay compatible with the bash 3.2 that ships with macOS.
set -euo pipefail

BUNDLE_ID="com.ayequill.bitview"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
# Outside the project and every folder macOS guards with a permission dialog.
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/bitview-install"
LOG="${TMPDIR:-/tmp}/bitview-install.log"

say() { printf '==> %s\n' "$1"; }
die() {
    printf 'error: %s\n' "$1" >&2
    exit 1
}
usage() {
    echo "usage: scripts/install.sh [--check | --set-default | --uninstall] [--install-dir <folder>]" >&2
    exit 2
}

mode="install"
install_dir="/Applications"
while [ $# -gt 0 ]; do
    case $1 in
        --check) mode="check" ;;
        --set-default) mode="set-default" ;;
        --uninstall) mode="uninstall" ;;
        --install-dir)
            [ $# -ge 2 ] || usage
            install_dir=$2
            shift
            ;;
        *) usage ;;
    esac
    shift
done

[ "$(uname -s)" = "Darwin" ] || die "BitView is a macOS app; this is $(uname -s)."
[ "$(id -u)" -ne 0 ] || die "do not run this with sudo or as root."

# A relative --install-dir is relative to where the script was called from.
case $install_dir in /*) ;; *) install_dir="$PWD/$install_dir" ;; esac
app="${install_dir%/}/BitView.app"
cd "$(dirname "$0")/.."

# Uses the Xcode in /Applications when the command line tools are selected instead, without sudo.
if ! xcodebuild -version >/dev/null 2>&1 && [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

check_mac() {
    local macos xcode
    [ "$(uname -m)" = "arm64" ] || die "BitView needs a Mac with Apple silicon; this one is $(uname -m)."
    macos=$(sw_vers -productVersion)
    [ "${macos%%.*}" -ge 26 ] || die "BitView needs macOS 26 or later; this Mac has $macos. Update macOS in System Settings."
    xcode=$(xcodebuild -version 2>/dev/null | awk 'NR == 1 { print $2 }') || xcode=""
    [ -n "$xcode" ] || die "Xcode is not installed. Install it from the App Store, open it once, then run this again."
    [ "${xcode%%.*}" -ge 27 ] || die "BitView needs Xcode 27 or later; this Mac has $xcode. Update Xcode in the App Store."
    xcodebuild -license check >/dev/null 2>&1 ||
        die "the Xcode licence is not accepted. The Mac's user has to run: sudo xcodebuild -license accept"
    xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1 ||
        die "Xcode has not finished setting up. The Mac's user has to open Xcode once, or run: sudo xcodebuild -runFirstLaunch"
    command -v xcodegen >/dev/null ||
        die "XcodeGen is not installed. With Homebrew: brew install xcodegen (Homebrew: https://brew.sh)"
    say "macOS $macos ($(uname -m)), Xcode $xcode, XcodeGen $(xcodegen --version | awk '{ print $NF }')"
}

require_not_running() {
    if pgrep -f "$app/Contents/MacOS/" >/dev/null; then
        die "BitView is running from $app. Quit it, so nothing unsaved is lost, then run this again."
    fi
}

# Never replace or delete something that is not BitView.
require_ours() {
    local found
    found=$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null) || found=""
    [ "$found" = "$BUNDLE_ID" ] || die "$app exists but is not BitView (bundle id '${found:-unknown}'). It was left alone."
}

logged() { # what command...
    local what=$1
    shift
    if ! "$@" >>"$LOG" 2>&1; then
        grep -E 'error:' "$LOG" | head -20 >&2 || tail -20 "$LOG" >&2
        die "$what failed. Full log: $LOG"
    fi
}

build_and_install() {
    check_mac
    [ -d "$install_dir" ] || mkdir -p "$install_dir" 2>/dev/null || die "cannot create $install_dir."
    [ -w "$install_dir" ] ||
        die "no permission to write to $install_dir. Use --install-dir \"\$HOME/Applications\" instead."
    if [ -e "$app" ]; then
        require_ours
        require_not_running
    fi

    : >"$LOG"
    say "generating the Xcode project"
    logged "xcodegen" xcodegen generate
    say "building (the first build downloads two packages from GitHub and takes several minutes)"
    logged "the build" xcodebuild -project BitView.xcodeproj -scheme BitView -configuration Release \
        -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$DERIVED" build
    local built="$DERIVED/Build/Products/Release/BitView.app"
    logged "checking the signature of the built app" codesign --verify --deep --strict "$built"

    say "installing $app"
    require_not_running
    local staging="${install_dir%/}/.bitview-install.$$"
    mkdir "$staging"
    ditto "$built" "$staging/BitView.app" || { rm -rf "$staging"; die "could not copy the app to $install_dir."; }
    if [ -e "$app" ]; then
        mv "$app" "$staging/previous.app" || { rm -rf "$staging"; die "could not replace $app."; }
    fi
    if ! mv "$staging/BitView.app" "$app"; then
        [ -e "$staging/previous.app" ] && mv "$staging/previous.app" "$app"
        die "could not move the new app into place; the previous one, if any, is in $app or $staging."
    fi
    rm -rf "$staging"

    say "removing the build copy, so macOS does not open that one"
    "$LSREGISTER" -u "$built" >>"$LOG" 2>&1 || true
    rm -rf "$DERIVED"

    say "registering with macOS"
    logged "registering the app" "$LSREGISTER" -f "$app"
    logged "registering the Quick Look extension" pluginkit -a "$app/Contents/PlugIns/BitViewQuickLook.appex"

    say "installed $app"
}

set_default() {
    [ -e "$app" ] || die "$app is not installed. Run scripts/install.sh first."
    require_ours
    say "setting BitView as the default app for .md and .markdown files"
    xcrun swift - "$app" <<'SWIFT' || die "macOS did not change the default app. Set it in Finder: Get Info on a .md file, Open with, BitView, Change All."
import AppKit
import UniformTypeIdentifiers

let app = URL(filePath: CommandLine.arguments[1])

// A function, so Swift picks the async call and the script waits for macOS.
func makeDefault() async -> Bool {
    var done = true
    for type in Set(["md", "markdown"].compactMap { UTType(filenameExtension: $0) }) {
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
            print("\(type.identifier) now opens with \(NSWorkspace.shared.urlForApplication(toOpen: type)?.path ?? "nothing")")
        } catch {
            print("\(type.identifier): \(error.localizedDescription)")
            done = false
        }
    }
    return done
}

exit(await makeDefault() ? 0 : 1)
SWIFT
}

uninstall() {
    if [ ! -e "$app" ]; then
        say "$app is not there; nothing to remove"
        return
    fi
    require_ours
    require_not_running
    "$LSREGISTER" -u "$app" >/dev/null 2>&1 || true
    rm -rf "$app" || die "could not remove $app."
    say "removed $app. Your documents are untouched; settings and themes stay in ~/Library/Containers/$BUNDLE_ID"
}

case $mode in
    check) check_mac ;;
    install) build_and_install ;;
    set-default) set_default ;;
    uninstall) uninstall ;;
esac
