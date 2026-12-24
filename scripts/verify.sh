#!/bin/bash
# Verifies BitView. Prints a PASS/FAIL line per check and stops after the first
# category that fails.
#
#   scripts/verify.sh                  everything
#   scripts/verify.sh --app <path>     only the bundle checks, against a built or installed app
#
# Must stay compatible with the bash 3.2 that ships with macOS.
set -uo pipefail

EXTENSION="Contents/PlugIns/BitViewQuickLook.appex"
# Metric name and exclusive upper limit in milliseconds.
PERF_LIMITS="open_1mb:1000 keystroke_p95:16 scroll_p95:16"
TEST_TARGETS="BitViewKitTests QuoinCoreTests QuoinRenderTests BitViewTests"
# The exact entitlements a shipped build may carry; anything else, such as the ones
# test builds add, is a failure.
APP_ENTITLEMENTS='{
    "com.apple.security.app-sandbox": true,
    "com.apple.security.files.user-selected.read-write": true,
    "com.apple.security.files.bookmarks.app-scope": true,
    "com.apple.security.print": true,
    "com.apple.security.temporary-exception.files.absolute-path.read-only": ["/"]
}'
EXTENSION_ENTITLEMENTS='{
    "com.apple.security.app-sandbox": true,
    "com.apple.security.files.user-selected.read-only": true
}'
# Packages of our own; every other directory in Packages/ is vendored and needs a LICENSE.
OWN_PACKAGE="Packages/BitViewKit"
CHECKOUTS="build/release/SourcePackages/checkouts"

failed=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; failed=1; }
section() { printf '\n== %s\n' "$1"; category=$1; }
end_section() {
    if [ "$failed" -ne 0 ]; then
        printf '\nverify: FAILED (%s)\n' "$category"
        exit 1
    fi
}

check_entitlements() { # bundle label expected
    local json difference
    if ! json=$(codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - 2>/dev/null); then
        fail "$2: cannot read entitlements (unsigned, or signed without any)"
        return
    fi
    difference=$(jq -r --argjson want "$3" '
        . as $have
        | (($want + $have) | keys[]) as $key
        | select(($have | has($key)) != ($want | has($key)) or $have[$key] != $want[$key])
        | if ($want | has($key) | not) then "unexpected \($key) = \($have[$key] | tojson)"
          elif ($have | has($key) | not) then "missing \($key)"
          else "\($key) is \($have[$key] | tojson), expected \($want[$key] | tojson)" end' <<<"$json")
    if [ -z "$difference" ]; then
        pass "$2: entitlements are exactly the expected list"
    else
        fail "$2: entitlements differ:"
        sed 's/^/        /' <<<"$difference"
    fi
}

check_linked_libraries() { # app
    local file libraries count=0 offenders=0
    while IFS= read -r -d '' file; do
        case $(file -b "$file") in *Mach-O*) ;; *) continue ;; esac
        count=$((count + 1))
        if ! libraries=$(otool -L "$file"); then
            fail "otool cannot read ${file#"$1"/}"
            offenders=1
        elif grep $'^\t' <<<"$libraries" | grep -qE 'WebKit|/(CF)?Network\.framework/'; then
            fail "links WebKit or a networking framework: ${file#"$1"/}"
            offenders=1
        fi
    done < <(find "$1" -type f -print0)
    if [ "$count" -eq 0 ]; then
        fail "linked libraries: no Mach-O file found"
    elif [ "$offenders" -eq 0 ]; then
        pass "linked libraries: none of $count Mach-O files links WebKit or Network"
    fi
}

check_fonts() { # label directory...
    local label=$1 fonts
    shift
    fonts=$(find "$@" -name .build -prune -o -type f \( -iname '*.ttf' -o -iname '*.otf' -o -iname '*.ttc' \
        -o -iname '*.woff' -o -iname '*.woff2' -o -iname '*.pfb' -o -iname '*.dfont' \) -print)
    if [ -z "$fonts" ]; then
        pass "no font files in $label"
    else
        fail "font files in $label:"
        sed 's/^/        /' <<<"$fonts"
    fi
}

