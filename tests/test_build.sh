#!/bin/sh
set -eu

project_dir=$(CDPATH= cd "$(dirname "$0")/.." && pwd -P)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/usagebar-build-test.XXXXXXXX")
install_dir="$test_dir/Test Applications"
cleanup() {
    if [ -d "$install_dir" ]; then chflags nouchg "$install_dir"; fi
    rm -rf "$test_dir"
}
trap cleanup 0
trap 'exit 1' HUP INT TERM

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

assert_bundle() {
    bundle_path=$1
    test -x "$bundle_path/Contents/MacOS/applet" || fail "Missing executable in $bundle_path"
    test -s "$bundle_path/Contents/Resources/Scripts/main.scpt" || fail "Missing compiled applet in $bundle_path"
    test -s "$bundle_path/Contents/Resources/fetch.scpt" || fail "Missing compiled fetcher in $bundle_path"
    test ! -w "$bundle_path/Contents/Resources/fetch.scpt" || fail "Running the fetcher would break the signature of $bundle_path"
    plist_path="$bundle_path/Contents/Info.plist"
    test "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$plist_path")" = true ||
        fail "LSUIElement must be true in $bundle_path"
    if /usr/bin/plutil -p "$plist_path" | grep -q UsageDescription; then
        fail "unused permission descriptions in $bundle_path"
    fi
    test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist_path")" = local.usagebar.UsageBar ||
        fail "Wrong bundle identifier in $bundle_path"
    test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$plist_path")" = applet.icns ||
        fail "Wrong bundle icon file in $bundle_path"
    cmp -s "$project_dir/assets/UsageBar.icns" "$bundle_path/Contents/Resources/applet.icns" ||
        fail "Bundle icon differs from assets/UsageBar.icns in $bundle_path"
    test ! -e "$bundle_path/Contents/Resources/Assets.car" ||
        fail "Stock asset catalog remains in $bundle_path"
    if /usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "$plist_path" >/dev/null 2>&1; then
        fail "CFBundleIconName remains in $bundle_path"
    fi
    if /usr/bin/xattr -r "$bundle_path" | grep -q com.apple.quarantine; then
        fail "quarantine mark in $bundle_path"
    fi
    /usr/bin/codesign --verify --deep --strict "$bundle_path"
}

source_dir="$test_dir/Source tree"
built_app="$source_dir/build/UsageBar.app"
installed_app="$install_dir/UsageBar.app"
decoy_app="$install_dir/OtherUsageBar.app"
other_copy="$test_dir/Other Applications/UsageBar.app"
mkdir -p "$source_dir" "$installed_app" "$decoy_app" "$other_copy"
cp "$project_dir/build.applescript" "$source_dir/"
/usr/bin/ditto "$project_dir/src" "$source_dir/src"
mkdir "$source_dir/assets"
cp "$project_dir/assets/UsageBar.icns" "$source_dir/assets/"
# As in a source ZIP downloaded in a browser.
/usr/bin/xattr -w com.apple.quarantine '0083;00000000;Safari;' "$source_dir/assets/UsageBar.icns"

# Exercise the exact matcher before invoking any build. No app is launched.
/usr/bin/osacompile -o "$test_dir/build.scpt" "$source_dir/build.applescript"
cat > "$test_dir/test_match.applescript" <<'APPLESCRIPT'
use framework "Foundation"
use scripting additions

on run scriptArguments
    set buildScript to load script ((item 1 of scriptArguments) as POSIX file)
    set exactURL to current application's NSURL's fileURLWithPath:(item 2 of scriptArguments)
    set decoyURL to current application's NSURL's fileURLWithPath:(item 3 of scriptArguments)
    set otherURL to current application's NSURL's fileURLWithPath:(item 4 of scriptArguments)
    set exactPath to item 2 of scriptArguments
    set physicalPath to exactURL's fileReferenceURL()'s filePathURL()'s |path|() as text
    if not (buildScript's matchesBundle(exactURL, exactPath)) then error "Did not match the installed copy"
    if not (buildScript's matchesBundle(exactURL, physicalPath)) then error "Did not match the canonical install path"
    if buildScript's matchesBundle(decoyURL, exactPath) then error "Matched OtherUsageBar.app"
    if buildScript's matchesBundle(otherURL, exactPath) then error "Matched a different installation of UsageBar.app"
end run
APPLESCRIPT
/usr/bin/osascript "$test_dir/test_match.applescript" "$test_dir/build.scpt" "$installed_app" "$decoy_app" "$other_copy"
rmdir "$installed_app"

run_build() {
    /usr/bin/osascript "$source_dir/build.applescript" "$install_dir"
}

run_build
assert_bundle "$built_app"
assert_bundle "$installed_app"

original_build=$(stat -f '%d:%i' "$built_app")
original_install=$(stat -f '%d:%i' "$installed_app")
fetch_source="$source_dir/src/UsageFetch.applescript"
cp "$fetch_source" "$test_dir/UsageFetch.applescript"
printf '\non deliberatelyBroken(\n' >> "$fetch_source"
if run_build > "$test_dir/failed.log" 2>&1; then
    fail "Build succeeded with an invalid fetcher"
fi
test "$(stat -f '%d:%i' "$built_app")" = "$original_build" || fail "The failed build replaced the previous build bundle"
test "$(stat -f '%d:%i' "$installed_app")" = "$original_install" || fail "The failed build replaced the previous install"
assert_bundle "$built_app"
assert_bundle "$installed_app"
cp "$test_dir/UsageFetch.applescript" "$fetch_source"

# An immutable parent blocks install staging while leaving the prior bundle readable.
chflags uchg "$install_dir"
if run_build > "$test_dir/install-failed.log" 2>&1; then
    fail "Build succeeded with an immutable install directory"
fi
chflags nouchg "$install_dir"
test "$(stat -f '%d:%i' "$built_app")" = "$original_build" || fail "Install staging failure replaced the previous build bundle"
test "$(stat -f '%d:%i' "$installed_app")" = "$original_install" || fail "Install staging failure replaced the previous install"
assert_bundle "$built_app"
assert_bundle "$installed_app"

run_build > "$test_dir/first.log" 2>&1 &
first_pid=$!
run_build > "$test_dir/second.log" 2>&1 &
second_pid=$!
first_status=0
second_status=0
wait "$first_pid" || first_status=$?
wait "$second_pid" || second_status=$?
if [ "$first_status" -ne 0 ] || [ "$second_status" -ne 0 ]; then
    cat "$test_dir/first.log" "$test_dir/second.log" >&2
    fail "Concurrent builds exited with statuses $first_status and $second_status"
fi
test "$(stat -f '%d:%i' "$installed_app")" != "$original_install" || fail "The builds did not replace the installed bundle"
assert_bundle "$built_app"
assert_bundle "$installed_app"
printf '%s\n' "Build, failure recovery, concurrent installs, and process matching passed."
