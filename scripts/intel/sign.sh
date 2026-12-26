#!/bin/bash
# Signs the Intel Tahoe build and its update.
#   sign.sh keys             set up the certificate and update key
#   sign.sh app <app>        sign an app, and everything in it
#   sign.sh outer <app>      sign only the app itself, after changing its Info.plist
#   sign.sh update <file>    sign an update archive (prints its signature)
#   sign.sh feed <file>      sign an appcast
# HS2_SIGNING is base64 of {"p12": base64, "password": "...", "edkey": base64 seed}. Without it,
# "keys" makes throwaway ones, so a build can be tested but must not be published.
set -euo pipefail
dir="$RUNNER_TEMP/signing"
bin="$RUNNER_TEMP/dd/SourcePackages/artifacts/sparkle/Sparkle/bin"

case "$1" in
keys)
    umask 077; mkdir -p "$dir"; cd "$dir"
    if [ -n "${HS2_SIGNING:-}" ]; then
        python3 - <<'PY'
import base64, json, os
d = json.loads(base64.b64decode("".join(os.environ["HS2_SIGNING"].split())))
open("id.p12", "wb").write(base64.b64decode(d["p12"]))
open("password", "w").write(d["password"])
open("edkey", "w").write(d["edkey"])
PY
        echo real > mode
    else
        ssl="$(brew --prefix openssl@3)/bin/openssl"
        printf '[req]\ndistinguished_name=d\nx509_extensions=v\nprompt=no\n[d]\nCN=HS2 throwaway test\n[v]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > c.cnf
        "$ssl" req -x509 -newkey rsa:2048 -nodes -keyout k.pem -out c.pem -days 2 -config c.cnf 2>/dev/null
        printf test > password
        "$ssl" pkcs12 -export -legacy -inkey k.pem -in c.pem -out id.p12 -name hs2 -passout file:password
        openssl rand -base64 32 | tr -d '\n' > edkey
        echo test > mode
    fi
    # The public half of the update key, from its seed
    { printf '\x30\x2e\x02\x01\x00\x30\x05\x06\x03\x2b\x65\x70\x04\x22\x04\x20'; base64 -d < edkey; } \
        | "$(brew --prefix openssl@3)/bin/openssl" pkey -inform DER -pubout -outform DER | tail -c 32 | base64 > edpub
    security create-keychain -p hs2 "$dir/s.keychain-db"
    security set-keychain-settings -t 7200 "$dir/s.keychain-db"
    security unlock-keychain -p hs2 "$dir/s.keychain-db"
    security import id.p12 -k "$dir/s.keychain-db" -P "$(cat password)" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple: -s -k hs2 "$dir/s.keychain-db" >/dev/null
    security list-keychains -d user -s "$dir/s.keychain-db" login.keychain-db
    security find-certificate -Z "$dir/s.keychain-db" | awk '/SHA-1/ {print $NF; exit}' > identity
    echo "Signing with $(cat mode) keys, certificate $(cat identity)"
    ;;
app)    codesign --force --deep --timestamp=none --keychain "$dir/s.keychain-db" --sign "$(cat "$dir/identity")" "$2" ;;
outer)  codesign --force --timestamp=none --keychain "$dir/s.keychain-db" --sign "$(cat "$dir/identity")" "$2" ;;
update) "$bin/sign_update" --ed-key-file - -p "$2" < "$dir/edkey" ;;
feed)
    "$bin/sign_update" --ed-key-file - "$2" < "$dir/edkey" >/dev/null
    "$bin/sign_update" --ed-key-file - --verify "$2" < "$dir/edkey"
    ;;
esac
