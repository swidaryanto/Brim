#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/brim-idle.XXXXXX")"
trap 'rm -f "$work/test.swift" "$work/helper" "$work/server.pid"; rmdir "$work"' EXIT
cd "$work"
# Substitute a sleeping helper and a private PID file. Never record audio or
# touch the real server. Compress two minutes to one second for this test.
printf '#!/bin/sh\nexec /bin/sleep 30\n' > helper
chmod +x helper
cat > test.swift <<'SWIFT'
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
func taskLog(_ message: String) {}
let helper = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("helper")
enum Whisper { static let model = helper }
SWIFT
awk '
  /private static let pidFile/ {
    print "    static let pidFile = helper.deletingLastPathComponent().appendingPathComponent(\"server.pid\")"
    print "    static var binary: URL? { helper }"
    hide=1
  }
  /static func ensure/ {hide=0}
  /deadline: .now\(\) \+ 120,/ {sub(/120,/, "1,"); found=1}
  !hide {print}
  END {if (!found) exit 1}
' "$project_dir/Sources/Brim/WhisperServer.swift" >> test.swift
cat >> test.swift <<'SWIFT'
func waitFor(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
func pid() -> Int32? {
    (try? String(contentsOf: WhisperServer.pidFile, encoding: .utf8)).flatMap(Int32.init)
}
func running(_ id: Int32) -> Bool { kill(id, 0) == 0 }
WhisperServer.ensure()
for _ in 0..<100 where pid() == nil { waitFor(0.05) }
let first = pid()!
waitFor(1.2)
assert(running(first), "Active recording must not time out")
WhisperServer.scheduleIdleStop()
waitFor(0.5)
WhisperServer.ensure()
waitFor(0.8)
assert(pid() == first && running(first), "Reuse should cancel idle shutdown")
WhisperServer.scheduleIdleStop()
waitFor(1.4)
assert(pid() == nil && !running(first), "Idle helper should exit")
WhisperServer.ensure()
for _ in 0..<100 where pid() == nil { waitFor(0.05) }
let second = pid()!
WhisperServer.stop()
waitFor(0.3)
assert(pid() == nil && !running(second), "Disable should stop immediately")
WhisperServer.ensure()
WhisperServer.stop()
waitFor(1)
assert(pid() == nil, "Stopping during startup must not leave a helper")
print("Passed: active recording, reuse, idle shutdown, disable and startup cancellation")
SWIFT
swift test.swift
