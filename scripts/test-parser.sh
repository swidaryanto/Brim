#!/bin/zsh
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_file="$(mktemp /tmp/brim-test.XXXXXX.swift)"
trap 'rm -f "$test_file"' EXIT
sed '/^final class QuotaModel/,$d' "$project_dir/Sources/Brim/main.swift" > "$test_file"
# Grok Bot daily bars use DailyActivity and localDay from Insights.swift.
sed '1d' "$project_dir/Sources/Brim/Insights.swift" >> "$test_file"
cat "$project_dir/scripts/test-parser.swift" >> "$test_file"
swift "$test_file"
