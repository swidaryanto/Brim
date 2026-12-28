#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d /tmp/brim-recovery.XXXXXX)"
trap 'rm -rf "$work"' EXIT
# Isolate logs and replace Launch Services so no real app is opened.
sed -e 's|/usr/bin/open|/usr/bin/true|' \
    -e 's|^let directory = .*|let directory = URL(fileURLWithPath: arguments[2])|' \
    support/recovery/main.swift > "$work/main.swift"
swiftc "$work/main.swift" -o "$work/monitor"
watch_exit() {
    /bin/sh -c 'sleep 1; exit "$1"' fixture "$1" &
    local child=$!
    "$work/monitor" "$child" "$work"
    wait "$child" || true
}
watch_exit 0
[[ ! -e "$work/recovery.log" ]]
print '[1,2,3]' > "$work/recovery-attempts.json"
for i in 1 2 3 4; do watch_exit 42; done
log="$work/recovery.log"
[[ "$(grep -c 'exit=42' "$log")" == 4 ]]
[[ "$(grep -c 'restart attempt=' "$log")" == 3 ]]
grep -q 'restart limit reached' "$log"
print 'Passed: clean quit, failed exit, expired attempts and restart cap'
