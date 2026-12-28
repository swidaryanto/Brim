#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d /tmp/brim-pipe.XXXXXX)"
trap 'rm -rf "$work"' EXIT
{
    print 'import Foundation'
    print 'import OSLog'
    print 'signal(SIGPIPE, SIG_DFL)'
    sed -n '/^signal(SIGPIPE,/p' Sources/Brim/main.swift
    print 'final class Player { var input: FileHandle?'
    sed -n '/^    private func send(_ command:/,/^    }/p' Sources/Brim/NowPlaying.swift
    cat <<'SWIFT'
    func next() { send("next") }
}
let player = Player()
let broken = Pipe()
player.input = broken.fileHandleForWriting
try broken.fileHandleForReading.close()
player.next()
precondition(player.input == nil)
let replacement = Pipe()
player.input = replacement.fileHandleForWriting
player.next()
try replacement.fileHandleForWriting.close()
precondition(replacement.fileHandleForReading.readDataToEndOfFile() == Data("next\n".utf8))
print("Passed: closed helper pipe survives and replacement receives commands")
SWIFT
} > "$work/main.swift"
swiftc "$work/main.swift" -o "$work/check"
"$work/check"
