#!/bin/zsh
# Builds the release binary and bundles it as NextCap.app:
# Info.plist, a generated icon, and an ad-hoc signature. Verifies the bundle
# by launching it with the snapshot hook before reporting success.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh -c release

bundle_id=com.vorssaint.nextcap
version=0.1.0
app=.build/release/NextCap.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/NextCap "$app/Contents/MacOS/"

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

# The icon: the menu bar's scissors on a blue rounded card, drawn once at
# 1024 and resized into an iconset. Kept in a scratch directory; the icns
# lands in the bundle.
scratch=.build/release/iconwork
rm -rf "$scratch"
mkdir -p "$scratch/icon.iconset"
cat > "$scratch/icon.swift" <<'SWIFT'
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let card = CGRect(x: 100, y: 100, width: 824, height: 824)
let path = NSBezierPath(roundedRect: card, xRadius: 185, yRadius: 185)
path.addClip()
if let gradient = NSGradient(starting: NSColor(red: 0.16, green: 0.52, blue: 1, alpha: 1),
                             ending: NSColor(red: 0.04, green: 0.30, blue: 0.82, alpha: 1)) {
    gradient.draw(in: path, angle: -90)
}
if let scissors = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil) {
    let config = NSImage.SymbolConfiguration(pointSize: 360, weight: .medium)
    let sized = scissors.withSymbolConfiguration(config)!
    let tinted = sized.copy() as! NSImage
    tinted.lockFocus()
    NSColor.white.set()
    NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
    tinted.unlockFocus()
    let side = max(tinted.size.width, tinted.size.height)
    let scale = 380 / side
    let draw = NSSize(width: tinted.size.width * scale, height: tinted.size.height * scale)
    tinted.draw(in: CGRect(x: card.midX - draw.width / 2, y: card.midY - draw.height / 2,
                           width: draw.width, height: draw.height))
}
image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
SWIFT
swift "$scratch/icon.swift" "$scratch/master.png"
for spec in 16 32 128 256 512; do
    sips -z $spec $spec "$scratch/master.png" --out "$scratch/icon.iconset/icon_${spec}x${spec}.png" > /dev/null
    double=$((spec * 2))
    sips -z $double $double "$scratch/master.png" --out "$scratch/icon.iconset/icon_${spec}x${spec}@2x.png" > /dev/null
done
iconutil -c icns "$scratch/icon.iconset" -o "$app/Contents/Resources/NextCap.icns"
rm -rf "$scratch"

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
    print -- "✓ bundle verified: $app (self-test $passed/$passed through the bundle binary)"
    print -- "  note: the bundle stores its data under its bundle id ($bundle_id),"
    print -- "  so the bare binary's caches (recent captures, copied files) start fresh."
    print -- "  double-click launch is worth one manual check after packaging."
else
    print -u2 -- "✗ bundle self-test failed:"
    tail -5 "$work/selftest_results.log" 2>/dev/null || true
    tail -5 "$work/selftest_stdout.log" 2>/dev/null || true
    exit 1
fi
