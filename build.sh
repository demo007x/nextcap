#!/bin/zsh
# Builds NextCap with the macOS 26.5 SDK.
#
# The Command Line Tools-only toolchain on macOS 27 lacks the SwiftUIMacros
# plugin that the macOS 27 SDK's SwiftUI interfaces require for @State and
# friends, so the build pins the older SDK that ships property wrappers the
# classic way. With a full Xcode install, plain `swift build` works too.
set -euo pipefail
cd "$(dirname "$0")"

# The binary this configuration links, for the report at the end.
config=debug
args=("$@")
for (( i = 1; i <= ${#args}; i++ )); do
    case "${args[$i]}" in
        -c|--configuration) config="${args[$((i + 1))]:-debug}" ;;
        -c=*|--configuration=*) config="${args[$i]#*=}" ;;
    esac
done

# Universal by default so one artifact runs on Apple Silicon and Intel alike;
# an explicit --arch from the caller wins. SwiftPM links the two slices into
# one Mach-O, so packaging needs no extra step.
archs=(--arch arm64 --arch x86_64)
for arg in "$@"; do
    case "$arg" in
        --arch|--arch=*) archs=() ; break ;;
    esac
done

# A failed build must never read as a success. swift build's diagnostics come
# colored, so a grep for ": error:" finds none of them; the exit code is the
# only thing to trust, and it is what this script returns.
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
if [[ -d "$sdk" ]]; then
    sdk_args=(--sdk "$sdk")
else
    sdk_args=()
fi

# SwiftPM does not always publish .build/<config>: under the Xcode toolchain a
# universal build lands in .build/apple/Products/<Config> and leaves no
# symlink behind, so the product path has to come from SwiftPM rather than a
# guess that only holds on the CLT layout.
bin_dir=$(swift build --show-bin-path "${sdk_args[@]}" "${archs[@]}" "$@" 2>/dev/null) \
    || bin_dir=".build/$config"
product="$bin_dir/NextCap"

if ! swift build "${sdk_args[@]}" "${archs[@]}" "$@"; then
    linked=$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$product" 2>/dev/null || echo 'never')
    print -u2 -- "✗ BUILD FAILED: ${product} was not updated (last linked ${linked})"
    exit 1
fi

if [[ ! -f "$product" ]]; then
    print -u2 -- "✗ BUILD PRODUCED NO BINARY at ${product}"
    exit 1
fi
slices=$(lipo -archs "$product" 2>/dev/null | tr ' ' '+')
print -- "✓ built ${product}  $(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$product")  $(stat -f '%z' "$product") bytes  [${slices:-unknown}]"

# A source newer than the binary means it was not relinked: nothing changed
# (harmless), or a file is not part of the target (not harmless). Check before
# trusting that a change is in the binary you are about to run.
stale=$(find Sources -name '*.swift' -newer "$product" 2>/dev/null)
if [[ -n "$stale" ]]; then
    print -u2 -- "⚠ not relinked; these sources are newer than the binary:"
    print -u2 -- "$stale" | sed 's/^/    /'
fi
