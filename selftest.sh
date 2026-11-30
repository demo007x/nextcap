#!/bin/zsh
# Runs NextCap's self-test against the debug binary. Build first:
#
#     ./build.sh && ./selftest.sh
#
# An explicit binary path overrides the debug default, so packaging can point
# the same test at the bundled executable.
#
# The two are separate so that a failed build stops here instead of testing
# whichever binary happens to be lying around. The test runs in a home of its
# own and restores the clipboard when done; its log lands in .build/selftest/.
set -euo pipefail
cd "$(dirname "$0")"

binary="${1:-$PWD/.build/debug/NextCap}"
if [[ ! -x "$binary" ]]; then
    print -u2 -- "no binary at ${binary}: run ./build.sh first"
    exit 1
fi
print -- "testing ${binary}  $(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$binary")"

# The test writes its log to its working directory, so give it one.
mkdir -p .build/selftest
test_exit=0
(cd .build/selftest && NEXTCAP_SELFTEST=1 "$binary" > selftest_stdout.log 2>&1) || test_exit=$?
cut -d' ' -f3- .build/selftest/selftest_results.log
if (( test_exit != 0 )); then
    print -u2 -- "✗ self-test failed (exit ${test_exit})"
else
    print -- "✓ self-test passed"
fi
exit $test_exit