# MIT (and the Apache and BSD dependencies) require the licence text to travel with the app.
check_licences() { # app
    local shipped source directory name text found checked=0
    shipped=$(find "$1/Contents/Resources" -type f \( -iname '*.txt' -o -iname '*.md' -o -iname 'LICEN*' \) \
        -exec cat {} + | tr -d '[:space:]')
    for directory in Packages/*/ "$CHECKOUTS"/*/; do
        directory=${directory%/}
        [ "$directory" = "$OWN_PACKAGE" ] && continue
        name=${directory##*/}
        found=""
        for source in "$directory/LICENSE" "$directory/LICENSE.txt" "$directory/COPYING"; do
            [ -s "$source" ] && found=$source && break
        done
        if [ -z "$found" ]; then
            fail "licence $name: no licence file in $directory"
            continue
        fi
        checked=$((checked + 1))
        text=$(tr -d '[:space:]' <"$found")
        case $shipped in
            *"$text"*) pass "licence $name: full text is in the app" ;;
            *) fail "licence $name: the text of $found is not in the app's Resources" ;;
        esac
    done
    # Three vendored packages plus swift-markdown and swift-cmark.
    [ "$checked" -ge 5 ] || fail "licences: only $checked found; dependency sources are read from $CHECKOUTS (run a full verify first)"
}

# The shipped app must not name the Mac or the person that built it. Reads the raw bytes of every
# file, and file names and link targets.
check_private_paths() { # app
    local user hits
    user=$(id -un)
    hits=$({
        LC_ALL=C grep -rlaF -e /Users/ -e "$user" "$1"
        find "$1" -type l -exec readlink {} + | grep -F -e /Users/ -e "$user"
        (cd "$1" && find . -print | grep -F -e "$user")
    } 2>/dev/null)
    if [ -z "$hits" ]; then
        pass "no home-folder path or user name anywhere in the bundle"
    else
        fail "the bundle contains /Users/ or the user name:"
        sed 's/^/        /' <<<"$hits"
    fi
}

check_bundle() { # app
    section "bundle"
    if [ ! -d "$1" ]; then
        fail "no app bundle at $1"
        end_section
    fi
    check_entitlements "$1" "app" "$APP_ENTITLEMENTS"
    if [ -d "$1/$EXTENSION" ]; then
        pass "Quick Look extension is embedded"
    else
        fail "Quick Look extension is missing ($EXTENSION)"
    fi
    local nested
    while IFS= read -r -d '' nested; do
        check_entitlements "$nested" "${nested##*/}" "$EXTENSION_ENTITLEMENTS"
    done < <(find "$1/Contents" -type d \( -name '*.appex' -o -name '*.xpc' \) -print0)
    check_linked_libraries "$1"
    check_fonts "the app bundle" "$1"
    check_private_paths "$1"
    end_section
}

