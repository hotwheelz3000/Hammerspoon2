#!/bin/bash
# feed.sh <zip> <version> <build> <download prefix> <release url> <output appcast>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
signature="$("$here/sign.sh" update "$1")"
rm -f "$6"
jq -n --arg v "$2" --arg b "$3" --arg n "$(basename "$1")" --argjson l "$(stat -f %z "$1")" --arg s "$signature" \
    '{version: $v, build: $b, minimumSystemVersion: "26.0", archive: {name: $n, length: $l, edSignature: $s}}' \
    > "$RUNNER_TEMP/sparkle.json"
node "$here/../release/update-appcast.js" --appcast "$6" --metadata "$RUNNER_TEMP/sparkle.json" \
    --download-prefix "$4" --release-url "$5"
"$here/sign.sh" feed "$6"
