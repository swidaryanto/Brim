#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-send-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
print 'import Foundation' > "$test_file"
print 'enum VoiceTyping {' >> "$test_file"
# "kirim" / "send" detection is pure Foundation. Listening stays in VoiceIsland.swift.
awk '
  /^    static func endsWithSend/ {p=1}
  p {print}
  /^    static func dropSendWord/ {d=1}
  d && /^    }$/ {exit}
' "$project_dir/Sources/Brim/VoiceIsland.swift" >> "$test_file"
print '}' >> "$test_file"
cat >> "$test_file" <<'SWIFT'
assert(VoiceTyping.endsWithSend("hello kirim"))
assert(VoiceTyping.endsWithSend("hello kirim."))
assert(VoiceTyping.endsWithSend("hello, kirim"))
assert(VoiceTyping.endsWithSend("hello send!"))
assert(VoiceTyping.endsWithSend("KIRIM"))
assert(VoiceTyping.endsWithSend("Send"))
assert(VoiceTyping.endsWithSend("kirim send"))
assert(!VoiceTyping.endsWithSend("sending"), "sending is not the word send")
assert(!VoiceTyping.endsWithSend("kirimkan"))
assert(!VoiceTyping.endsWithSend("resend"))
assert(!VoiceTyping.endsWithSend("please send this"))
assert(!VoiceTyping.endsWithSend("kirim ke Budi"), "words after kirim keep recording")
assert(!VoiceTyping.endsWithSend("tolong kirim ke Budi"))
assert(!VoiceTyping.endsWithSend(""))
// The last run of letters is "kirim", so this counts as the command even
// though the digit stops the word-boundary strip below.
assert(VoiceTyping.endsWithSend("kirim2"))
print("Passed: kirim and send end the command, including case and punctuation")

assert(VoiceTyping.dropSendWord("hello kirim") == "hello")
assert(VoiceTyping.dropSendWord("hello kirim.") == "hello")
assert(VoiceTyping.dropSendWord("Hello, kirim!") == "Hello")
assert(VoiceTyping.dropSendWord("ok. kirim") == "ok")
assert(VoiceTyping.dropSendWord("hello kirim kirim") == "hello")
assert(VoiceTyping.dropSendWord("hello  kirim  ") == "hello")
assert(VoiceTyping.dropSendWord("Check the API kirim") == "Check the API")
assert(VoiceTyping.dropSendWord("send send") == "")
assert(VoiceTyping.dropSendWord("KIRIM") == "")
assert(VoiceTyping.dropSendWord("  kirim") == "")
assert(VoiceTyping.dropSendWord("please send this") == "please send this")
assert(VoiceTyping.dropSendWord("kirim ke Budi") == "kirim ke Budi")
assert(VoiceTyping.dropSendWord("sending") == "sending")
assert(VoiceTyping.dropSendWord("kirimkan") == "kirimkan")
assert(VoiceTyping.dropSendWord("kirim2") == "kirim2", "a trailing digit is not a word boundary")
assert(VoiceTyping.dropSendWord("") == "")
print("Passed: the command word and the punctuation around it are not typed")

assert(VoiceTyping.beforeLastSendWord("hello kirim") == "hello")
assert(VoiceTyping.beforeLastSendWord("hello kirim kirim") == "hello")
assert(VoiceTyping.beforeLastSendWord("say kirim now") == "say")
assert(VoiceTyping.beforeLastSendWord("tolong kirim ke Budi") == "tolong")
assert(VoiceTyping.beforeLastSendWord("please send the file") == "please")
// Only the last command word cuts the tail. An earlier "send" stays.
assert(VoiceTyping.beforeLastSendWord("hello send more kirim tail") == "hello send more")
// An earlier "kirim" with words after it is part of the message.
assert(VoiceTyping.beforeLastSendWord("kirim ke Budi kirim") == "kirim ke Budi")
assert(VoiceTyping.beforeLastSendWord("sending") == nil)
assert(VoiceTyping.beforeLastSendWord("kirim2") == nil)
assert(VoiceTyping.beforeLastSendWord("") == nil)
print("Passed: words spoken after the last kirim or send are dropped")
SWIFT
swift "$test_file"
