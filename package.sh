#!/bin/zsh
# Builds the release binary and bundles it as NextCap.app:
# Info.plist, a generated icon, and an ad-hoc signature. Verifies the bundle
# by launching it with the snapshot hook before reporting success.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh -c release

# Under the Xcode toolchain a universal product lands in apple/Products/Release
# and .build/release is not guaranteed to exist, so resolve the directory from
# SwiftPM with the same architecture flags build.sh used.
bin_dir=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path 2>/dev/null) \
    || bin_dir=.build/release

bundle_id=com.vorssaint.nextcap
version=0.1.0
app=.build/release/NextCap.app
rm -rf "$app"
mkdir -p "$(dirname "$app")" "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_dir/NextCap" "$app/Contents/MacOS/"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>NextCap</string>
    <key>CFBundleIconFile</key><string>NextCap</string>
    <key>CFBundleIdentifier</key><string>$bundle_id</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>NextCap</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# The icon is a checked-in asset, so every build ships exactly the same art
# and other consumers (README, site, signing) can use the same files.
cp Resources/NextCap.icns "$app/Contents/Resources/NextCap.icns"

codesign --force --sign - "$app"

# The bundle must actually run. A fresh ad-hoc re-sign can make macOS deny
# GUI activation for a while (the demo snapshot hook then exits silently),
# so the deterministic check goes through the bundle's binary: the full
# self-test, which relaunches itself headlessly and exits nonzero on failure.
work=.build/release/verify
rm -rf "$work"
mkdir -p "$work"
bin="$PWD/$app/Contents/MacOS/NextCap"
codesign --verify --strict "$app" || exit 1
plutil -lint "$app/Contents/Info.plist" > /dev/null || exit 1
test_exit=0
(cd "$work" && NEXTCAP_SELFTEST=1 "$bin" > selftest_stdout.log 2>&1) || test_exit=$?
if (( test_exit == 0 )) && grep -q "全部通过" "$work/selftest_results.log"; then
    passed=$(grep -c "\[PASS\]" "$work/selftest_results.log")
    slices=$(lipo -archs "$app/Contents/MacOS/NextCap" | tr ' ' '+')
    print -- "✓ bundle verified: $app (self-test $passed/$passed through the bundle binary, [$slices])"
    print -- "  note: the bundle stores its data under its bundle id ($bundle_id),"
    print -- "  so the bare binary's caches (recent captures, copied files) start fresh."
    print -- "  double-click launch is worth one manual check after packaging."
else
    print -u2 -- "✗ bundle self-test failed:"
    tail -5 "$work/selftest_results.log" 2>/dev/null || true
    tail -5 "$work/selftest_stdout.log" 2>/dev/null || true
    exit 1
fi
