# Sourced by install.sh. Sets brim_sign_args to a fixed local signing
# identity, so macOS keeps permissions (Reminders, Microphone, ...) across
# rebuilds. Ad-hoc signatures change with every build, and macOS then
# forgets what was allowed.
#
# The identity is a self-signed certificate in its own keychain
# (~/Library/Keychains/brim-signing.keychain-db), not the login keychain.
# Its random password sits next to it with owner-only access. It can only
# sign builds of Brim on this Mac; it is never trusted for anything else.
# To start over: security delete-keychain brim-signing.keychain-db
brim_sign_args=(--sign -)
brim_identity_name="Brim Local Signing"
brim_keychain="$HOME/Library/Keychains/brim-signing.keychain-db"
brim_secret_dir="$HOME/Library/Application Support/Brim"
brim_secret="$brim_secret_dir/signing-keychain-password"

brim_setup_identity() {
  local work pass
  mkdir -p "$brim_secret_dir"
  chmod 700 "$brim_secret_dir"
  if [[ ! -f "$brim_secret" ]]; then
    (umask 077; openssl rand -hex 24 > "$brim_secret")
  fi
  pass="$(<"$brim_secret")"
  if [[ ! -f "$brim_keychain" ]]; then
    security create-keychain -p "$pass" "$brim_keychain"
  fi
  # Stay unlocked for the session; unlock again each build after logout.
  security unlock-keychain -p "$pass" "$brim_keychain"
  security set-keychain-settings "$brim_keychain"
  if ! security find-certificate -c "$brim_identity_name" "$brim_keychain" >/dev/null 2>&1; then
    work="$(mktemp -d)"
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$brim_identity_name" \
      -keyout "$work/key.pem" -out "$work/cert.pem" \
      -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
      -addext "basicConstraints=critical,CA:false" 2>/dev/null
    openssl pkcs12 -export -legacy -inkey "$work/key.pem" -in "$work/cert.pem" -name "$brim_identity_name" \
      -out "$work/id.p12" -passout "pass:$pass" 2>/dev/null \
      || openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$brim_identity_name" \
        -out "$work/id.p12" -passout "pass:$pass"
    security import "$work/id.p12" -k "$brim_keychain" -P "$pass" -T /usr/bin/codesign >/dev/null
    rm -rf "$work"
  fi
  # Let codesign use the key without a password prompt.
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$brim_keychain" >/dev/null 2>&1 || true
  local hash
  hash="$(security find-certificate -c "$brim_identity_name" -Z "$brim_keychain" | awk '/SHA-1/ {print $3; exit}')"
  [[ -n "$hash" ]] || return 1
  brim_sign_args=(--sign "$hash" --keychain "$brim_keychain")
}

if ! brim_setup_identity; then
  print -u2 'Could not set up the local signing identity; signing ad hoc (permissions may need allowing again).'
  brim_sign_args=(--sign -)
fi