check_sources() {
    section "source scan"
    local files entry name pattern hits
    files=$(find . \( -path ./.git -o -path ./.scratch -o -path ./build -o -name .build -o -name DerivedData \) -prune \
        -o -type f \( -name '*.swift' -o -name '*.m' -o -name '*.mm' -o -name '*.h' -o -name '*.c' -o -name '*.cpp' \) -print)
    if [ -z "$files" ]; then
        fail "no source files found"
        end_section
    fi
    for entry in \
        'import WebKit=(import[[:space:]]+([a-z]+[[:space:]]+)?|#(import|include)[[:space:]]*<)WebKit([^A-Za-z0-9_]|$)' \
        'WKWebView=WKWebView' \
        'URLSession=URLSession' \
        'NSURLConnection=NSURLConnection' \
        'NWConnection=NWConnection' \
        'import Network=(import[[:space:]]+([a-z]+[[:space:]]+)?|#(import|include)[[:space:]]*<)Network([^A-Za-z0-9_]|$)'; do
        name=${entry%%=*}
        pattern=${entry#*=}
        hits=$(tr '\n' '\0' <<<"$files" | xargs -0 grep -nHE "$pattern")
        if [ -z "$hits" ]; then
            pass "no '$name' in our sources"
        else
            fail "'$name' found:"
            sed 's/^/        /' <<<"$hits"
        fi
    done
    local directory
    for directory in Packages/*/; do
        directory=${directory%/}
        [ "$directory" = "$OWN_PACKAGE" ] && continue
        if [ -s "$directory/LICENSE" ]; then
            pass "$directory has a LICENSE"
        else
            fail "$directory has no LICENSE"
        fi
    done
    check_fonts "our sources and vendored packages" App QuickLook Packages
    end_section
}

# Tests are built and run from a copy of the sources outside the project. Under ~/Documents, Desktop
# or Downloads, the test host and xctest (package tests read fixtures by source path) stop on a macOS
# permission dialog, which a new ad-hoc signed build raises again.
TEST_SOURCE="$HOME/Library/Developer/Xcode/DerivedData/bitview-verify-source"
TEST_DERIVED="$HOME/Library/Developer/Xcode/DerivedData/bitview-verify-tests"

# A test host waiting on a macOS permission dialog never finishes by itself.
TEST_TIME_LIMIT=${VERIFY_TEST_TIME_LIMIT:-1800}

# The tests a log shows as started and never finished, for XCTest and Swift Testing.
unfinished_tests() { # log
    awk '
        /^Test Case .* started\.$/ { name = $0; sub(/^Test Case \047/, "", name); sub(/\047 started\.$/, "", name); running[name] = 1 }
        /^Test Case .* (passed|failed|skipped) \(/ { name = $0; sub(/^Test Case \047/, "", name); sub(/\047 (passed|failed|skipped) .*$/, "", name); delete running[name] }
        /^◇ Test .* started\.$/ && !/^◇ Test (run|case) / { name = $0; sub(/^◇ Test /, "", name); sub(/ started\.$/, "", name); running[name] = 1 }
        /^(✔|✘|➜) Test .* (passed|failed|skipped)/ { name = $0; sub(/^[^ ]+ Test /, "", name); sub(/ (with [0-9]+ test cases )?(passed|failed|skipped).*$/, "", name); delete running[name] }
        END { for (name in running) print name }
    ' "$1"
}

run_tests_limited() { # label log command...
    local label=$1 log=$2 status
    shift 2
    # --foreground is not used: the whole process group of xcodebuild has to stop.
    /usr/bin/timeout -k 30 "$TEST_TIME_LIMIT" "$@" >"$log" 2>&1
    status=$?
    if [ "$status" -eq 0 ]; then
        pass "$label"
    elif [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then
        fail "$label: stopped after ${TEST_TIME_LIMIT} s (log: $log). A macOS permission dialog may be waiting on screen."
        printf '        running when stopped:\n'
        unfinished_tests "$log" | sed 's/^/          /'
        # The test host is started by testmanagerd, so it is not stopped with xcodebuild.
        pkill -f "$TEST_DERIVED/Build/Products/.*/BitView.app/Contents/MacOS/" 2>/dev/null
    else
        fail "$label (log: $log)"
        grep -E '(error:|✘|\*\* [A-Z ]+ FAILED)' "$log" | head -40 | sed 's/^/        /'
    fi
}

run_logged() { # label log command...
    local label=$1 log=$2
    shift 2
    if "$@" >"$log" 2>&1; then
        pass "$label"
    else
        fail "$label (log: $log)"
        grep -E '(error:|✘|\*\* [A-Z ]+ FAILED)' "$log" | head -40 | sed 's/^/        /'
    fi
}

XCODE=(xcodebuild -project BitView.xcodeproj -scheme BitView -configuration Release
    -destination 'platform=macOS,arch=arm64')

# Writes "<Target>/<Suite>/<test><TAB><result>" for every test case in the result bundle.
test_results() {
    xcrun xcresulttool get test-results tests --path build/test.xcresult --compact | jq -r '
        .. | objects | select(.nodeType == "Unit test bundle") | .name as $target
        | .. | objects | select(.nodeType == "Test Case")
        | "\($target)/\(.nodeIdentifier | sub("\\(.*$"; ""))\t\(.result)"'
}

# AppKit can swallow an exception, or xcodebuild restart a crashed host, and every test still pass.
CRASH_SIGNS='HIExceptions\] FAULT|\*\*\* Terminating app due to uncaught exception'
CRASH_SIGNS+='|Restarting after unexpected exit|Early unexpected exit|Test crashed with signal'
CRASH_SIGNS+='|[Tt]est (runner|host)( process)? (crashed|exited|hung|restarted)|Lost connection to (the )?test|Crash: BitView'

check_test_log() { # log
    local hits
    if [ ! -s "$1" ]; then
        fail "crash scan: no test log at $1"
        return
    fi
    hits=$(grep -nE "$CRASH_SIGNS" "$1")
    if [ -z "$hits" ]; then
        pass "no swallowed exception, crash or test host restart in $1"
    else
        fail "exception, crash or test host restart in $1:"
        cut -c1-400 <<<"$hits" | sed 's/^/        /'
    fi
}

check_tests() {
    section "tests, required tests, performance and licences"
    load_before=$(sysctl -n vm.loadavg)
    rm -rf build/test.xcresult
    # Release, so the performance tests measure optimised code. Serial, so they are not disturbed.
    cd "$TEST_SOURCE" || exit 1
    run_tests_limited "xcodebuild test" "$repository/build/logs/test.log" "${XCODE[@]}" -derivedDataPath "$TEST_DERIVED" \
        -resultBundlePath "$repository/build/test.xcresult" -parallel-testing-enabled NO ENABLE_TESTABILITY=YES test
    cd "$repository" || exit 1
    load_after=$(sysctl -n vm.loadavg)
    check_test_log build/logs/test.log
    if ! test_results >build/test-results.tsv; then
        fail "cannot read build/test.xcresult"
        end_section
    fi
    local target total bad
    for target in $TEST_TARGETS; do
        total=$(grep -c "^$target/" build/test-results.tsv)
        bad=$(grep "^$target/" build/test-results.tsv | grep -cv $'\tPassed$')
        if [ "$total" -eq 0 ]; then
            fail "$target: no test ran"
        elif [ "$bad" -ne 0 ]; then
            fail "$target: $bad of $total tests did not pass"
            grep "^$target/" build/test-results.tsv | grep -v $'\tPassed$' | sed 's/^/        /'
        else
            pass "$target: $total tests passed"
        fi
    done
}

# Runs in the same category as the tests, so a failing test does not hide what else is wrong.
check_features() {
    local feature test results listed=0
    while read -r feature test; do
        case $feature in '' | '#'*) continue ;; esac
        listed=$((listed + 1))
        results=$(awk -F '\t' -v id="$test" '$1 == id { print $2 }' build/test-results.tsv)
        if [ -z "$results" ]; then
            fail "$feature: $test did not run"
        elif grep -qv '^Passed$' <<<"$results"; then
            fail "$feature: $test did not pass"
        else
            pass "$feature"
        fi
    done <scripts/required-tests.txt
    [ "$listed" -gt 0 ] || fail "scripts/required-tests.txt lists no test"

    local entry metric limit worst load
    load="load average before tests $load_before, after $load_after, $(sysctl -n hw.ncpu) CPUs"
    printf 'INFO  %s\n' "$load"
    for entry in $PERF_LIMITS; do
        metric=${entry%:*}
        limit=${entry#*:}
        # If a metric is printed more than once, the slowest value counts.
        worst=$(grep -oE "PERF $metric [0-9]+(\.[0-9]+)?" build/logs/test.log |
            awk '$3 + 0 >= max { max = $3 + 0; line = $3 } END { print line }')
        if [ -z "$worst" ]; then
            fail "performance $metric: no measurement printed (limit ${limit} ms; $load)"
        elif awk -v value="$worst" -v limit="$limit" 'BEGIN { exit !(value + 0 < limit + 0) }'; then
            pass "performance $metric: ${worst} ms (limit ${limit} ms; $load)"
        else
            fail "performance $metric: ${worst} ms (limit ${limit} ms; $load)"
        fi
    done
    # No limit: open_1mb is the first screen; this is the whole document ready for editing.
    local editable
    editable=$(grep -oE 'PERF open_1mb_editable [0-9.]+' build/logs/test.log | awk '{ print $3 }' | tail -1)
    if [ -n "$editable" ]; then
        printf 'INFO  performance open_1mb_editable: %s ms until the whole document is ready for editing (no limit; %s)\n' "$editable" "$load"
    else
        fail "performance open_1mb_editable: no measurement printed"
    fi
    grep -oE 'PERFCPU [a-z0-9_]+ [0-9.]+' build/logs/test.log | sed 's/^/INFO  main-thread CPU ms: /'
}

# The commit a run counts for: HEAD, if the tree is clean; otherwise nothing.
clean_head() {
    local changes
    changes=$(git status --porcelain) || return
    [ -n "$changes" ] || git rev-parse HEAD
}

# Records what was verified, only if the sources were the same commit from start to end.
stamp_verified() { # app commit-at-start
    if [ -z "$2" ]; then
        printf 'INFO  uncommitted changes at the start: this run does not count for a release\n'
    elif [ "$(clean_head)" != "$2" ]; then
        printf 'INFO  the sources changed during the run: it does not count for a release\n'
    else
        printf '%s %s\n' "$2" "$(codesign -dvvv "$1" 2>&1 | awk -F= '/^CDHash=/ { print $2 }')" >build/release/verified
    fi
}

usage() {
    echo "usage: $0 [--app <path to BitView.app>]" >&2
    exit 2
}

app=""
if [ "${1:-}" = "--app" ]; then
    [ $# -eq 2 ] && [ -d "$2" ] || usage
    app=$(cd "$2" && pwd)
elif [ $# -ne 0 ]; then
    usage
fi

cd "$(dirname "$0")/.." || exit 1
mkdir -p build/logs

if [ -n "$app" ]; then
    check_bundle "$app"
    section "licences"
    check_licences "$app"
    end_section
    printf '\nverify: PASSED (bundle checks only)\n'
    exit 0
fi

# make-dmg.sh packages only the app this run passes.
rm -f build/release/verified

repository=$PWD
started_at=$(clean_head)
[ -n "$started_at" ] || printf 'INFO  the tree has uncommitted changes: this run does not count for a release\n'

check_sources

# The app and the tests are built from this one copy of the sources.
section "project"
run_logged "copy sources" build/logs/copy.log rsync -a --delete --exclude /.git --exclude /.scratch \
    --exclude /build --exclude .build --exclude DerivedData --exclude '*.xcodeproj' ./ "$TEST_SOURCE/"
end_section
cd "$TEST_SOURCE" || exit 1
run_logged "generate Xcode project" "$repository/build/logs/generate.log" xcodegen generate
run_logged "generate 1 MB document" "$repository/build/logs/large.log" Fixtures/generate-large.sh
cd "$repository" || exit 1
end_section

section "build"
cd "$TEST_SOURCE" || exit 1
run_logged "Release build" "$repository/build/logs/build.log" "${XCODE[@]}" -derivedDataPath "$repository/build/release" build
cd "$repository" || exit 1
end_section

check_bundle "build/release/Build/Products/Release/BitView.app"
check_tests
check_features
check_licences "build/release/Build/Products/Release/BitView.app"
end_section

stamp_verified "build/release/Build/Products/Release/BitView.app" "$started_at"
printf '\nverify: PASSED\n'
