#!/bin/zsh
# Builds the drag-to-Applications disk image around the packaged app:
# background art, icon positions and the Applications shortcut. The volume
# name stays constant so the background reference inside .DS_Store keeps
# resolving when a later build mounts at the same path.
set -euo pipefail
cd "$(dirname "$0")"

app=.build/release/NextCap.app
if [[ ! -d "$app" ]]; then
    print -u2 -- "no app bundle at ${app}: run ./package.sh first"
    exit 1
fi
# The artwork is optional: a missing background degrades to a plain image
# rather than failing the build, so packaging always produces an installer.
background=Resources/dmg/background.tiff
if [[ ! -f "$background" ]]; then
    print -u2 -- "⚠ missing ${background}; building a plain disk image"
    background=""
fi

if [[ -n "${GITHUB_REF_NAME:-}" ]]; then
    name="$GITHUB_REF_NAME"
else
    tag=$(git describe --tags --abbrev=0 2>/dev/null || echo "v0.1.0")
    name="$tag"
fi
out="NextCap-${name}-universal.dmg"

work=$(mktemp -d "${TMPDIR:-/tmp}/nextcap-dmg.XXXXXX")
mount=""
cleanup() {
    [[ -n "$mount" ]] && hdiutil detach "$mount" -force >/dev/null 2>&1
    rm -rf "$work"
}
trap cleanup EXIT

rw="$work/NextCap-rw.dmg"
# Newer hdiutil refuses -format without a source; seed it with an empty folder
# and fill the mounted volume afterwards.
mkdir -p "$work/seed"
hdiutil create -quiet -size 240m -volname NextCap -fs HFS+ \
    -srcfolder "$work/seed" -format UDRW "$rw"
# Finder resolves a volume by name only after DiskArbitration has mounted it
# under /Volumes; take the real mount point rather than assuming the name.
attach_out=$(hdiutil attach -noautoopen "$rw")
mount=$(printf '%s\n' "$attach_out" | awk -F'\t' 'END { print $NF }')
[[ -d "$mount" ]] || { print -u2 -- "volume did not mount"; exit 1; }
volname=$(basename "$mount")

cp -R "$app" "$mount/"
ln -s /Applications "$mount/Applications"

if [[ -n "$background" ]]; then
    mkdir -p "$mount/.background"
    cp "$background" "$mount/.background/background.tiff"

    layout="$work/layout.applescript"
    cat > "$layout" <<APPLESCRIPT
tell application "Finder"
    tell disk "${volname}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 200, 860, 648}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 128
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "NextCap.app" of container window to {180, 226}
        set position of item "Applications" of container window to {480, 226}
        close
        open
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT

    # Finder is the only writer of .DS_Store, the file that carries the
    # window size, the icon size and positions and the background reference.
    # Where automation is not allowed the image still installs, just without
    # the art.
    if ! osascript "$layout"; then
        print -u2 -- "⚠ Finder could not lay out the disk image; building a plain one"
    fi
fi

# Finder writes .DS_Store lazily; let it land before the image is sealed.
sync
hdiutil detach -quiet "$mount" || hdiutil detach "$mount" -force
mount=""
hdiutil convert -quiet -ov "$rw" -format UDZO -imagekey zlib-level=9 -o "$out"
print -- "✓ ${out}  $(stat -f '%z' "$out") bytes"
