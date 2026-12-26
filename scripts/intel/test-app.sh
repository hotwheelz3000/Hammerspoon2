#!/bin/bash
# test-app.sh <zip> <version> <build>: on an Intel Mac, starts the app from <zip>, then checks that
# an older copy of it updates itself to <zip>. Changes the user's settings, so only for CI.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; zip="$1"; version="$2"; build="$3"
id=net.tenshu.Hammerspoon-2; app="/Applications/Hammerspoon 2.app"; plist="$app/Contents/Info.plist"
stop() { osascript -e 'tell application id "'$id'" to quit' 2>/dev/null; sleep 4; pkill -x "Hammerspoon 2"; sleep 2; }
fail() {
    echo "FAILED: $1"
    log show --last 4m --style compact --predicate 'process == "Hammerspoon 2" OR process == "Autoupdate" OR process == "Updater" OR (process == "amfid" AND eventMessage CONTAINS "Hammerspoon")' \
        | grep -iE "sparkle|update|error|fault|amfi" | cut -c1-300 | tail -50
    exit 1
}
sw_vers -productVersion; uname -m
mkdir -p ~/.config/Hammerspoon2
cat > ~/.config/Hammerspoon2/init.js <<'JS'
hs.fs.write("/tmp/hs-js.txt", "ok", true)
hs.fs.write("/tmp/hs-osa.txt", JSON.stringify(hs.osascript.applescriptSync("return 6 * 7")), true)
JS
defaults write $id hasCompletedOnboarding -bool true
defaults write $id SUEnableAutomaticChecks -bool false

rm -rf "$app"; ditto -x -k "$zip" /Applications
open "$app"; sleep 30
echo "js: $(cat /tmp/hs-js.txt) / applescript: $(cat /tmp/hs-osa.txt)"
pgrep -x "Hammerspoon 2" >/dev/null || fail "the app isn't running"
grep -q ok /tmp/hs-js.txt && grep -q 42 /tmp/hs-osa.txt || fail "the config didn't work"
stop

echo "--- Updating from an older build"
feed="$RUNNER_TEMP/feed"; mkdir -p "$feed"; cp "$zip" "$feed/"
"$here/feed.sh" "$feed/$(basename "$zip")" "$version" "$build" http://127.0.0.1:8765/ http://127.0.0.1:8765/ "$feed/appcast.xml" || fail "feed"
# Not Python's http.server, which can hang on CI looking up the Mac's host name
node -e '
const fs = require("fs"), path = require("path")
require("http").createServer((req, res) => {
    const file = path.join(process.argv[1], path.basename(req.url.split("?")[0]))
    if (!fs.existsSync(file)) { console.log("404", req.url); res.writeHead(404); return res.end() }
    console.log("200", req.url)
    res.writeHead(200, { "Content-Length": fs.statSync(file).size })
    fs.createReadStream(file).pipe(res)
}).listen(8765, "127.0.0.1")' "$feed" > "$RUNNER_TEMP/http.log" 2>&1 &
server=$!
for _ in $(seq 1 20); do curl -sf -o /dev/null http://127.0.0.1:8765/appcast.xml && break; sleep 1; done
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion 1" -c "Set :SUFeedURL http://127.0.0.1:8765/appcast.xml" "$plist"
/usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity dict" -c "Add :NSAppTransportSecurity:NSAllowsArbitraryLoads bool true" "$plist"
"$here/sign.sh" outer "$app" || fail "re-signing"
defaults write $id SUEnableAutomaticChecks -bool true
defaults write $id SUAutomaticallyUpdate -bool true
defaults delete $id SULastCheckTime 2>/dev/null
open "$app"; sleep 75
stop
for _ in $(seq 1 20); do
    now="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$plist" 2>/dev/null)"
    [ "$now" = "$build" ] && break; sleep 3
done
kill $server; cat "$RUNNER_TEMP/http.log"
echo "build after updating: $now (wanted $build)"
[ "$now" = "$build" ] || fail "the app didn't update itself"
codesign --verify --deep --strict "$app" || fail "the updated app's signature"
rm -f /tmp/hs-js.txt; defaults write $id SUEnableAutomaticChecks -bool false
open "$app"; sleep 15
grep -q ok /tmp/hs-js.txt || fail "the updated app doesn't work"
stop
echo "PASSED"
