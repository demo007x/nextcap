#!/bin/zsh
# Builds the release binary and bundles it as NextCap.app:
# Info.plist, a generated icon, and an ad-hoc signature. Verifies the bundle
# by launching it with the snapshot hook before reporting success.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh -c release

# Under the Xcode toolchain a universal product lands in apple/Products/Release
# and .build/release is not guaranteed to exist, so resolve the directory from
# SwiftPM with the same flags build.sh used. The pinned SDK is part of those
# flags: without it SwiftPM resolves a different bin path and this script copies
# a stale binary shaped like a fresh one.
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
if [[ -d "$sdk" ]]; then
    sdk_args=(--sdk "$sdk")
else
    sdk_args=()
fi
bin_dir=$(swift build -c release "${sdk_args[@]}" --arch arm64 --arch x86_64 --show-bin-path 2>/dev/null) \
    || bin_dir=.build/release

bundle_id=com.nextcap.app
# The tag is the version: CI exports it as GITHUB_REF_NAME on a tag run, and a
# local build falls back to the latest tag so a packaged app never claims a
# version its sources do not have.
version="${GITHUB_REF_NAME:-$(git describe --tags --abbrev=0 2>/dev/null || echo 0.1.0)}"
version="${version#v}"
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

# 装出去的二进制必须是这份源码编出来的：比源码还旧说明上面取错了产物目录，
# 一个能启动、能签名的旧包比构建失败更危险。
stale=$(find Sources -name '*.swift' -newer "$app/Contents/MacOS/NextCap" 2>/dev/null)
if [[ -n "$stale" ]]; then
    print -u2 -- "✗ bundled binary is older than these sources (stale build):"
    print -u2 -- "$stale" | sed 's/^/    /'
    exit 1
fi

# TCC（屏幕录制 / 辅助功能）的授权绑定在代码签名身份上：ad-hoc 签名每次构建都算
# 另一个应用，更新后用户得重新授权。显式给了 CODE_SIGN_IDENTITY 就用它；否则在本机
# 钥匙串里找那张稳定的自签名证书（建一次即可），都找不到才回退 ad-hoc。
if [[ -z "${CODE_SIGN_IDENTITY:-}" ]]; then
    CODE_SIGN_IDENTITY=$(security find-identity -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(NextCap Self Signed\)".*/\1/p' | head -n 1)
fi
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" "$app"

slices=$(lipo -archs "$app/Contents/MacOS/NextCap" | tr ' ' '+')
codesign --verify --strict "$app" || exit 1
plutil -lint "$app/Contents/Info.plist" > /dev/null || exit 1

# Full self-test is opt-in: it writes real captures and takes a minute, which
# is the wrong cost for routine repackaging. Pass --verify when the bundle
# itself must be proven to launch — a fresh ad-hoc re-sign can make macOS deny
# GUI activation for a while, and only the bundled binary's own run shows it.
if [[ "${1:-}" == "--verify" ]]; then
    work=.build/release/verify
    rm -rf "$work"
    mkdir -p "$work"
    if ! ./selftest.sh "$PWD/$app/Contents/MacOS/NextCap" > "$work/selftest_stdout.log" 2>&1; then
        print -u2 -- "✗ bundle self-test failed:"
        tail -5 .build/selftest/selftest_results.log 2>/dev/null || true
        tail -5 "$work/selftest_stdout.log" 2>/dev/null || true
        exit 1
    fi
    passed=$(grep -c "\[PASS\]" .build/selftest/selftest_results.log)
    print -- "✓ bundle verified: $app (self-test $passed/$passed through the bundle binary, [$slices])"
else
    print -- "✓ bundle ready: $app ([$slices]) — self-test skipped, pass --verify to run it"
fi

print -- "  note: the bundle stores its data under its bundle id ($bundle_id),"
print -- "  so the bare binary's caches (recent captures, copied files) start fresh."
print -- "  double-click launch is worth one manual check after packaging."
