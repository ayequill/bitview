#!/bin/bash
# Verifies MD Viewer. Prints a PASS/FAIL line per check and stops after the first
# category that fails.
#
#   scripts/verify.sh                  everything
#   scripts/verify.sh --app <path>     only the bundle checks, against a built or installed app
#
# Must stay compatible with the bash 3.2 that ships with macOS.
set -uo pipefail

EXTENSION="Contents/PlugIns/MDViewerQuickLook.appex"
# Metric name and exclusive upper limit in milliseconds.
PERF_LIMITS="open_1mb:1000 keystroke_p95:16 scroll_p95:16"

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

check_entitlements() { # bundle label
    local json
    if ! json=$(codesign -d --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - 2>/dev/null); then
        fail "$2: cannot read entitlements (unsigned, or signed without any)"
        return
    fi
    if jq -e '."com.apple.security.app-sandbox" == true' >/dev/null <<<"$json"; then
        pass "$2: app sandbox is on"
    else
        fail "$2: com.apple.security.app-sandbox is not true"
    fi
    local key
    for key in com.apple.security.network.client com.apple.security.network.server; do
        if jq -e --arg key "$key" 'has($key)' >/dev/null <<<"$json"; then
            fail "$2: has $key"
        else
            pass "$2: no $key"
        fi
    done
}

check_linked_libraries() { # app
    local file libraries count=0 offenders=0
    while IFS= read -r -d '' file; do
        case $(file -b "$file") in *Mach-O*) ;; *) continue ;; esac
        count=$((count + 1))
        if ! libraries=$(otool -L "$file"); then
            fail "otool cannot read ${file#"$1"/}"
            offenders=1
        elif grep $'^\t' <<<"$libraries" | grep -q WebKit; then
            fail "links WebKit: ${file#"$1"/}"
            offenders=1
        fi
    done < <(find "$1" -type f -print0)
    if [ "$count" -eq 0 ]; then
        fail "linked libraries: no Mach-O file found"
    elif [ "$offenders" -eq 0 ]; then
        pass "linked libraries: none of $count Mach-O files links WebKit"
    fi
}

check_bundle() { # app
    section "bundle"
    if [ ! -d "$1" ]; then
        fail "no app bundle at $1"
        end_section
    fi
    check_entitlements "$1" "app"
    if [ -d "$1/$EXTENSION" ]; then
        pass "Quick Look extension is embedded"
    else
        fail "Quick Look extension is missing ($EXTENSION)"
    fi
    local nested
    while IFS= read -r -d '' nested; do
        check_entitlements "$nested" "${nested##*/}"
    done < <(find "$1/Contents" -type d \( -name '*.appex' -o -name '*.xpc' \) -print0)
    check_linked_libraries "$1"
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
    end_section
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

xcode() { # derived-data-name arguments...
    local derived=$1
    shift
    xcodebuild -project MDViewer.xcodeproj -scheme MDViewer -configuration Release \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "build/$derived" "$@"
}

# Writes "<Target>/<Suite>/<test><TAB><result>" for every test case in the result bundle.
test_results() {
    xcrun xcresulttool get test-results tests --path build/test.xcresult --compact | jq -r '
        .. | objects | select(.nodeType == "Unit test bundle") | .name as $target
        | .. | objects | select(.nodeType == "Test Case")
        | "\($target)/\(.nodeIdentifier | sub("\\(.*$"; ""))\t\(.result)"'
}

check_tests() {
    section "tests"
    rm -rf build/test.xcresult
    # Release, so the performance tests measure optimised code. Serial, so they are not disturbed.
    run_logged "xcodebuild test" build/logs/test.log \
        xcode test -resultBundlePath build/test.xcresult -parallel-testing-enabled NO ENABLE_TESTABILITY=YES test
    if ! test_results >build/test-results.tsv; then
        fail "cannot read build/test.xcresult"
        end_section
    fi
    local target total bad
    for target in MDViewerKitTests MDViewerTests; do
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
    end_section
}

# Missing features and slow features are one category, so both are always reported together.
check_features() {
    section "required tests and performance"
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

    local entry metric limit worst
    for entry in $PERF_LIMITS; do
        metric=${entry%:*}
        limit=${entry#*:}
        # If a metric is printed more than once, the slowest value counts.
        worst=$(grep -oE "PERF $metric [0-9]+(\.[0-9]+)?" build/logs/test.log |
            awk '$3 + 0 >= max { max = $3 + 0; line = $3 } END { print line }')
        if [ -z "$worst" ]; then
            fail "performance $metric: no measurement printed (limit ${limit} ms)"
        elif awk -v value="$worst" -v limit="$limit" 'BEGIN { exit !(value + 0 < limit + 0) }'; then
            pass "performance $metric: ${worst} ms (limit ${limit} ms)"
        else
            fail "performance $metric: ${worst} ms (limit ${limit} ms)"
        fi
    done
    end_section
}

if [ "${1:-}" = "--app" ]; then
    if [ $# -ne 2 ]; then
        echo "usage: $0 [--app <path to MD Viewer.app>]" >&2
        exit 2
    fi
    check_bundle "${2%/}"
    printf '\nverify: PASSED (bundle checks only)\n'
    exit 0
elif [ $# -ne 0 ]; then
    echo "usage: $0 [--app <path to MD Viewer.app>]" >&2
    exit 2
fi

cd "$(dirname "$0")/.." || exit 1
mkdir -p build/logs

check_sources

section "project"
run_logged "generate Xcode project" build/logs/generate.log xcodegen generate
run_logged "generate 1 MB document" build/logs/large.log Fixtures/generate-large.sh
end_section

section "build"
run_logged "Release build" build/logs/build.log xcode release build
end_section

check_bundle "build/release/Build/Products/Release/MD Viewer.app"
check_tests
check_features

printf '\nverify: PASSED\n'
