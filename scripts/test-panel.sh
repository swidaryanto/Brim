#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/claude-panel-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import AppKit' > "$test_file"
sed -n '/^func quotaPanelFrame/,/^}/p' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
sed -n '/^func shouldDismissQuotaPanel/,/^}/p' "$project_dir/Sources/Brim/main.swift" >> "$test_file"
cat >> "$test_file" <<'SWIFT'
let screens = [NSRect(x: 0, y: 0, width: 1512, height: 982), NSRect(x: -1920, y: 0, width: 1920, height: 1080), NSRect(x: 0, y: 1080, width: 1280, height: 720), NSRect(x: 0, y: 0, width: 320, height: 380)]
for screen in screens {
    let frame = quotaPanelFrame(screenFrame: screen)
    assert(screen.contains(frame), "Panel escaped screen: \(frame)")
    assert(frame.maxY == screen.maxY && abs(frame.midX - screen.midX) < 0.5, "Panel not hanging from the top centre: \(frame)")
}
let panel = NSRect(x: -400, y: 200, width: 340, height: 454)
let status = NSRect(x: -100, y: 670, width: 40, height: 24)
assert(!shouldDismissQuotaPanel(at: NSPoint(x: -80, y: 680), panelFrame: panel, statusFrame: status))
assert(!shouldDismissQuotaPanel(at: NSPoint(x: -200, y: 400), panelFrame: panel, statusFrame: status))
assert(shouldDismissQuotaPanel(at: NSPoint(x: 0, y: 400), panelFrame: panel, statusFrame: status))
assert(shouldDismissQuotaPanel(at: NSPoint(x: 0, y: 400), panelFrame: panel, statusFrame: nil))
print("Passed: clicks on icon and panel stay open, outside clicks dismiss")
print("Passed: panel hangs centred from the top on every screen, including small and offset ones")
SWIFT
swift "$test_file"
